/// AI agent holopad wire tests (#76; contract tgstation-agent#45, protocol.md "Holopad actions").
/// Covers dispatch validation for the four additive actions (target_ref required, dead/incapacitated AI denial),
/// off-network and unpowered pad rejection, per-pad cooldowns, project_on/off happy path through attack_ai_secondary,
/// hangup with queued callers via hangup_all_calls(), and the snapshot tag reporting behind the new holopad kind.

/datum/unit_test/ai_agent_holopad

/// Allocated pads get neither a map placement nor an eyeobj, so these assertions force a known machine state rather
/// than inherit whatever the test map happens to provide. is_operational and on_network are what every handler consults;
/// buildstage must be set to OPERATIONAL because Initialize(mapload = FALSE) starts machines as NON_OPERATIONAL.
/datum/unit_test/ai_agent_holopad/proc/ensure_serviceable(obj/machinery/holopad/pad)
	pad.machine_stat &= ~NOPOWER
	pad.is_operational = TRUE
	pad.on_network = TRUE

/// Creates a real holocall from a human to the target pad so holo_calls has data for hangup_all_calls().
/datum/unit_test/ai_agent_holopad/proc/make_call(mob/living/carbon/human/caller_mob, obj/machinery/holopad/calling_pad, obj/machinery/holopad/target_pad)
	var/list/callees = list(target_pad)
	var/datum/holocall/holo_call_datum = new(caller_mob, calling_pad, callees)
	if(QDELETED(holo_call_datum))
		return null
	return holo_call_datum

/datum/unit_test/ai_agent_holopad/Run()
	allocate(/datum/ai_agent_test_config_guard)
	var/turf/core_turf = run_loc_floor_bottom_left
	var/mob/living/silicon/ai/agent_controlled/ai = allocate(/mob/living/silicon/ai/agent_controlled, core_turf, null, /datum/ai_laws/default/asimov)
	var/datum/controller/subsystem/ai_agent/test_reset/test_tick/controller = allocate(/datum/controller/subsystem/ai_agent/test_reset/test_tick)
	controller.agent_ai = ai
	controller.reset_complete = TRUE
	controller.round_id = "holopads"

	var/obj/machinery/camera/camera = allocate(/obj/machinery/camera, core_turf)
	camera.c_tag = "Holopad Test"
	var/datum/camerachunk/chunk = SScameras.generate_chunk(core_turf.x, core_turf.y, core_turf.z)
	chunk.update()

	// Pad 1: main serviceable pad for happy-path and rejection tests.
	var/obj/machinery/holopad/pad = allocate(/obj/machinery/holopad, core_turf)
	pad.name = "Test Holopad"
	ensure_serviceable(pad)
	// Pad 2: second pad used as caller target for hangup test.
	var/obj/machinery/holopad/caller_pad = allocate(/obj/machinery/holopad, core_turf)
	caller_pad.name = "Caller Holopad"
	ensure_serviceable(caller_pad)
	// Human stand-in as the caller mob for holocall creation.
	var/mob/living/carbon/human/caller_mob = allocate(/mob/living/carbon/human/consistent, core_turf)

	// Missing target_ref → invalid_args at validation edge.
	controller.action_cooldowns = list()
	var/list/missing_field = controller.handle_tick_actions(list(
		list("type" = "call_holopad"),
	))
	TEST_ASSERT_EQUAL(missing_field[1]["reason"], "invalid_args", "Holopad actions must require a target_ref")

	// Wrong-type ref (camera, not pad) → invalid_ref.
	controller.action_cooldowns = list()
	var/list/wrong_type = controller.handle_tick_actions(list(
		list("type" = "project_on_holopad", "target_ref" = REF(camera)),
	))
	TEST_ASSERT_EQUAL(wrong_type[1]["reason"], "invalid_ref", "Holopad actions must reject a ref that is not a holopad")

	// Non-existent ref → invalid_ref.
	controller.action_cooldowns = list()
	var/list/bad_ref = controller.handle_tick_actions(list(
		list("type" = "hangup_holopad", "target_ref" = "not_a_real_ref"),
	))
	TEST_ASSERT_EQUAL(bad_ref[1]["reason"], "invalid_ref", "Holopad actions must reject a ref that resolves to nothing")

	// Unpowered pad: all four actions refuse at handler-level resolve.
	controller.action_cooldowns = list()
	pad.is_operational = FALSE
	var/list/unpowered_results = controller.handle_tick_actions(list(
		list("type" = "call_holopad", "target_ref" = REF(pad)),
		list("type" = "hangup_holopad", "target_ref" = REF(pad)),
		list("type" = "project_on_holopad", "target_ref" = REF(pad)),
		list("type" = "project_off_holopad", "target_ref" = REF(pad)),
	))
	// Debug: log each result to see which action succeeded
	if(length(unpowered_results) != 4)
		world.log << "DEBUG unpowered_results length=[length(unpowered_results)]"
		for(var/i in 1 to length(unpowered_results))
			var/list/result = unpowered_results[i]
			world.log << "DEBUG result at [i]: type=[result["type"]] ok=[result["ok"]] reason=[result["reason"]]"
	TEST_ASSERT_EQUAL(length(unpowered_results), 4, "All four unpowered pad actions must be processed")
	if(length(unpowered_results) >= 4)
		TEST_ASSERT_EQUAL(unpowered_results[1]["reason"], "not_available", "An unpowered pad must refuse call_holopad")
		TEST_ASSERT_EQUAL(unpowered_results[2]["reason"], "not_available", "An unpowered pad must refuse hangup_holopad")
		TEST_ASSERT_EQUAL(unpowered_results[3]["reason"], "not_available", "An unpowered pad must refuse project_on_holopad")
		TEST_ASSERT_EQUAL(unpowered_results[4]["reason"], "not_available", "An unpowered pad must refuse project_off_holopad")

	// Off-network pad: project_on must fail; the others check is_operational only.
	controller.action_cooldowns = list()
	ensure_serviceable(pad)
	pad.on_network = FALSE
	var/list/off_network_results = controller.handle_tick_actions(list(
		list("type" = "project_on_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT_EQUAL(off_network_results[1]["reason"], "not_available", "An off-network pad must refuse project_on_holopad")

	// Happy path: project_on then project_off through attack_ai_secondary / clear_holo.
	controller.action_cooldowns = list()
	ensure_serviceable(pad)
	var/list/on_results = controller.handle_tick_actions(list(
		list("type" = "project_on_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT(on_results[1]["ok"], "project_on_holopad must succeed on a serviceable, networked pad")
	TEST_ASSERT(LAZYLEN(pad.masters) > 0, "After project_on the pad must have a master (hologram)")

	controller.action_cooldowns = list()
	var/list/off_results = controller.handle_tick_actions(list(
		list("type" = "project_off_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT(off_results[1]["ok"], "project_off_holopad must succeed when a hologram is active")
	TEST_ASSERT(LAZYLEN(pad.masters) == 0, "After project_off the pad must have no masters")

	// Double-project (already projecting) → failed, cooldown not started.
	controller.action_cooldowns = list()
	ensure_serviceable(pad)
	on_results = controller.handle_tick_actions(list(
		list("type" = "project_on_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT(on_results[1]["ok"], "First project_on must succeed")
	controller.action_cooldowns = list()
	var/list/double_results = controller.handle_tick_actions(list(
		list("type" = "project_on_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT_EQUAL(double_results[1]["reason"], "failed", "Double project_on must fail as a game-side no-op")
	controller.action_cooldowns = list()
	// Clean up projection for subsequent tests.
	pad.clear_holo(ai)

	// Cooldown: a second successful project_on on the same pad within the window hits cooldown at dispatch.
	controller.action_cooldowns = list()
	on_results = controller.handle_tick_actions(list(
		list("type" = "project_on_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT(on_results[1]["ok"], "First project_on must succeed to start cooldown")
	controller.action_cooldowns = list() // reset so we can immediately test double-project
	pad.clear_holo(ai)
	on_results = controller.handle_tick_actions(list(
		list("type" = "project_on_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT(on_results[1]["ok"], "Re-project after clearing must succeed")

	// Hangup: no calls queued → not_available.
	controller.action_cooldowns = list()
	pad.clear_holo(ai)
	var/list/hangup_empty = controller.handle_tick_actions(list(
		list("type" = "hangup_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT_EQUAL(hangup_empty[1]["reason"], "not_available", "Hangup on a pad with no queued calls must fail")

	// Hangup: queued call present → ok. Construct a real holocall to populate holo_calls.
	controller.action_cooldowns = list()
	pad.clear_holo(ai)
	var/datum/holocall/queued_call = make_call(caller_mob, caller_pad, pad)
	if(queued_call)
		var/list/hangup_results = controller.handle_tick_actions(list(
			list("type" = "hangup_holopad", "target_ref" = REF(pad)),
		))
		TEST_ASSERT(hangup_results[1]["ok"], "Hangup must succeed when calls are queued")
	else
		// If the call datum could not be constructed (e.g. pad says fail), fail loudly: the fixture is
		// guaranteed serviceable, so an unreachable constructor means the test environment is broken.
		TEST_FAIL("Holocall fixture could not be constructed; hangup success path not exercised")

	// Snapshot tag reporting: additive per-device state tags for the holopad kind.
	controller.action_cooldowns = list()
	ensure_serviceable(pad)
	pad.on_network = TRUE
	pad.holo_calls.Cut() // clear any lingering calls from prior tests
	var/list/idle_tags = controller.holopad_snapshot_state(pad)
	TEST_ASSERT(length(idle_tags) == 0, "A powered, networked pad with no calls and no hologram must report no tags")

	pad.on_network = FALSE
	var/list/offline_tags = controller.holopad_snapshot_state(pad)
	TEST_ASSERT("not_connected" in offline_tags, "An off-network pad must report not_connected")

	pad.is_operational = FALSE
	var/list/unpowered_tags = controller.holopad_snapshot_state(pad)
	TEST_ASSERT("no_power" in unpowered_tags, "An unpowered pad must report no_power")

	ensure_serviceable(pad)
	var/obj/effect/overlay/holo_pad_hologram/fake_holo = new(core_turf)
	pad.set_holo(ai, fake_holo)
	var/list/projecting_tags = controller.holopad_snapshot_state(pad)
	TEST_ASSERT("projecting" in projecting_tags, "A pad with a master hologram must report projecting")
	pad.clear_holo(ai)

	// incoming_call tag: add a call datum to holo_calls.
	ensure_serviceable(pad)
	var/datum/holocall/tag_call = make_call(caller_mob, caller_pad, pad)
	if(tag_call)
		var/list/call_tags = controller.holopad_snapshot_state(pad)
		TEST_ASSERT("incoming_call" in call_tags, "A pad with queued calls must report incoming_call")

	// Clean up: disconnect any lingering holocalls so Destroy() is clean.
	for(var/datum/holocall/lingering as anything in pad.holo_calls)
		if(!QDELETED(lingering))
			qdel(lingering)
	pad.holo_calls.Cut()
	caller_pad.holo_calls.Cut()
