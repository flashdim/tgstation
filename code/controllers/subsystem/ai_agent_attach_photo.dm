/// Maximum number of stored photos reported in one tick payload. Keep in sync with
/// MAX_STORED_PHOTOS in tgstation-agent (agent/app/protocol.py).
#define AI_AGENT_MAX_STORED_PHOTOS 32

/// Maximum length of a reported photo name, in characters.
#define AI_AGENT_PHOTO_NAME_LIMIT 128

/// Photos captured through the AI's own silicon camera, in capture order, tracked via
/// COMSIG_CAMERA_IMAGE_CAPTURED. Owned entirely by this subsystem so no shared camera code changes.
/datum/controller/subsystem/ai_agent/var/list/datum/picture/photo_order = list()

/// Weak ref to the camera currently feeding photo_order. Held weakly on purpose: a strong
/// reference here would outlive a deleted AI's camera and trip create_and_destroy's GC-failure
/// accounting. When the identity changes (new round, recovery, AI takeover) tracking resets
/// and the old camera stops reporting here.
/datum/controller/subsystem/ai_agent/var/datum/weakref/photo_watched_camera_ref

/// Point photo tracking at the AI's silicon camera. Call before anything that reads or
/// appends to photo_order; a camera identity change (fresh round) starts from an empty list.
/datum/controller/subsystem/ai_agent/proc/watch_agent_camera(mob/living/silicon/ai/agent_controlled/ai)
	var/obj/item/camera/siliconcam/camera = ai ? ai.aicamera : null
	var/obj/item/camera/siliconcam/watched = photo_watched_camera_ref?.resolve()
	if(watched == camera)
		return
	if(!QDELETED(watched))
		UnregisterSignal(watched, COMSIG_CAMERA_IMAGE_CAPTURED)
	photo_watched_camera_ref = camera ? WEAKREF(camera) : null
	photo_order = list()
	if(!QDELETED(camera))
		RegisterSignal(camera, COMSIG_CAMERA_IMAGE_CAPTURED, PROC_REF(on_agent_photo_captured))

/// Signal handler: every capture on the watched camera appends in capture order, so a photo's
/// [photo_N] ref is its 1-based position in photo_order. The watched camera only ever captures
/// through the agent's take_picture action (the agent AI is client-less and cannot click-intercept),
/// so every capture here is renamed after its subject for content-based disambiguation, and is
/// file-logged under the same config flag that gates human camera logging.
/datum/controller/subsystem/ai_agent/proc/on_agent_photo_captured(obj/source, atom/target, mob/user, datum/picture/picture)
	SIGNAL_HANDLER
	photo_order += picture
	if(!isnull(target) && !QDELETED(target) && !QDELETED(picture))
		// Name after the subject and WHERE it was photographed: the subject's area.
		// (The camera's own loc is its owner AI - agent cameras ride inside the AI.)
		var/area/photo_area = get_area(target)
		picture.picture_name = photo_area ? "Image of [target.name] (in [photo_area.name])" : "Image of [target.name]"
		if(CONFIG_GET(flag/picture_logging_camera))
			picture.log_to_file()

/// Build the agent-facing ref for stored photo number [index] (1-based position in the
/// subsystem's append-ordered photo list). Raw strings keep the literal brackets;
/// ordinary strings would treat a matched bracket pair as an embedded expression.
/datum/controller/subsystem/ai_agent/proc/agent_photo_ref(index)
	return @"[photo_" + "[index]" + @"]"

/// Serialize the most recent captured photos for the tick payload. Photo tracking is never
/// pruned, so a photo's [photo_N] ref stays valid for the whole round; only the most recent
/// AI_AGENT_MAX_STORED_PHOTOS are reported each tick. Returns null when no photos are tracked,
/// so the field is omitted from the payload.
/datum/controller/subsystem/ai_agent/proc/serialize_agent_photos(mob/living/silicon/ai/agent_controlled/ai)
	if(QDELETED(ai))
		return null
	watch_agent_camera(ai)
	if(!length(photo_order))
		return null
	var/list/result = list()
	var/first_index = max(1, length(photo_order) - AI_AGENT_MAX_STORED_PHOTOS + 1)
	for(var/index = first_index to length(photo_order))
		var/datum/picture/photo = photo_order[index]
		if(QDELETED(photo) || !istext(photo.picture_name))
			continue
		var/name = trim(ai.sanitize_agent_text(photo.picture_name, AI_AGENT_PHOTO_NAME_LIMIT))
		result += list(list("ref" = agent_photo_ref(index), "name" = name))
	if(!length(result))
		return null
	return result

/// Resolve an agent-supplied photo ref (see agent_photo_ref) to a stored picture. The game is
/// authoritative: malformed, out-of-bounds or deleted photos resolve to null so the calling
/// action fails with invalid_ref.
/datum/controller/subsystem/ai_agent/proc/resolve_agent_photo(photo_ref)
	if(QDELETED(agent_ai))
		return null
	if(!length(photo_order))
		return null
	if(!istext(photo_ref) || length_char(photo_ref) < 9 || \
		copytext(photo_ref, 1, 8) != @"[photo_" || copytext(photo_ref, length_char(photo_ref)) != @"]")
		return null
	var/number = text2num(copytext(photo_ref, 8, length_char(photo_ref)))
	if(!isnum(number) || number < 1 || number > length(photo_order) || number != round(number))
		return null
	var/datum/picture/photo = photo_order[number]
	if(QDELETED(photo))
		return null
	return photo

#undef AI_AGENT_MAX_STORED_PHOTOS
#undef AI_AGENT_PHOTO_NAME_LIMIT
