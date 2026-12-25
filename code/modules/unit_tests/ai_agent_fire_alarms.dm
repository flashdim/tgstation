/// AI fire alarm control wire tests (#70; contract tgstation-agent#225, protocol.md "Fire alarm controls").
/// Covers dispatch validation for the three additive actions (exact required fields, boolean state), their mapping
/// onto the game's own sound/reset/toggle paths, per-panel cooldowns that failures never start, the unpowered and
/// EMAGGED denial rules, wrong-type ref rejection, and the snapshot tag reporting behind the new fire_alarm kind.

/datum/unit_test/ai_agent_fire_alarms

/// Allocated panels get neither an APC nor map placement, so these assertions force a known machine state rather
/// than inherit whatever the test map happens to provide. is_operational is what alarm(), reset() and the wire-cut
/// guards consult in-game; NOPOWER is cleared alongside it because resolve merges both signals; buildstage must be
/// restored to SECURED because Initialize(mapload = FALSE) — every unit-test allocation path — starts panels as
/// FIRE_ALARM_BUILD_NO_CIRCUIT, which the resolver correctly rejects before any handler runs.
/datum/unit_test/ai_agent_fire_alarms/proc/ensure_serviceable(obj/machinery/firealarm/alarm_panel)
	alarm_panel.machine_stat &= ~NOPOWER
	alarm_panel.is_operational = TRUE
	alarm_panel.buildstage = FIRE_ALARM_BUILD_SECURED

/datum/unit_test/ai_agent_fire_alarms/Run()
	allocate(/datum/ai_agent_test_config_guard)
	var/turf/core_turf = run_loc_floor_bottom_left
	var/mob/living/silicon/ai/agent_controlled/ai = allocate(/mob/living/silicon/ai/agent_controlled, core_turf, null, /datum/ai_laws/default/asimov)
	var/datum/controller/subsystem/ai_agent/test_reset/test_tick/controller = allocate(/datum/controller/subsystem/ai_agent/test_reset/test_tick)
	controller.agent_ai = ai
	controller.reset_complete = TRUE
	controller.round_id = "fire-alarms"

	var/obj/machinery/camera/camera = allocate(/obj/machinery/camera, core_turf)
	camera.c_tag = "Fire Alarm Controls Test"
	var/datum/camerachunk/chunk = SScameras.generate_chunk(core_turf.x, core_turf.y, core_turf.z)
	chunk.update()
	var/obj/machinery/firealarm/alarm_panel = allocate(/obj/machinery/firealarm, core_turf)
	ensure_serviceable(alarm_panel)
	TEST_ASSERT(ai.can_see(alarm_panel), "The test AI must have camera coverage of the fire alarm panel")
	var/area/alarm_area = alarm_panel.my_area
	TEST_ASSERT(alarm_area, "The allocated panel must bind to an area for trigger and detection assertions")

	// Wire-level validation runs before any handler: exact required fields per action type, boolean-only state.
	controller.action_cooldowns = list()
	var/list/bad_args = controller.handle_tick_actions(list(
		list("type" = "trigger_fire_alarm"),
		list("type" = "set_fire_alarm_auto_detect", "device_ref" = REF(alarm_panel), "state" = "yes"),
	))
	TEST_ASSERT_EQUAL(bad_args[1]["reason"], "invalid_args", "Trigger must require a device_ref")
	TEST_ASSERT_EQUAL(bad_args[2]["reason"], "invalid_args", "Auto-detect state must be boolean, not a string")

	// Happy path: trigger runs alarm() game-side; verified by the MANUAL fault stamp it writes last.
	controller.action_cooldowns = list()
	var/list/trigger_results = controller.handle_tick_actions(list(
		list("type" = "trigger_fire_alarm", "device_ref" = REF(alarm_panel)),
	))
	TEST_ASSERT(trigger_results[1]["ok"], "A powered, wired panel must trigger the manual fire response")
	TEST_ASSERT_EQUAL(alarm_area.fault_status, AREA_FAULT_MANUAL, "The manual pull must stamp the area fault state")
	TEST_ASSERT(controller.action_on_cooldown("trigger_fire_alarm", REF(alarm_panel)), "A successful trigger must start a per-panel cooldown")

	// An immediate re-pull inside the window is rate limited by dispatch; the refusal never touches the handler.
	var/list/repeat_results = controller.handle_tick_actions(list(
		list("type" = "trigger_fire_alarm", "device_ref" = REF(alarm_panel)),
	))
	TEST_ASSERT_EQUAL(repeat_results[1]["reason"], "cooldown", "A second trigger on the same panel must hit its cooldown")

	// Reset silences through reset(); acceptance means the game path ran, which has no post-state to compare.
	controller.action_cooldowns = list()
	var/list/reset_results = controller.handle_tick_actions(list(
		list("type" = "reset_fire_alarm", "device_ref" = REF(alarm_panel)),
	))
	TEST_ASSERT(reset_results[1]["ok"], "Reset must be accepted on a powered, wired panel")

	// Auto-detect: flip the area flag through the game path, then request the value already in effect.
	controller.action_cooldowns = list()
	var/was_detecting = alarm_area.fire_detect
	var/list/toggle_results = controller.handle_tick_actions(list(
		list("type" = "set_fire_alarm_auto_detect", "device_ref" = REF(alarm_panel), "state" = !was_detecting),
	))
	TEST_ASSERT(toggle_results[1]["ok"] && alarm_area.fire_detect == !was_detecting, "Auto-detect must flip through the panel's own toggle path")
	controller.action_cooldowns = list()
	var/list/noop_results = controller.handle_tick_actions(list(
		list("type" = "set_fire_alarm_auto_detect", "device_ref" = REF(alarm_panel), "state" = !was_detecting),
	))
	TEST_ASSERT_EQUAL(noop_results[1]["reason"], "failed", "Requesting the current detection state must fail as a game-side no-op")
	TEST_ASSERT(!controller.action_on_cooldown("set_fire_alarm_auto_detect", REF(alarm_panel)), "A failed no-op toggle must not start a cooldown")

	// Cut reset wiring: reset refuses while trigger stays untouched, mirroring the game's guard split.
	controller.action_cooldowns = list()
	alarm_panel.can_reset = FALSE
	var/list/cut_results = controller.handle_tick_actions(list(
		list("type" = "reset_fire_alarm", "device_ref" = REF(alarm_panel)),
	))
	TEST_ASSERT_EQUAL(cut_results[1]["reason"], "not_available", "A panel with cut reset wiring must refuse the AI at dispatch")

	// Unpowered or non-operational panels reject all three actions at resolve time.
	controller.action_cooldowns = list()
	alarm_panel.can_reset = TRUE
	ensure_serviceable(alarm_panel)
	alarm_panel.is_operational = FALSE
	var/list/unpowered_results = controller.handle_tick_actions(list(
		list("type" = "trigger_fire_alarm", "device_ref" = REF(alarm_panel)),
		list("type" = "reset_fire_alarm", "device_ref" = REF(alarm_panel)),
		list("type" = "set_fire_alarm_auto_detect", "device_ref" = REF(alarm_panel), "state" = TRUE),
	))
	TEST_ASSERT_EQUAL(unpowered_results[1]["reason"], "not_available", "A non-operational panel must refuse trigger")
	TEST_ASSERT_EQUAL(unpowered_results[2]["reason"], "not_available", "A non-operational panel must refuse reset")
	TEST_ASSERT_EQUAL(unpowered_results[3]["reason"], "not_available", "A non-operational panel must refuse detection toggles")

	// EMAGGED panels refuse AI-initiated toggles; trigger/reset carry no such guard, matching attack_ai's split.
	controller.action_cooldowns = list()
	ensure_serviceable(alarm_panel)
	alarm_panel.obj_flags |= EMAGGED
	var/list/emag_results = controller.handle_tick_actions(list(
		list("type" = "set_fire_alarm_auto_detect", "device_ref" = REF(alarm_panel), "state" = TRUE),
	))
	TEST_ASSERT_EQUAL(emag_results[1]["reason"], "not_available", "An emagged panel must refuse AI-initiated detection toggles")

	// Wrong-type refs and missing fields stay at the validation edge.
	controller.action_cooldowns = list()
	var/list/invalid_refs = controller.handle_tick_actions(list(
		list("type" = "trigger_fire_alarm", "device_ref" = REF(camera)),
		list("type" = "reset_fire_alarm"),
	))
	TEST_ASSERT_EQUAL(invalid_refs[1]["reason"], "invalid_ref", "Fire alarm actions must reject a device_ref that is not a panel")
	TEST_ASSERT_EQUAL(invalid_refs[2]["reason"], "invalid_args", "The new actions must require a device_ref")

	// Tag reporting behind the fire_alarm kind: additive, per-device, with the legacy `fire` definition kept.
	alarm_panel.obj_flags &= ~EMAGGED
	ensure_serviceable(alarm_panel)
	// Both area flags must be reset explicitly: the toggle section above left fire_detect flipped (its default on
	// /area is TRUE), and alarm() activated every firedoor source in the area during the happy-path trigger, so a
	// bare fire = FALSE would leave active_firelocks set and leak tags into the idle assertion.
	alarm_area.fire_detect = TRUE
	alarm_area.fire = FALSE
	for(var/obj/machinery/door/firedoor/firelock in alarm_area.firedoors)
		firelock.remove_as_source()
	var/idle_tags = controller.get_fire_alarm_observation_tags(alarm_panel)
	TEST_ASSERT(length(idle_tags) == 0, "A powered, detecting panel in a calm area must report no tags so clients can tell idle from inoperable")

	alarm_area.fire_detect = FALSE
	var/list/off_tags = controller.get_fire_alarm_observation_tags(alarm_panel)
	TEST_ASSERT("auto_detect_off" in off_tags, "A disabled detection flag must be reported additively")

	alarm_area.fire_detect = TRUE
	alarm_area.fire = TRUE
	var/list/fire_tags = controller.get_fire_alarm_observation_tags(alarm_panel)
	TEST_ASSERT("fire" in fire_tags, "A burning area must keep reporting the legacy fire tag under the new kind")
	alarm_area.fire = FALSE

	// no_power merges both signals: a NOPOWER machine stat, and an operational flag machinery has cut.
	alarm_panel.machine_stat |= NOPOWER
	var/list/statless_tags = controller.get_fire_alarm_observation_tags(alarm_panel)
	TEST_ASSERT("no_power" in statless_tags, "A panel without power must be reported as such")
	alarm_panel.machine_stat &= ~NOPOWER
	alarm_panel.is_operational = FALSE
	var/list/dead_tags = controller.get_fire_alarm_observation_tags(alarm_panel)
	TEST_ASSERT("no_power" in dead_tags, "A non-operational panel must still carry the no_power tag")

	// The generic emergency kind must no longer claim panels: they migrated to fire_alarm entities in #70.
	ensure_serviceable(alarm_panel)
	TEST_ASSERT(!controller.is_snapshot_alarm(alarm_panel), "Fire alarm panels must leave the generic alarm snapshot path for the dedicated kind")
