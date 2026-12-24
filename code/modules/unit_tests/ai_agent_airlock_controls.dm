/// Test-only airlock that records AI-control hack dispatch instead of running airlock.hack()'s staged ~50 s
/// sequence, whose tail opens an airlock tgui dialog on the AI (#67). The wire protocol only promises dispatch
/// acceptance; completion is observed through the snapshot's hacking_in_progress / ai_control_hacked tags.
/obj/machinery/door/airlock/instant/test_hack_recorder
	var/hack_requests = 0

/obj/machinery/door/airlock/instant/test_hack_recorder/hack(mob/user)
	hack_requests++
	aiHacking = TRUE

/datum/unit_test/ai_agent_airlock_controls

/// Allocated airlocks have no APC to keep them powered, so these assertions force a known machine state rather
/// than inherit whatever the test map happens to provide. Power is a denial input for both #67 actions and must
/// be controlled explicitly to tell "unpowered" apart from "welded" or "wire cut".
/datum/unit_test/ai_agent_airlock_controls/proc/ensure_powered(obj/machinery/door/airlock/door)
	door.machine_stat &= ~NOPOWER
	TEST_ASSERT(door.hasPower(), "The fixture airlocks must be powered for these assertions: [door]")

/datum/unit_test/ai_agent_airlock_controls/Run()
	allocate(/datum/ai_agent_test_config_guard)
	var/turf/core_turf = run_loc_floor_bottom_left
	var/mob/living/silicon/ai/agent_controlled/ai = allocate(/mob/living/silicon/ai/agent_controlled, core_turf, null, /datum/ai_laws/default/asimov)
	var/datum/controller/subsystem/ai_agent/test_reset/test_tick/controller = allocate(/datum/controller/subsystem/ai_agent/test_reset/test_tick)
	controller.agent_ai = ai
	controller.reset_complete = TRUE
	controller.round_id = "airlock-controls"

	var/obj/machinery/camera/camera = allocate(/obj/machinery/camera, core_turf)
	camera.c_tag = "Airlock Controls Test"
	var/datum/camerachunk/chunk = SScameras.generate_chunk(core_turf.x, core_turf.y, core_turf.z)
	chunk.update()
	var/obj/machinery/door/airlock/instant/test_hack_recorder/hack_door = allocate(/obj/machinery/door/airlock/instant/test_hack_recorder, core_turf)
	var/obj/machinery/door/airlock/instant/emergency_door = allocate(/obj/machinery/door/airlock/instant, core_turf)
	ensure_powered(hack_door)
	ensure_powered(emergency_door)
	TEST_ASSERT(ai.can_see(hack_door), "The test AI must have camera coverage of the hackable airlock")
	TEST_ASSERT(ai.can_see(emergency_door), "The test AI must have camera coverage of the emergency access airlock")

	controller.action_cooldowns = list()
	var/list/emergency_results = controller.handle_tick_actions(list(
		list("type" = "toggle_door_emergency_access", "door_ref" = REF(emergency_door)),
	))
	TEST_ASSERT(emergency_results[1]["ok"] && emergency_door.emergency, "The AI must be able to set emergency access")

	controller.action_cooldowns = list()
	emergency_results = controller.handle_tick_actions(list(
		list("type" = "toggle_door_emergency_access", "door_ref" = REF(emergency_door)),
	))
	TEST_ASSERT(emergency_results[1]["ok"] && !emergency_door.emergency, "The AI must be able to clear emergency access")

	controller.action_cooldowns = list()
	var/list/cooldown_results = controller.handle_tick_actions(list(
		list("type" = "toggle_door_bolt", "door_ref" = REF(hack_door)),
		list("type" = "toggle_door_emergency_access", "door_ref" = REF(emergency_door)),
		list("type" = "hack_airlock_control", "door_ref" = REF(hack_door)),
	))
	TEST_ASSERT(cooldown_results[1]["ok"], "Existing door actions must keep working beside the new ones")
	TEST_ASSERT_EQUAL(cooldown_results[2]["reason"], "cooldown", "Emergency access must share a door's cooldown with existing door actions")
	TEST_ASSERT_EQUAL(cooldown_results[3]["reason"], "cooldown", "The hack action must be covered by the global door-control cooldown")

	controller.action_cooldowns = list()
	emergency_door.welded = TRUE
	var/list/welded_results = controller.handle_tick_actions(list(
		list("type" = "toggle_door_emergency_access", "door_ref" = REF(emergency_door)),
	))
	TEST_ASSERT_EQUAL(welded_results[1]["reason"], "not_available", "A welded airlock must refuse emergency access")
	TEST_ASSERT(!emergency_door.emergency, "A refused toggle must leave emergency access unchanged")
	TEST_ASSERT(!controller.action_on_cooldown("door_control", REF(emergency_door)), "A refused toggle must not start a door cooldown")
	emergency_door.welded = FALSE

	controller.action_cooldowns = list()
	hack_door.machine_stat |= NOPOWER
	var/list/unpowered_results = controller.handle_tick_actions(list(
		list("type" = "toggle_door_emergency_access", "door_ref" = REF(hack_door)),
		list("type" = "hack_airlock_control", "door_ref" = REF(hack_door)),
	))
	TEST_ASSERT_EQUAL(unpowered_results[1]["reason"], "not_available", "An unpowered airlock must report emergency access as unavailable")
	TEST_ASSERT_EQUAL(unpowered_results[2]["reason"], "not_available", "An unpowered airlock must report the hack action as unavailable")
	TEST_ASSERT_EQUAL(hack_door.hack_requests, 0, "An unpowered airlock must not begin a hack sequence")
	ensure_powered(hack_door)

	controller.action_cooldowns = list()
	hack_door.aiControlDisabled = AI_WIRE_DISABLED
	var/list/wire_results = controller.handle_tick_actions(list(
		list("type" = "toggle_door_emergency_access", "door_ref" = REF(hack_door)),
	))
	TEST_ASSERT_EQUAL(wire_results[1]["reason"], "not_available", "A cut AI control wire must refuse emergency access instead of bypassing the wire")
	TEST_ASSERT(!hack_door.emergency, "A refused toggle on a wire-cut airlock must leave emergency access unchanged")

	controller.action_cooldowns = list()
	var/list/hack_results = controller.handle_tick_actions(list(
		list("type" = "hack_airlock_control", "door_ref" = REF(hack_door)),
	))
	TEST_ASSERT(hack_results[1]["ok"], "A cut AI control wire must make the airlock hackable")
	TEST_ASSERT_EQUAL(hack_door.hack_requests, 1, "The accepted hack action must dispatch exactly one sequence")

	controller.action_cooldowns = list()
	var/list/in_flight_results = controller.handle_tick_actions(list(
		list("type" = "hack_airlock_control", "door_ref" = REF(hack_door)),
	))
	TEST_ASSERT_EQUAL(in_flight_results[1]["reason"], "not_available", "An airlock already being hacked must not accept a second dispatch")
	TEST_ASSERT_EQUAL(hack_door.hack_requests, 1, "A refused in-flight hack must not dispatch another sequence")

	controller.action_cooldowns = list()
	var/list/invalid_refs = controller.handle_tick_actions(list(
		list("type" = "toggle_door_emergency_access", "door_ref" = REF(camera)),
		list("type" = "hack_airlock_control"),
	))
	TEST_ASSERT_EQUAL(invalid_refs[1]["reason"], "invalid_ref", "The new actions must reject a door_ref that is not an airlock")
	TEST_ASSERT_EQUAL(invalid_refs[2]["reason"], "invalid_args", "The new actions must require a door_ref")

	emergency_door.welded = TRUE
	emergency_door.emergency = TRUE
	var/list/welded_tags = controller.get_airlock_observation_tags(emergency_door)
	TEST_ASSERT("welded" in welded_tags, "A welded airlock must be reported as welded")
	TEST_ASSERT("emergency_access" in welded_tags, "An overridden airlock must be reported as emergency access")

	hack_door.aiControlDisabled = AI_WIRE_HACKED
	var/list/hacked_tags = controller.get_airlock_observation_tags(hack_door)
	TEST_ASSERT("ai_control_hacked" in hacked_tags, "A hacked control wire must be reported as such")

	hack_door.aiControlDisabled = AI_WIRE_DISABLED
	hack_door.machine_stat |= NOPOWER
	var/list/disabled_tags = controller.get_airlock_observation_tags(hack_door)
	TEST_ASSERT("ai_control_disabled" in disabled_tags, "A cut control wire must be reported as disabled")
	TEST_ASSERT("no_power" in disabled_tags, "An unpowered airlock must be reported as unpowered")

	hack_door.machine_stat &= ~NOPOWER
	hack_door.aiHacking = TRUE
	var/list/hacking_tags = controller.get_airlock_observation_tags(hack_door)
	TEST_ASSERT("hacking_in_progress" in hacking_tags, "An in-flight hack must be reported as such")
