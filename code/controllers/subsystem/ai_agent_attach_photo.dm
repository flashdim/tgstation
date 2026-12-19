/// Maximum number of stored photos reported in one tick payload. Keep in sync with
/// MAX_STORED_PHOTOS in tgstation-agent (agent/app/protocol.py).
#define AI_AGENT_MAX_STORED_PHOTOS 32

/// Maximum length of a reported photo name, in characters.
#define AI_AGENT_PHOTO_NAME_LIMIT 128

/// Build the agent-facing ref for stored photo number [index] (1-based position in the
/// silicon camera's append-ordered photo list). Raw strings keep the literal brackets;
/// ordinary strings would treat a matched bracket pair as an embedded expression.
/datum/controller/subsystem/ai_agent/proc/agent_photo_ref(index)
	return @"[photo_" + "[index]" + @"]"

/// Serialize the most recent stored photos on the AI's silicon camera for the tick payload.
/// Photo storage is never pruned, so a photo's [photo_N] ref stays valid for the whole
/// round; only the most recent AI_AGENT_MAX_STORED_PHOTOS are reported each tick. Returns
/// null when the camera holds no pictures, so the field is omitted from the payload.
/datum/controller/subsystem/ai_agent/proc/serialize_agent_photos(mob/living/silicon/ai/agent_controlled/ai)
	if(QDELETED(ai))
		return null
	var/obj/item/camera/siliconcam/camera = ai.aicamera
	if(QDELETED(camera) || !length(camera.photo_order))
		return null
	var/list/result = list()
	var/first_index = max(1, length(camera.photo_order) - AI_AGENT_MAX_STORED_PHOTOS + 1)
	for(var/index = first_index to length(camera.photo_order))
		var/datum/picture/photo = camera.photo_order[index]
		if(QDELETED(photo) || !istext(photo.picture_name))
			continue
		var/name = trim(ai.sanitize_agent_text(photo.picture_name, AI_AGENT_PHOTO_NAME_LIMIT))
		result += list(list("ref" = agent_photo_ref(index), "name" = name))
	if(!length(result))
		return null
	return result

/// Resolve an agent-supplied photo ref (see agent_photo_ref) to a stored picture on the AI's
/// silicon camera. The game is authoritative: malformed, out-of-bounds or deleted photos
/// resolve to null so the calling action fails with invalid_ref.
/datum/controller/subsystem/ai_agent/proc/resolve_agent_photo(photo_ref)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	if(QDELETED(ai))
		return null
	var/obj/item/camera/siliconcam/camera = ai.aicamera
	if(QDELETED(camera) || !length(camera.photo_order))
		return null
	if(!istext(photo_ref) || length_char(photo_ref) < 9 || \
		copytext(photo_ref, 1, 8) != @"[photo_" || copytext(photo_ref, length_char(photo_ref)) != @"]")
		return null
	var/number = text2num(copytext(photo_ref, 8, length_char(photo_ref)))
	if(!isnum(number) || number < 1 || number > length(camera.photo_order) || number != round(number))
		return null
	var/datum/picture/photo = camera.photo_order[number]
	if(QDELETED(photo))
		return null
	return photo

#undef AI_AGENT_MAX_STORED_PHOTOS
#undef AI_AGENT_PHOTO_NAME_LIMIT
