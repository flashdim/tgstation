/// Holopad action handlers for AI agent dispatcher (#76)
///
/// Four additive v1 actions (speak, hangup, project_on, project_off), snapshot perception
/// for kind == "holopad", and holopad_call event serialization from queued datum/holocalls.

#define AI_AGENT_HOLOPAD_NAME_LIMIT 64

/datum/controller/subsystem/ai_agent
	/// Track emitted holocall refs to prevent duplicates in tick events
	var/list/emitted_holocall_refs = list()

/// Speaks through the AI's active holopad projection (#76 follow-up; replaces the mislabeled
/// call_holopad, which only re-toggled the projection and never dialed -- queuing a real holocall
/// requires a living caller standing on the pad, which an AI can never be).
/datum/controller/subsystem/ai_agent/proc/handle_agent_speak_via_holopad(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	if(QDELETED(ai) || ai.stat == DEAD)
		return agent_action_result("speak_via_holopad", action_index, FALSE, "dead")

	// Same speech guards as say_radio: sanitize first (holopad_talk speaks unsanitized), then
	// reject empty/IC-filtered/emote-formatted payloads. Validation precedes world-state checks
	// so malformed actions fail deterministically regardless of projection state.
	var/message = trim(ai.sanitize_agent_text(action["message"], 500))
	if(!length(message))
		return agent_action_result("speak_via_holopad", action_index, FALSE, "invalid_args")
	if(is_ic_filtered(message) || is_soft_ic_filtered(message))
		return agent_action_result("speak_via_holopad", action_index, FALSE, "invalid_args")
	if(ai.get_message_mods(message, list()) != message || findtext(message, "*"))
		return agent_action_result("speak_via_holopad", action_index, FALSE, "invalid_args")

	// holopad_talk() needs an active projection owned by this AI (ai.current is set/cleared by
	// set_holo/unset_holo); refuse cleanly without one instead of surfacing its to_chat warning.
	var/obj/machinery/holopad/pad = ai.current
	if(!istype(pad) || !pad.is_operational || !LAZYLEN(pad.masters) || !pad.masters[ai])
		return agent_action_result("speak_via_holopad", action_index, FALSE, "not_available")

	// Logs "HOLOPAD in [area]" via log_sayverb_talk and speaks through the hologram overlay.
	ai.holopad_talk(message)

	// Agent speech is call activity too, so an answered call doesn't idle-close mid-conversation
	// (HOLOPAD_CALL_IDLE_TIMEOUT); the pad's Hear() relay may not see hologram speech directly.
	// NB: `call` is a DM keyword and cannot be used as a variable name.
	for(var/datum/holocall/active_call as anything in pad.holo_calls)
		active_call.note_activity()
	if(pad.outgoing_call)
		pad.outgoing_call.note_activity()
	return agent_action_result("speak_via_holopad", action_index, TRUE)

/datum/controller/subsystem/ai_agent/proc/handle_agent_hangup_holopad(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	if(QDELETED(ai) || ai.stat == DEAD)
		return agent_action_result("hangup_holopad", action_index, FALSE, "dead")

	var/list/resolved = resolve_action_target(action["target_ref"], /obj/machinery/holopad)
	if(!istype(resolved, /list) || !resolved["target"])
		return agent_action_result("hangup_holopad", action_index, FALSE, resolved?["reason"] || "invalid_ref")

	var/obj/machinery/holopad/pad = resolved["target"]
	if(!pad.is_operational || !LAZYLEN(pad.holo_calls))
		return agent_action_result("hangup_holopad", action_index, FALSE, "not_available")

	pad.hangup_all_calls()
	return agent_action_result("hangup_holopad", action_index, TRUE)

/datum/controller/subsystem/ai_agent/proc/handle_agent_project_on_holopad(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	if(QDELETED(ai) || ai.stat == DEAD)
		return agent_action_result("project_on_holopad", action_index, FALSE, "dead")

	var/list/resolved = resolve_action_target(action["target_ref"], /obj/machinery/holopad)
	if(!istype(resolved, /list) || !resolved["target"])
		return agent_action_result("project_on_holopad", action_index, FALSE, resolved?["reason"] || "invalid_ref")

	var/obj/machinery/holopad/pad = resolved["target"]
	if(!pad.is_operational || !pad.on_network)
		return agent_action_result("project_on_holopad", action_index, FALSE, "not_available")

	// Answer any incoming calls on this pad before projecting
	for(var/datum/holocall/incoming_call as anything in pad.holo_calls)
		if(incoming_call.connected_holopad)
			continue // Already answered by another pad
		incoming_call.Answer(pad)
		break // Only answer the first one

	// Check if already projecting (masters may be null if never initialized)
	if(pad.masters && istype(pad.masters[ai], /obj/effect/overlay/holo_pad_hologram))
		return agent_action_result("project_on_holopad", action_index, FALSE, "failed")

	pad.attack_ai_secondary(ai)
	return agent_action_result("project_on_holopad", action_index, TRUE)

/datum/controller/subsystem/ai_agent/proc/handle_agent_project_off_holopad(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	if(QDELETED(ai) || ai.stat == DEAD)
		return agent_action_result("project_off_holopad", action_index, FALSE, "dead")

	var/list/resolved = resolve_action_target(action["target_ref"], /obj/machinery/holopad)
	if(!istype(resolved, /list) || !resolved["target"])
		return agent_action_result("project_off_holopad", action_index, FALSE, resolved?["reason"] || "invalid_ref")

	var/obj/machinery/holopad/pad = resolved["target"]
	if(!pad.is_operational || !LAZYLEN(pad.masters))
		return agent_action_result("project_off_holopad", action_index, FALSE, "not_available")

	// Defensive check: masters should exist if LAZYLEN > 0, but guard anyway
	if(!pad.masters || !istype(pad.masters[ai], /obj/effect/overlay/holo_pad_hologram))
		return agent_action_result("project_off_holopad", action_index, FALSE, "failed")

	pad.clear_holo(ai)
	return agent_action_result("project_off_holopad", action_index, TRUE)

/// Emit holopad_call events from pads with queued incoming calls (#76).
/// Called during tick construction after build_tick_snapshot to serialize untrusted caller data.
/// Deliberately not gated on camera visibility, same reasoning as the presence-request emitter:
/// a ringing pad is exactly what should pull the agent's view toward it. Gating meant calls only
/// ever reached the agent when the camera already happened to look at the pad, so answering one
/// from anywhere else timed out with "No answer received." The event text names the pad's area so
/// the agent can jump straight to the right camera.
/datum/controller/subsystem/ai_agent/proc/emit_holopad_call_events(mob/living/silicon/ai/agent_controlled/ai)
	if(!istype(ai, /mob/living/silicon/ai/agent_controlled))
		return

	var/static/datum/holocall/last_emitted_call = null
	for(var/obj/machinery/holopad/pad as anything in SSmachines.get_machines_by_type_and_subtypes(/obj/machinery/holopad))
		if(QDELETED(pad) || !pad.is_operational || !LAZYLEN(pad.holo_calls))
			continue

		for(var/datum/holocall/holo_call as anything in pad.holo_calls)
			if(QDELETED(holo_call) || holo_call == last_emitted_call)
				continue

			var/ref_key = REF(holo_call)
			if(ref_key in emitted_holocall_refs)
				continue

			emitted_holocall_refs += ref_key
			last_emitted_call = holo_call

			var/mob/living/caller_mob = holo_call.user
			if(!caller_mob || QDELETED(caller_mob))
				continue

			var/caller_name = ai.sanitize_agent_text(caller_mob.name, AI_AGENT_HOLOPAD_NAME_LIMIT)
			var/caller_job = caller_mob.mind?.assigned_role?.title || "Unknown"
			caller_job = ai.sanitize_agent_text(caller_job, AI_AGENT_HOLOPAD_NAME_LIMIT)
			var/area/pad_area = get_area(pad)
			var/area_name = pad_area ? ai.sanitize_agent_text(pad_area.name, AI_AGENT_HOLOPAD_NAME_LIMIT) : "an unknown area"

			var/list/event = list(
				"type" = "holopad_call",
				"time" = world.time / 10,
				"source" = caller_name,
				"job" = caller_job,
				"text" = "Incoming call from [caller_name] at [area_name].",
				"ref" = REF(pad)
			)

			ai.enqueue_agent_event(event)

/// Emit holopad_presence_request events for pads with an unreported presence request (#76
/// follow-up). Deliberately not gated on camera visibility: the point of a presence request is
/// to prompt the agent to jump to the requester's area, which is what makes the pad visible in
/// the first place. The pad ref may therefore not be in the current snapshot until the agent
/// jumps; projecting before jumping fails action validation and the agent can retry after.
/datum/controller/subsystem/ai_agent/proc/emit_holopad_presence_request_events(mob/living/silicon/ai/agent_controlled/ai)
	if(!istype(ai, /mob/living/silicon/ai/agent_controlled))
		return
	for(var/obj/machinery/holopad/pad as anything in SSmachines.get_machines_by_type_and_subtypes(/obj/machinery/holopad))
		if(QDELETED(pad) || !pad.is_operational)
			continue
		var/mob/requester = pad.agent_presence_requester
		if(!requester)
			continue
		if(QDELETED(requester))
			// Requester left the round before we could report it; drop the stale slot.
			pad.agent_presence_requester = null
			pad.agent_presence_emitted = FALSE
			continue
		if(pad.agent_presence_emitted)
			continue
		pad.agent_presence_emitted = TRUE

		var/area/pad_area = get_area(pad)
		var/area_name = pad_area ? ai.sanitize_agent_text(pad_area.name, AI_AGENT_HOLOPAD_NAME_LIMIT) : "an unknown area"
		var/requester_name = ai.sanitize_agent_text(requester.name, AI_AGENT_HOLOPAD_NAME_LIMIT)
		var/requester_job = requester.mind?.assigned_role?.title || "Unknown"
		requester_job = ai.sanitize_agent_text(requester_job, AI_AGENT_HOLOPAD_NAME_LIMIT)

		var/list/event = list(
			"type" = "holopad_presence_request",
			"time" = world.time / 10,
			"source" = requester_name,
			"job" = requester_job,
			"text" = "[requester_name] requests your presence at [area_name].",
			"ref" = REF(pad)
		)

		ai.enqueue_agent_event(event)

#undef AI_AGENT_HOLOPAD_NAME_LIMIT
