/// Unit-test console on a fresh, non-station z-level: report communication availability
/// directly instead of relying on the station/centcom z-level check in has_communication().
/obj/machinery/computer/communications/ai_agent_test
/obj/machinery/computer/communications/ai_agent_test/has_communication()
	return TRUE

/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/shuttle_comms_test
	abstract_type = /datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/shuttle_comms_test

/datum/unit_test/ai_agent_shuttle_comms_action

// A null batch return means the action gate rejected this tick; record the full gate
// state as a normal assertion failure instead of crashing on an index runtime.
/datum/unit_test/ai_agent_shuttle_comms_action/proc/do_action(datum/controller/subsystem/ai_agent/controller, list/action)
	// Station power events can trip the AI's restore-power routine while a test sleeps between probes;
	// that gate path is covered by ai_agent_lifecycle. Clear it here (atomic with respect to timers,
	// since no world.tick runs between these statements) so this feature test stays deterministic.
	controller.agent_ai?.setAiRestorePowerRoutine(POWER_RESTORATION_OFF)
	var/list/results = controller.handle_tick_actions(list(action))
	if(!islist(results))
		var/mob/living/silicon/ai/agent_controlled/probe_ai = controller.agent_ai
		TEST_FAIL("The batch gate rejected a [action["type"]] probe: cfg=[CONFIG_GET(flag/ai_agent_enabled)] reset=[controller.reset_complete]/[controller.reset_pending] can_send_tick=[controller.can_send_tick()] recheck=[controller.can_send_tick()] qdel=[QDELETED(probe_ai)] loc_type=[probe_ai?.loc?.type] loc=[probe_ai?.loc?.x],[probe_ai?.loc?.y],[probe_ai?.loc?.z] shunted=[probe_ai?.shunted] power_routine=[probe_ai?.aiRestorePowerRoutine] controlled=[probe_ai?.is_agent_controlled] key_set=[!isnull(probe_ai?.key)] client_set=[!isnull(probe_ai?.client)] stat=[probe_ai?.stat] ai_ref=[REF(controller.agent_ai)]")
	return results ? results[1] : null

/datum/unit_test/ai_agent_shuttle_comms_action/proc/set_security_level(datum/controller/subsystem/ai_agent/controller, console_ref, level)
	return do_action(controller, list("type" = "set_security_level", "console_ref" = console_ref, "level" = level))

/datum/unit_test/ai_agent_shuttle_comms_action/proc/toggle_emergency_access(datum/controller/subsystem/ai_agent/controller, console_ref)
	return do_action(controller, list("type" = "toggle_emergency_access", "console_ref" = console_ref))

/datum/unit_test/ai_agent_shuttle_comms_action/Run()
	allocate(/datum/ai_agent_test_config_guard)
	var/turf/seen_turf = run_loc_floor_bottom_left
	var/turf/unseen_turf = run_loc_floor_top_right
	var/mob/living/silicon/ai/agent_controlled/ai = allocate(/mob/living/silicon/ai/agent_controlled, seen_turf, null, /datum/ai_laws/default/asimov)
	var/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/shuttle_comms_test/controller = allocate(/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/shuttle_comms_test)
	controller.agent_ai = ai
	controller.reset_complete = TRUE
	controller.round_id = "shuttle_comms"
	controller.actions_enabled = TRUE
	allocate(/datum/ai_agent_test_agent_guard, ai)
	ai.eyeobj.setLoc(seen_turf)
	controller.test_eye_visible_turfs = list(seen_turf)
	controller.hidden_camera_turf = unseen_turf
	// Camera coverage is map-dependent; install a camera over the test turf so
	// can_see() succeeds on every station map (same pattern as ai_agent_door_control).
	var/obj/machinery/camera/camera = allocate(/obj/machinery/camera, seen_turf)
	camera.c_tag = "Shuttle Comms Test"
	var/datum/camerachunk/chunk = SScameras.generate_chunk(seen_turf.x, seen_turf.y, seen_turf.z)
	chunk.update()
	var/obj/machinery/computer/communications/console = allocate(/obj/machinery/computer/communications/ai_agent_test, seen_turf)
	console.invisibility = 0
	TEST_ASSERT(ai.can_see(console), "The test AI must have camera coverage of the console")

	TEST_ASSERT_NULL(ai.client, "The test AI must be client-less")
	var/list/snapshot = controller.build_tick_snapshot()
	var/found_console = FALSE
	for(var/list/entity in snapshot["entities"])
		if(entity["ref"] == REF(console))
			found_console = TRUE
			TEST_ASSERT_EQUAL(entity["kind"], "communications", "Comms consoles must appear as communications entities")
			TEST_ASSERT(!length(entity["state"]), "A healthy console must carry no state flags: [entity["state"]]")
	TEST_ASSERT(found_console, "The visible console must be present in the snapshot")

	// Security level changes through the console.
	var/original_level = SSsecurity_level.get_current_level_as_number()
	SSsecurity_level.set_level(SEC_LEVEL_GREEN)
	controller.action_cooldowns = list()
	var/list/result = set_security_level(controller, REF(console), "blue")
	TEST_ASSERT(result["ok"], "Blue must be settable from green: [result["reason"]]")
	TEST_ASSERT_EQUAL(SSsecurity_level.get_current_level_as_number(), SEC_LEVEL_BLUE, "The alert level must change to blue")
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(set_security_level(controller, REF(console), "blue")["reason"], "not_available", "Setting the current level must be rejected")
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(set_security_level(controller, REF(console), "red")["reason"], "invalid_args", "Red is captain-only and must be rejected")
	TEST_ASSERT_EQUAL(SSsecurity_level.get_current_level_as_number(), SEC_LEVEL_BLUE, "Rejected levels must not change the alert level")
	controller.action_cooldowns = list()
	TEST_ASSERT(set_security_level(controller, REF(console), "green")["ok"], "Green must be settable from blue")
	SSsecurity_level.set_level(SEC_LEVEL_DELTA)
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(set_security_level(controller, REF(console), "blue")["reason"], "not_available", "Delta must lock security level changes")
	SSsecurity_level.set_level(original_level)

	// Emergency access flips global state, then the console cooldown denies further toggles.
	var/was_emergency_access = GLOB.emergency_access
	controller.action_cooldowns = list()
	TEST_ASSERT(toggle_emergency_access(controller, REF(console))["ok"], "Emergency access must toggle: [GLOB.emergency_access]")
	TEST_ASSERT_EQUAL(GLOB.emergency_access, !was_emergency_access, "Emergency access state must flip")
	controller.action_cooldowns = list()
	console.toggle_max_uses = 0
	console.toggle_uses = 0
	TEST_ASSERT(toggle_emergency_access(controller, REF(console))["ok"], "The last free use must still succeed")
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(toggle_emergency_access(controller, REF(console))["reason"], "cooldown", "Emergency access must respect the console cooldown")
	console.toggle_max_uses = 3
	console.toggle_uses = 0
	GLOB.emergency_access = was_emergency_access

	// Status message and picture go through post_status.
	controller.action_cooldowns = list()
	result = do_action(controller, list("type" = "set_status_message", "console_ref" = REF(console), "upper_text" = "All clear", "lower_text" = "Stand by"))
	if(!islist(result))
		return
	TEST_ASSERT(result["ok"], "Status message must be settable: [result["reason"]]")
	TEST_ASSERT_EQUAL(console.last_status_display[1], "All clear", "The upper status line must be stored")
	TEST_ASSERT_EQUAL(console.last_status_display[2], "Stand by", "The lower status line must be stored")
	controller.action_cooldowns = list()
	result = do_action(controller, list("type" = "set_status_picture", "console_ref" = REF(console), "picture" = "blank"))
	if(!islist(result))
		return
	TEST_ASSERT(result["ok"], "State pictures must be settable")
	controller.action_cooldowns = list()
	result = do_action(controller, list("type" = "set_status_picture", "console_ref" = REF(console), "picture" = "greenalert"))
	if(!islist(result))
		return
	TEST_ASSERT(result["ok"], "Alert pictures must be settable")
	controller.action_cooldowns = list()
	result = do_action(controller, list("type" = "set_status_picture", "console_ref" = REF(console), "picture" = "not-a-picture"))
	if(!islist(result))
		return
	TEST_ASSERT_EQUAL(result["reason"], "invalid_args", "Unapproved pictures must be rejected")
	controller.action_cooldowns = list()
	controller.agent_ai?.setAiRestorePowerRoutine(POWER_RESTORATION_OFF)
	var/list/bad_args = controller.handle_tick_actions(list(list("type" = "set_security_level", "console_ref" = REF(console))))
	if(!islist(bad_args) || !length(bad_args))
		TEST_FAIL("The batch gate rejected the missing-level probe: cfg=[CONFIG_GET(flag/ai_agent_enabled)] reset=[controller.reset_complete]/[controller.reset_pending] can_send_tick=[controller.can_send_tick()] stat=[controller.agent_ai?.stat]")
		return
	TEST_ASSERT_EQUAL(bad_args[1]["reason"], "invalid_args", "A missing level is invalid")

	// Syndicate consoles, depowered/broken consoles and stale refs are unavailable.
	var/obj/machinery/computer/communications/syndicate_console = allocate(/obj/machinery/computer/communications/syndicate, seen_turf)
	syndicate_console.invisibility = 0
	snapshot = controller.build_tick_snapshot()
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(set_security_level(controller, REF(syndicate_console), "blue")["reason"], "not_available", "Syndicate consoles must never be usable")
	for(var/list/entity in snapshot["entities"])
		if(entity["ref"] == REF(syndicate_console))
			TEST_ASSERT("syndicate" in entity["state"], "Syndicate consoles must carry the syndicate state flag")
	console.machine_stat |= NOPOWER
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(set_security_level(controller, REF(console), "blue")["reason"], "not_available", "Depowered consoles must be unavailable")
	console.machine_stat &= ~NOPOWER
	console.machine_stat |= BROKEN
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(toggle_emergency_access(controller, REF(console))["reason"], "not_available", "Broken consoles must be unavailable")
	console.machine_stat &= ~BROKEN
	var/stale_ref = REF(syndicate_console)
	qdel(syndicate_console)
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(set_security_level(controller, stale_ref, "blue")["reason"], "invalid_ref", "Stale console refs must be rejected")
	TEST_ASSERT_EQUAL(set_security_level(controller, "not-a-ref", "blue")["reason"], "invalid_ref", "Malformed console refs must be rejected")

	// Shuttle calls: short reasons are always invalid; a busy shuttle is unavailable.
	controller.action_cooldowns = list()
	var/list/result_155 = do_action(controller, list("type" = "call_emergency_shuttle", "reason" = "short"))
	if(!islist(result_155))
		TEST_FAIL("do_action returned null for short shuttle reason")
		return
	TEST_ASSERT_EQUAL(result_155["reason"], "invalid_args", "Short shuttle reasons must be rejected unconditionally")
	var/original_mode = SSshuttle.emergency?.mode
	if(!isnull(original_mode))
		SSshuttle.emergency.mode = SHUTTLE_CALL
		controller.action_cooldowns = list()
		var/list/result_160 = do_action(controller, list("type" = "call_emergency_shuttle", "reason" = "The reactor is melting down"))
		if(!islist(result_160))
			TEST_FAIL("do_action returned null for blocked shuttle call")
			return
		TEST_ASSERT_EQUAL(result_160["reason"], "not_available", "A shuttle already en route must block calls")
		SSshuttle.emergency.mode = original_mode
	// A real call only runs when the test world has an emergency shuttle able to evacuate;
	// requestEvac() performs the full game-side call (announcements, blackbox, logging).
	if(!isnull(SSshuttle.emergency) && SSshuttle.canEvac() == TRUE)
		controller.action_cooldowns = list()
		result = do_action(controller, list("type" = "call_emergency_shuttle", "reason" = "The reactor is melting down"))
		if(!islist(result))
			return
		TEST_ASSERT(result["ok"], "A valid shuttle call must succeed when evacuation is possible: [result["reason"]]")
		TEST_ASSERT_EQUAL(SSshuttle.emergency.mode, SHUTTLE_CALL, "The shuttle must be en route after a successful call")
		// Restore the pre-test shuttle state so later tests are not run against an
		// evacuating round (requestEvac() also flips emergency-access related globals).
		SSshuttle.emergency.mode = SHUTTLE_IDLE

	// Dead AIs cannot act through any of these handlers. The batch gate rejects
	// dead AIs before dispatch (handle_tick_actions returns null), so exercise
	// the handlers directly for their own dead checks.
	ai.stat = DEAD
	TEST_ASSERT_NULL(controller.handle_tick_actions(list(list("type" = "call_emergency_shuttle", "reason" = "The reactor is melting down"))), "Dead AIs must be rejected at the batch gate")
	TEST_ASSERT_EQUAL(controller.handle_agent_call_emergency_shuttle(list("type" = "call_emergency_shuttle", "reason" = "The reactor is melting down"), 0)["reason"], "dead", "Dead AIs must not call the shuttle")
	TEST_ASSERT_EQUAL(controller.handle_agent_set_security_level(list("type" = "set_security_level", "console_ref" = REF(console), "level" = "blue"), 0)["reason"], "dead", "Dead AIs must not use comms consoles")
	ai.stat = STABLE

	// Station feedback serialisation encodes JSON booleans for can_call/emergency_access.
	var/list/station_fragment_source = list(
		"shuttle" = list("mode" = SHUTTLE_IDLE, "time_left_ds" = null, "can_call" = TRUE),
		"alert_level" = "green",
		"emergency_access" = FALSE,
	)
	var/fragment = controller.encode_station_json(station_fragment_source)
	TEST_ASSERT(findtext(fragment, "\"station\""), "Station feedback must include the station object")
	TEST_ASSERT(findtext(fragment, "\"can_call\":true"), "can_call must encode as a JSON boolean")
	TEST_ASSERT(findtext(fragment, "\"emergency_access\":false"), "emergency_access must encode as a JSON boolean")
	if(!isnull(SSshuttle.emergency))
		var/list/station = controller.serialize_station_state()
		TEST_ASSERT_NOTNULL(station, "Station state must serialise when an emergency shuttle exists")
		TEST_ASSERT(islist(station["shuttle"]), "Station state must carry the shuttle sub-object")
