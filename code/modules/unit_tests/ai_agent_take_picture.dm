/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/take_picture_test
	abstract_type = /datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/take_picture_test

/datum/unit_test/ai_agent_take_picture_action

// A null batch return means the action gate rejected this tick; record the full gate
// state as a normal assertion failure instead of crashing on an index runtime, which
// would hide every later section of the test.
/datum/unit_test/ai_agent_take_picture_action/proc/take_picture(datum/controller/subsystem/ai_agent/controller, target_ref)
	// Station power events can trip the AI's restore-power routine while a test sleeps between probes;
	// that gate path is covered by ai_agent_lifecycle. Clear it here (atomic with respect to timers,
	// since no world.tick runs between these statements) so this feature test stays deterministic.
	controller.agent_ai?.setAiRestorePowerRoutine(POWER_RESTORATION_OFF)
	var/list/results = controller.handle_tick_actions(list(list("type" = "take_picture", "target_ref" = target_ref)))
	if(!islist(results))
		var/mob/living/silicon/ai/agent_controlled/probe_ai = controller.agent_ai
		TEST_FAIL("The batch gate rejected a take_picture probe: cfg=[CONFIG_GET(flag/ai_agent_enabled)] reset=[controller.reset_complete]/[controller.reset_pending] can_send_tick=[controller.can_send_tick()] recheck=[controller.can_send_tick()] qdel=[QDELETED(probe_ai)] loc_type=[probe_ai?.loc?.type] shunted=[probe_ai?.shunted] power_routine=[probe_ai?.aiRestorePowerRoutine] controlled=[probe_ai?.is_agent_controlled] key_set=[!isnull(probe_ai?.key)] client_set=[!isnull(probe_ai?.client)] stat=[probe_ai?.stat]")
	return results ? results[1] : null

// A completed capture leaves the flash disarmed (on_flash sets on = FALSE) until an async recharge
// timer fires, and unit tests run faster than that timer. Simulate a recharged flash after each
// successful capture so later sections start from a known camera state instead of racing timers.
/datum/unit_test/ai_agent_take_picture_action/proc/recharge_flash(obj/item/camera/siliconcam/camera)
	camera.on = TRUE
	camera.blending = FALSE

/datum/unit_test/ai_agent_take_picture_action/Run()
	allocate(/datum/ai_agent_test_config_guard)
	var/turf/seen_turf = run_loc_floor_bottom_left
	var/turf/unseen_turf = run_loc_floor_top_right
	var/mob/living/silicon/ai/agent_controlled/ai = allocate(/mob/living/silicon/ai/agent_controlled, seen_turf, null, /datum/ai_laws/default/asimov)
	var/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/take_picture_test/controller = allocate(/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/take_picture_test)
	controller.agent_ai = ai
	controller.reset_complete = TRUE
	controller.round_id = "take_picture"
	controller.actions_enabled = TRUE
	allocate(/datum/ai_agent_test_agent_guard, ai)
	ai.eyeobj.setLoc(seen_turf)
	controller.test_eye_visible_turfs = list(seen_turf)
	controller.hidden_camera_turf = unseen_turf
	var/mob/living/carbon/human/consistent/crew = allocate(/mob/living/carbon/human/consistent, seen_turf)
	crew.mind_initialize()
	var/obj/machinery/door/airlock/door = allocate(/obj/machinery/door/airlock, seen_turf)
	door.invisibility = 0
	var/obj/item/camera/siliconcam/camera = ai.aicamera

	controller.build_tick_snapshot()

	// Visible snapshot entities can be captured, and a client-less AI is fine.
	controller.action_cooldowns = list()
	TEST_ASSERT_NULL(ai.client, "The test AI must be client-less")
	var/list/result = take_picture(controller, REF(door))
	TEST_ASSERT(result["ok"], "A visible snapshot entity must be capturable: [result["reason"]]")
	TEST_ASSERT(istext(result["photo_summary"]), "A successful capture must carry a summary")
	TEST_ASSERT(length_char(result["photo_summary"]) <= 1000, "Photo summary must be capped")
	recharge_flash(camera)
	result = take_picture(controller, REF(door))
	TEST_ASSERT_EQUAL(result["reason"], "cooldown", "Repeated captures of one target must be cooled down")
	controller.action_cooldowns = list()
	result = take_picture(controller, REF(crew))
	TEST_ASSERT(result["ok"], "Visible crew must be capturable: [result["reason"]]")
	recharge_flash(camera)

	// The camera's own flash charge and blending state gate captures.
	controller.action_cooldowns = list()
	camera.on = FALSE
	TEST_ASSERT_EQUAL(take_picture(controller, REF(door))["reason"], "cooldown", "A charging flash must report cooldown")
	camera.on = TRUE
	camera.blending = TRUE
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(take_picture(controller, REF(door))["reason"], "cooldown", "Blending images must report cooldown")
	camera.blending = FALSE

	// A hidden locker occupant is not capturable.
	var/obj/structure/closet/locker = allocate(/obj/structure/closet, seen_turf)
	TEST_ASSERT(locker.insert(crew), "The crew member must enter the closed locker")
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(take_picture(controller, REF(crew))["reason"], "not_visible", "A hidden locker occupant must not be capturable")
	crew.forceMove(seen_turf)

	// Truncation and markup stripping.
	controller.action_cooldowns = list()
	door.name = "<b>[repeat_string(2000, "a")]</b>\n<i>tail</i>"
	result = take_picture(controller, REF(door))
	TEST_ASSERT_EQUAL(length_char(result["photo_summary"]), 1000, "Long summaries must be truncated to the protocol limit")
	TEST_ASSERT(!findtext(result["photo_summary"], "<") && !findtext(result["photo_summary"], "\n"), "Markup and newlines must be removed")
	recharge_flash(camera)
	door.name = initial(door.name)

	// End-to-end: a client-less AI must actually produce tracked photos. attempt_picture runs the
	// shared capture pipeline asynchronously (capture_image resumes between world ticks), so wait
	// for the three successful captures above (door, crew, truncated-name door) to land in
	// photo_order while their targets are still alive - the tracking signal renames a photo after
	// its subject only if that subject survives to capture time. The AI mob itself has no view,
	// so capture_image resolves visibility from the eye object's turf; each successful capture
	// must be tracked exactly once.
	var/deadline = world.time + 30 SECONDS
	while(length(controller.photo_order) < 3 && world.time < deadline)
		sleep(1)
	var/list/photos = controller.serialize_agent_photos(ai)
	TEST_ASSERT_NOTNULL(photos, "Client-less AI captures must be tracked as stored photos: [length(controller.photo_order)]/3 captured")
	TEST_ASSERT_EQUAL(length(photos), 3, "Each successful capture must be tracked exactly once")
	for(var/index in 1 to length(photos))
		TEST_ASSERT_EQUAL(photos[index]["ref"], controller.agent_photo_ref(index), "Photo refs must use the stable positional scheme")
		TEST_ASSERT_NOTNULL(controller.resolve_agent_photo(photos[index]["ref"]), "A tracked photo ref must resolve to its picture")
	TEST_ASSERT(findtext(photos[1]["name"], "Image of"), "Captured photos must be named after their subject: [photos[1]["name"]]")

	// Invisible, out-of-view, stale and malformed refs are rejected.
	controller.action_cooldowns = list()
	door.invisibility = INVISIBILITY_MAXIMUM
	TEST_ASSERT_EQUAL(take_picture(controller, REF(door))["reason"], "not_visible", "Invisible targets must be rejected")
	door.invisibility = 0
	controller.action_cooldowns = list()
	var/obj/machinery/door/airlock/far_door = allocate(/obj/machinery/door/airlock, unseen_turf)
	far_door.invisibility = 0
	controller.build_tick_snapshot()
	TEST_ASSERT_EQUAL(take_picture(controller, REF(far_door))["reason"], "invalid_ref", "Entities outside the snapshot must be rejected")
	controller.snapshot_entity_refs[REF(far_door)] = TRUE
	TEST_ASSERT_EQUAL(take_picture(controller, REF(far_door))["reason"], "not_visible", "Out-of-view targets must be rejected even if listed")
	controller.hidden_camera_turf = seen_turf
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(take_picture(controller, REF(door))["reason"], "not_visible", "Targets that lose camera coverage must be rejected")
	controller.hidden_camera_turf = unseen_turf
	var/stale_ref = REF(door)
	qdel(door)
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(take_picture(controller, stale_ref)["reason"], "invalid_ref", "Stale refs must be rejected")
	TEST_ASSERT_EQUAL(take_picture(controller, "not-a-ref")["reason"], "invalid_ref", "Malformed refs must be rejected")
	controller.agent_ai?.setAiRestorePowerRoutine(POWER_RESTORATION_OFF)
	var/list/bad_args = controller.handle_tick_actions(list(list("type" = "take_picture")))
	if(!islist(bad_args) || !length(bad_args))
		TEST_FAIL("The batch gate rejected the missing-arg probe: cfg=[CONFIG_GET(flag/ai_agent_enabled)] reset=[controller.reset_complete]/[controller.reset_pending] can_send_tick=[controller.can_send_tick()] stat=[controller.agent_ai?.stat]")
		return
	TEST_ASSERT_EQUAL(bad_args[1]["reason"], "invalid_args", "A missing target_ref is invalid")
