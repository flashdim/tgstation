/// Protocol cap on photo_summary, in characters.
#define AI_AGENT_PHOTO_SUMMARY_LIMIT 1000

/// Start a capture on the AI's silicon camera for an entity from the latest snapshot.
/datum/controller/subsystem/ai_agent/proc/handle_agent_take_picture(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	if(QDELETED(ai) || ai.stat == DEAD)
		return agent_action_result("take_picture", action_index, FALSE, "dead")
	if(ai.incapacitated || ai.control_disabled || !can_perceive_camera() || QDELETED(ai.eyeobj))
		return agent_action_result("take_picture", action_index, FALSE, "failed")

	var/obj/item/camera/siliconcam/camera = ai.aicamera
	if(QDELETED(camera) || !camera.can_take_picture(ai))
		return agent_action_result("take_picture", action_index, FALSE, "failed")
	if(!camera.on || camera.blending)
		return agent_action_result("take_picture", action_index, FALSE, "cooldown")

	var/target_ref = action["target_ref"]
	if(!istext(target_ref) || !snapshot_entity_refs[target_ref])
		return agent_action_result("take_picture", action_index, FALSE, "invalid_ref")
	var/atom/target = locate(target_ref)
	if(QDELETED(target) || isturf(target) || target == ai)
		return agent_action_result("take_picture", action_index, FALSE, "invalid_ref")
	if(!is_examine_target_visible(target, ai.eyeobj))
		return agent_action_result("take_picture", action_index, FALSE, "not_visible")
	// Ensure the capture signal is wired before the (asynchronous) capture runs; the
	// signal handler names agent-captured photos after their subject.
	watch_agent_camera(ai)
	if(!camera.attempt_picture(target, ai))
		return agent_action_result("take_picture", action_index, FALSE, "cooldown")

	var/text = replacetext("Captured image of [target.get_examine_name(ai)].", "\n", " ")
	var/list/result = agent_action_result("take_picture", action_index, TRUE)
	result["photo_summary"] = trim(ai.sanitize_agent_text(text, AI_AGENT_PHOTO_SUMMARY_LIMIT))
	return result

#undef AI_AGENT_PHOTO_SUMMARY_LIMIT
