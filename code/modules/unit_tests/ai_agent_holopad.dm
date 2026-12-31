/// Unit tests for ai_agent holopad handlers (#76)

GLOBAL_VAR_INIT(ai_agent_test_reset_complete, FALSE)

/datum/test_controller/subsystem/ai_agent/holopad
	var/reset_complete = FALSE
	var/camera_snapshot = TRUE
	var/test_ai_mob = null
	var/test_holopad = null

/datum/test_controller/subsystem/ai_agent/holopad/New()
	. = ..()
	if(!test_ai_mob)
		test_ai_mob = new /mob/living/silicon/ai()
		test_ai_mob.name = "Test AI"
	SSai_agent.agent_ai = test_ai_mob

/datum/test_controller/subsystem/ai_agent/holopad/proc/allocate_holopad(location)
	if(!test_holopad)
		test_holopad = new /obj/machinery/holopad(location)
	return test_holopad

/datum/test_controller/subsystem/ai_agent/holopad/is_complete()
	return reset_complete

/datum/test_controller/subsystem/ai_agent/holopad/Destroy()
	QDEL_NULL(test_ai_mob)
	QDEL_NULL(test_holopad)
	SSai_agent.agent_ai = null
	..()

/clientless_test/controller
/datum/test_controller/subsystem/ai_agent/holopad/project_on_off_network_denied(mob/living/silicon/ai/agent_controlled/ai, obj/machinery/holopad/pad)
	pad.on_network = FALSE
	var/list/action = list("type" = "project_on_holopad", "target_ref" = REF(pad))
	var/list/result = handle_agent_project_on_holopad(action, 1)
	TEST_ASSERT(!result["ok"], "Expected denial for off-network pad")
	TEST_ASSERT_EQUAL(result["reason"], "not_available", "Off-network pad should return not_available")

/datum/test_controller/subsystem/ai_agent/holopad/call_dead_ai_denied()
	var/mob/living/silicon/ai/ai = test_ai_mob
	ai.stat = DEAD
	var/list/action = list("type" = "call_holopad", "target_ref" = REF(allocate_holopad(loc)))
	var/list/result = handle_agent_call_holopad(action, 1)
	TEST_ASSERT(!result["ok"], "Expected denial for dead AI")
	TEST_ASSERT_EQUAL(result["reason"], "dead", "Dead AI should return dead")
	ai.stat = UNCONSCIOUS

/datum/test_controller/subsystem/ai_agent/holopad/call_incapacitated_denied()
	var/mob/living/silicon/ai/ai = test_ai_mob
	ai.incapacitated = TRUE
	var/list/action = list("type" = "call_holopad", "target_ref" = REF(allocate_holopad(loc)))
	var/list/result = handle_agent_call_holopad(action, 1)
	TEST_ASSERT(!result["ok"], "Expected denial for incapacitated AI")
	TEST_ASSERT_EQUAL(result["reason"], "failed", "Incapacitated AI should return failed")
	ai.incapacitated = FALSE

/datum/test_controller/subsystem/ai_agent/holopad/project_on_existing_projection_denied(mob/living/silicon/ai/agent_controlled/ai, obj/machinery/holopad/pad)
	pad.on_network = TRUE
	pad.masters[ai] = new /obj/effect/overlay/holo_pad_hologram(pad)
	var/list/action = list("type" = "project_on_holopad", "target_ref" = REF(pad))
	var/list/result = handle_agent_project_on_holopad(action, 1)
	TEST_ASSERT(!result["ok"], "Expected denial for existing projection")
	TEST_ASSERT_EQUAL(result["reason"], "failed", "Already-projected pad should return failed")
	QDEL_NULL(pad.masters[ai])

/datum/test_controller/subsystem/ai_agent/holopad/project_off_no_projection_denied(mob/living/silicon/ai/agent_controlled/ai, obj/machinery/holopad/pad)
	pad.on_network = TRUE
	var/list/action = list("type" = "project_off_holopad", "target_ref" = REF(pad))
	var/list/result = handle_agent_project_off_holopad(action, 1)
	TEST_ASSERT(!result["ok"], "Expected denial when not projecting")
	TEST_ASSERT_EQUAL(result["reason"], "failed", "No projection should return failed")

/datum/test_controller/subsystem/ai_agent/holopad/project_on_off_success(mob/living/silicon/ai/agent_controlled/ai, obj/machinery/holopad/pad)
	pad.on_network = TRUE
	var/list/on_action = list("type" = "project_on_holopad", "target_ref" = REF(pad))
	var/list/on_result = handle_agent_project_on_holopad(on_action, 1)
	TEST_ASSERT(on_result["ok"], "Expected success for project_on")

	pad.on_network = TRUE
	var/list/off_action = list("type" = "project_off_holopad", "target_ref" = REF(pad))
	var/list/off_result = handle_agent_project_off_holopad(off_action, 1)
	TEST_ASSERT(off_result["ok"], "Expected success for project_off")

/datum/test_controller/subsystem/ai_agent/holopad/hangup_no_calls_denied(mob/living/silicon/ai/agent_controlled/ai, obj/machinery/holopad/pad)
	var/list/action = list("type" = "hangup_holopad", "target_ref" = REF(pad))
	var/list/result = handle_agent_hangup_holopad(action, 1)
	TEST_ASSERT(!result["ok"], "Expected denial when no calls queued")
	TEST_ASSERT_EQUAL(result["reason"], "not_available", "No queued calls should return not_available")

/datum/test_controller/subsystem/ai_agent/holopad/hangup_success(mob/living/silicon/ai/agent_controlled/ai, obj/machinery/holopad/pad)
	pad.holo_calls += new /datum/holocall(pad, pad)
	var/list/action = list("type" = "hangup_holopad", "target_ref" = REF(pad))
	var/list/result = handle_agent_hangup_holopad(action, 1)
	TEST_ASSERT(result["ok"], "Expected success for hangup with queued calls")
	pad.holo_calls.Cut()

#undef ai_agent_test_reset_complete
