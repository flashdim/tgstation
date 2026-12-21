/// Maximum length (Unicode code points) for a sanitised shuttle call-block reason in tick feedback.
#define AI_AGENT_STATION_TEXT_LIMIT 256

/// Call the emergency shuttle through SSshuttle.requestEvac(), exactly as the AI verb and
/// comms console do, but without their client-dependent prompt. All game logging, deadchat,
/// blackbox and admin behaviour is preserved inside requestEvac().
/datum/controller/subsystem/ai_agent/proc/handle_agent_call_emergency_shuttle(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	if(QDELETED(ai) || ai.stat == DEAD)
		return agent_action_result("call_emergency_shuttle", action_index, FALSE, "dead")
	if(ai.incapacitated || ai.control_disabled)
		return agent_action_result("call_emergency_shuttle", action_index, FALSE, "failed")

	var/reason = trim(ai.sanitize_agent_text(action["reason"], 500))
	// The comms console enforces this unconditionally; requestEvac() only does so above green.
	if(length_char(reason) < CALL_SHUTTLE_REASON_LENGTH)
		return agent_action_result("call_emergency_shuttle", action_index, FALSE, "invalid_args")
	if(SSshuttle.canEvac() != TRUE)
		return agent_action_result("call_emergency_shuttle", action_index, FALSE, "not_available")

	SSshuttle.requestEvac(ai, reason)
	return agent_action_result("call_emergency_shuttle", action_index, TRUE)

/// Shared resolver for comms-console actions. The AI is always authenticated as silicon
/// in-game, so the remaining gates are console type/visibility/reach, non-syndicate status,
/// communication availability and power/broken state — all revalidated here.
/// Syndicate consoles are traitor devices; the agent never uses them.
/datum/controller/subsystem/ai_agent/proc/resolve_agent_comms_console(console_ref)
	var/list/resolution = resolve_action_target(console_ref, /obj/machinery/computer/communications)
	if(!resolution["target"])
		return resolution
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	var/obj/machinery/computer/communications/console = resolution["target"]
	if(ai.incapacitated || ai.control_disabled || !ai.can_interact_with(console) || \
		console.syndicate || !console.has_communication() || \
		(console.machine_stat & (NOPOWER|BROKEN)))
		return list("reason" = "not_available")
	return list("target" = console)

/// Set the security level through a comms console, mirroring the console's silicon path:
/// only green/blue, no swipe needed, doomsday lock at delta or above. The console's
/// log_message/message_admins/deadchat lines are replicated with the AI as user.
/datum/controller/subsystem/ai_agent/proc/handle_agent_set_security_level(list/action, action_index)
	var/list/resolution = resolve_agent_comms_console(action["console_ref"])
	if(!resolution["target"])
		return agent_action_result("set_security_level", action_index, FALSE, resolution["reason"])

	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	var/obj/machinery/computer/communications/console = resolution["target"]

	var/new_sec_level = SSsecurity_level.text_level_to_number(action["level"])
	if(new_sec_level != SEC_LEVEL_GREEN && new_sec_level != SEC_LEVEL_BLUE)
		return agent_action_result("set_security_level", action_index, FALSE, "invalid_args")
	if(SSsecurity_level.get_current_level_as_number() >= SEC_LEVEL_DELTA)
		return agent_action_result("set_security_level", action_index, FALSE, "not_available")
	if(SSsecurity_level.get_current_level_as_number() == new_sec_level)
		return agent_action_result("set_security_level", action_index, FALSE, "not_available")

	SSsecurity_level.set_level(new_sec_level)

	ai.log_message("changed the security level to [action["level"]] with [console].", LOG_GAME)
	message_admins("[ADMIN_LOOKUPFLW(ai)] has changed the security level to [action["level"]] with [console] at [AREACOORD(ai)].")
	deadchat_broadcast(" has changed the security level to [action["level"]] with [console] at [span_name("[get_area_name(ai, TRUE)]")].", span_name("[ai.real_name]"), ai, message_type=DEADCHAT_ANNOUNCEMENT)

	return agent_action_result("set_security_level", action_index, TRUE)

/// Toggle emergency maintenance access through a comms console. The console owns the
/// cooldown bookkeeping (a few free uses, then EMERGENCY_ACCESS_COOLDOWN); consult it
/// before toggling so the agent sees the same denial as a human AI.
/datum/controller/subsystem/ai_agent/proc/handle_agent_toggle_emergency_access(list/action, action_index)
	var/list/resolution = resolve_agent_comms_console(action["console_ref"])
	if(!resolution["target"])
		return agent_action_result("toggle_emergency_access", action_index, FALSE, resolution["reason"])

	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	var/obj/machinery/computer/communications/console = resolution["target"]

	if(console.emergency_access_cooldown(ai))
		return agent_action_result("toggle_emergency_access", action_index, FALSE, "cooldown")

	if(GLOB.emergency_access)
		revoke_maint_all_access()
		ai.log_message("disabled emergency maintenance access.", LOG_GAME)
		message_admins("[ADMIN_LOOKUPFLW(ai)] disabled emergency maintenance access.")
		deadchat_broadcast(" disabled emergency maintenance access at [span_name("[get_area_name(ai, TRUE)]")].", span_name("[ai.real_name]"), ai, message_type = DEADCHAT_ANNOUNCEMENT)
	else
		make_maint_all_access()
		ai.log_message("enabled emergency maintenance access.", LOG_GAME)
		message_admins("[ADMIN_LOOKUPFLW(ai)] enabled emergency maintenance access.")
		deadchat_broadcast(" enabled emergency maintenance access at [span_name("[get_area_name(ai, TRUE)]")].", span_name("[ai.real_name]"), ai, message_type = DEADCHAT_ANNOUNCEMENT)

	return agent_action_result("toggle_emergency_access", action_index, TRUE)

/// Set the two-line station status display through a comms console.
/datum/controller/subsystem/ai_agent/proc/handle_agent_set_status_message(list/action, action_index)
	var/list/resolution = resolve_agent_comms_console(action["console_ref"])
	if(!resolution["target"])
		return agent_action_result("set_status_message", action_index, FALSE, resolution["reason"])

	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	var/obj/machinery/computer/communications/console = resolution["target"]

	var/line_one = reject_bad_text(trim(action["upper_text"]), MAX_STATUS_LINE_LENGTH) || ""
	var/line_two = reject_bad_text(trim(action["lower_text"]), MAX_STATUS_LINE_LENGTH) || ""
	console.post_status("message", line_one, line_two)
	console.last_status_display = list(line_one, line_two)

	return agent_action_result("set_status_message", action_index, TRUE)

/// Set the station status display picture through a comms console, replicating the
/// console's mapping: state pictures post directly, "currentalert" follows the live
/// alert level, everything else posts as an alert.
/datum/controller/subsystem/ai_agent/proc/handle_agent_set_status_picture(list/action, action_index)
	var/list/resolution = resolve_agent_comms_console(action["console_ref"])
	if(!resolution["target"])
		return agent_action_result("set_status_picture", action_index, FALSE, resolution["reason"])

	var/obj/machinery/computer/communications/console = resolution["target"]
	var/picture = action["picture"]
	if(!(picture in GLOB.status_display_approved_pictures))
		return agent_action_result("set_status_picture", action_index, FALSE, "invalid_args")

	if(picture in GLOB.status_display_state_pictures)
		console.post_status(picture)
	else if(picture == "currentalert")
		console.post_status("alert", SSsecurity_level?.current_security_level?.status_display_icon_state || "greenalert")
	else
		console.post_status("alert", picture)

	return agent_action_result("set_status_picture", action_index, TRUE)

/// Additive station-state feedback for the tick request: shuttle mode/timer/can-call
/// (mirroring SSshuttle.canEvac()), current alert level and emergency-access state.
/// Returns null when the shuttle subsystem cannot be serialised; the caller omits
/// the "station" field in that case.
/datum/controller/subsystem/ai_agent/proc/serialize_station_state()
	if(QDELETED(SSshuttle) || QDELETED(SSshuttle.emergency))
		return null

	var/list/shuttle = list(
		"mode" = SSshuttle.emergency.mode,
		"time_left_ds" = null,
	)
	var/time_left = SSshuttle.emergency.timeLeft(1)
	if(isnum(time_left) && time_left > 0)
		shuttle["time_left_ds"] = round(time_left)

	var/can_evac_or_fail_reason = SSshuttle.canEvac()
	shuttle["can_call"] = can_evac_or_fail_reason == TRUE
	if(can_evac_or_fail_reason != TRUE)
		shuttle["call_block_reason"] = strip_html_full(can_evac_or_fail_reason, AI_AGENT_STATION_TEXT_LIMIT)

	return list(
		"shuttle" = shuttle,
		"alert_level" = SSsecurity_level.get_current_level_as_text(),
		"emergency_access" = GLOB.emergency_access,
	)

#undef AI_AGENT_STATION_TEXT_LIMIT
