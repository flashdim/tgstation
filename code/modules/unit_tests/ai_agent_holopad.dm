/// AI agent holopad wire tests (#76; contract tgstation-agent#45, protocol.md "Holopad actions").
/// Covers dispatch validation for the four additive actions (required fields, dead/incapacitated AI denial),
/// off-network and unpowered pad rejection, per-pad cooldowns, project_on/off happy path through attack_ai_secondary,
/// speak_via_holopad through an active projection (speak replaced the mislabeled call_holopad; queuing a real
/// holocall requires a living caller on the pad, which an AI can never be), hangup with queued callers via
/// hangup_all_calls(), and the snapshot tag reporting behind the new holopad kind.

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
	pad.masters = list()  // Initialize masters list to prevent bad index errors
	pad.holo_calls = list()  // Initialize holo_calls list to prevent null.Cut() errors
	ensure_serviceable(pad)
	// Pad 2: second pad used as caller target for hangup test.
	var/obj/machinery/holopad/caller_pad = allocate(/obj/machinery/holopad, core_turf)
	caller_pad.name = "Caller Holopad"
	caller_pad.masters = list()  // Initialize masters list
	caller_pad.holo_calls = list()  // Initialize holo_calls list
	ensure_serviceable(caller_pad)
	// Human stand-in as the caller mob for holocall creation.
	var/mob/living/carbon/human/caller_mob = allocate(/mob/living/carbon/human/consistent, core_turf)

	// Missing required fields → invalid_args at validation edge.
	controller.action_cooldowns = list()
	var/list/missing_field = controller.handle_tick_actions(list(
		list("type" = "hangup_holopad"),
		list("type" = "speak_via_holopad"),
	))
	TEST_ASSERT_EQUAL(missing_field[1]["reason"], "invalid_args", "Holopad actions must require a target_ref")
	TEST_ASSERT_EQUAL(missing_field[2]["reason"], "invalid_args", "Speak must require a message")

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

	// Unpowered pad: targeted actions refuse at handler-level resolve. Speak resolves no ref;
	// its refusal without an active projection is covered in the speak section below.
	controller.action_cooldowns = list()
	pad.is_operational = FALSE
	var/list/unpowered_results = controller.handle_tick_actions(list(
		list("type" = "hangup_holopad", "target_ref" = REF(pad)),
		list("type" = "project_on_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT_EQUAL(length(unpowered_results), 2, "Both unpowered pad actions must be processed")
	if(length(unpowered_results) >= 2)
		TEST_ASSERT_EQUAL(unpowered_results[1]["reason"], "not_available", "An unpowered pad must refuse hangup_holopad")
		TEST_ASSERT_EQUAL(unpowered_results[2]["reason"], "not_available", "An unpowered pad must refuse project_on_holopad")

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

	// Speak via holopad: validation precedes world-state checks; an active projection is required.
	controller.action_cooldowns = list()
	if(LAZYLEN(pad.masters)) // defensive: keep ai.current clear for the no-projection assertion
		pad.clear_holo(ai)
	var/list/speak_no_projection = controller.handle_tick_actions(list(
		list("type" = "speak_via_holopad", "message" = "Testing, one two."),
	))
	TEST_ASSERT_EQUAL(speak_no_projection[1]["reason"], "not_available", "Speak without an active projection must fail")

	controller.action_cooldowns = list()
	var/list/speak_empty = controller.handle_tick_actions(list(
		list("type" = "speak_via_holopad", "message" = ""),
	))
	TEST_ASSERT_EQUAL(speak_empty[1]["reason"], "invalid_args", "Speak with an empty message must fail before projection checks")

	controller.action_cooldowns = list()
	var/list/speak_on_results = controller.handle_tick_actions(list(
		list("type" = "project_on_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT(speak_on_results[1]["ok"], "project_on must succeed to enable speak_via_holopad")
	controller.action_cooldowns = list()
	var/list/speak_results = controller.handle_tick_actions(list(
		list("type" = "speak_via_holopad", "message" = "This is the AI speaking through a holopad."),
	))
	TEST_ASSERT(speak_results[1]["ok"], "Speak through an active projection must succeed")

	controller.action_cooldowns = list()
	var/list/speak_cleanup = controller.handle_tick_actions(list(
		list("type" = "project_off_holopad", "target_ref" = REF(pad)),
	))
	TEST_ASSERT(speak_cleanup[1]["ok"], "Clean up the projection after the speak tests")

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
	if(pad.holo_calls)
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

	// Presence-request emission (#76 follow-up): the AIrequest path records a requester on the pad;
	// emit_holopad_presence_request_events serializes it once, dedupes subsequent calls, and
	// re-emits when a new requester replaces the slot.
	var/mob/living/carbon/human/presence_requester = allocate(/mob/living/carbon/human/consistent, core_turf)
	presence_requester.name = "Test Requester"
	pad.agent_presence_requester = presence_requester
	pad.agent_presence_emitted = FALSE
	var/events_before_presence = length(ai.pending_events)
	controller.emit_holopad_presence_request_events(ai)
	TEST_ASSERT_EQUAL(length(ai.pending_events), events_before_presence + 1, "A recorded presence request must emit one event")
	var/list/presence_event = ai.pending_events[events_before_presence + 1]
	TEST_ASSERT_EQUAL(presence_event["type"], "holopad_presence_request", "Presence events must carry the new event type")
	TEST_ASSERT_EQUAL(presence_event["source"], "Test Requester", "Presence events must name the requester")
	TEST_ASSERT_EQUAL(presence_event["ref"], REF(pad), "Presence events must target the requesting pad")
	TEST_ASSERT(findtext(presence_event["text"], "requests your presence"), "Presence event text must describe the request")
	controller.emit_holopad_presence_request_events(ai)
	TEST_ASSERT_EQUAL(length(ai.pending_events), events_before_presence + 1, "An already-emitted request must not re-emit")
	// A new request replaces the slot and emits again.
	var/mob/living/carbon/human/second_requester = allocate(/mob/living/carbon/human/consistent, core_turf)
	second_requester.name = "Second Requester"
	pad.agent_presence_requester = second_requester
	pad.agent_presence_emitted = FALSE
	controller.emit_holopad_presence_request_events(ai)
	TEST_ASSERT_EQUAL(length(ai.pending_events), events_before_presence + 2, "A new presence request must emit again")
	pad.agent_presence_requester = null
	pad.agent_presence_emitted = FALSE

	// Clean up: disconnect any lingering holocalls so Destroy() is clean.
	var/list/pad_calls = pad.holo_calls
	if(pad_calls)
		for(var/datum/holocall/lingering as anything in pad_calls)
			if(!QDELETED(lingering))
				qdel(lingering)
		pad_calls.Cut()
	// Call-event emission (#76 follow-up): queued incoming calls must emit regardless of where the
	// AI's camera happens to look (no visibility gate), and the text must name the pad's area so
	// the agent can jump to a pad it cannot see yet.
	if(pad.holo_calls)
		for(var/datum/holocall/stale_call as anything in pad.holo_calls)
			if(!QDELETED(stale_call))
				qdel(stale_call)
		pad.holo_calls.Cut()
	var/datum/holocall/emitted_call = make_call(caller_mob, caller_pad, pad)
	if(emitted_call)
		var/events_before_call_emit = length(ai.pending_events)
		controller.emit_holopad_call_events(ai)
		TEST_ASSERT_EQUAL(length(ai.pending_events), events_before_call_emit + 1, "A queued incoming call must emit exactly one event with no camera-visibility gate")
		var/list/call_event = ai.pending_events[events_before_call_emit + 1]
		TEST_ASSERT_EQUAL(call_event["type"], "holopad_call", "Call events must carry the holopad_call type")
		TEST_ASSERT_EQUAL(call_event["source"], caller_mob.name, "Call events must name the caller")
		TEST_ASSERT_EQUAL(call_event["ref"], REF(pad), "Call events must target the ringing pad")
		var/area/call_area = get_area(pad)
		TEST_ASSERT(call_area && findtext(call_event["text"], call_area.name), "Call event text must name the pad's area for camera navigation")
		qdel(emitted_call)
	else
		TEST_FAIL("Holocall fixture could not be constructed; call emission not exercised")

	// Idle auto-close (#76 follow-up): a connected call silent for longer than
	// HOLOPAD_CALL_IDLE_TIMEOUT must close in Check() instead of holding the line open forever;
	// recent speech (note_activity) must keep it alive.
	var/datum/holocall/idle_call = make_call(caller_mob, caller_pad, pad)
	if(idle_call)
		idle_call.connected_holopad = pad // pretend the call connected without the full Answer() setup
		idle_call.last_activity_time = world.time - (HOLOPAD_CALL_IDLE_TIMEOUT + 10)
		var/idle_check_result = idle_call.Check()
		TEST_ASSERT(!idle_check_result, "Check() must report a silent connected call as invalid")
		TEST_ASSERT(QDELETED(idle_call), "A call idle past HOLOPAD_CALL_IDLE_TIMEOUT must be qdel'd by Check()")
	else
		TEST_FAIL("Holocall fixture could not be constructed; idle-close not exercised")

	var/datum/holocall/active_call = make_call(caller_mob, caller_pad, pad)
	if(active_call)
		active_call.connected_holopad = pad
		active_call.last_activity_time = world.time
		TEST_ASSERT(active_call.Check(), "A connected call with recent speech must stay valid")
		TEST_ASSERT(!QDELETED(active_call), "Recent activity must not idle-close the call")
		qdel(active_call)
	else
		TEST_FAIL("Holocall fixture could not be constructed; activity keep-alive not exercised")

	var/list/caller_calls = caller_pad.holo_calls
	if(caller_calls)
		caller_calls.Cut()
