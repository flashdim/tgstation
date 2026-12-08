/// Protocol limits for crew appearance fields; keep in sync with the agent protocol.
#define AI_AGENT_APPEARANCE_TEXT_LIMIT 80
#define AI_AGENT_MAX_WORN_ITEMS 16
#define AI_AGENT_MAX_HELD_HANDS 2
/// Keeps appearance data well inside the 64 KiB tick body limit alongside the other tick fields.
#define AI_AGENT_APPEARANCE_BYTE_BUDGET 30000

/datum/controller/subsystem/ai_agent
	/// Appearance bytes already added to the snapshot being built.
	var/appearance_bytes_used = 0

/// Add the optional appearance and held fields to a crew entity, only with what the AI's eye could see.
/datum/controller/subsystem/ai_agent/proc/add_crew_appearance(list/entity, atom/target, mob/eye/camera/ai/eye)
	if(!CONFIG_GET(flag/ai_agent_send_crew_appearance) || !ishuman(target))
		return
	var/mob/living/carbon/human/human = target
	// Omitted fields mean unknown, which is safer than describing someone the AI cannot actually see.
	if(HAS_TRAIT(human, TRAIT_INVISIBLE_MAN))
		return
	var/list/appearance = list(
		"face_obscured" = !!human.is_face_obscured(),
		"worn" = serialize_visible_worn_items(human, eye),
	)
	var/visible_name = sanitize_appearance_text(human.get_visible_name())
	if(visible_name)
		appearance["visible_name"] = visible_name
	var/list/held = serialize_visible_held_items(human, eye)
	var/list/addition = list("appearance" = appearance, "held" = held)
	var/addition_size = length(json_encode(addition))
	if(appearance_bytes_used + addition_size > AI_AGENT_APPEARANCE_BYTE_BUDGET)
		return
	appearance_bytes_used += addition_size
	entity["appearance"] = appearance
	entity["held"] = held

/// Strip markup and control characters; null when nothing printable is left.
/datum/controller/subsystem/ai_agent/proc/sanitize_appearance_text(text)
	if(!istext(text))
		return null
	var/clean = strip_html_full(text, AI_AGENT_APPEARANCE_TEXT_LIMIT)
	if(!istext(clean) || !length(trim(clean)))
		return null
	return clean

/// Whether an item on a human can be seen by the AI eye, mirroring what is drawn on the mob.
/datum/controller/subsystem/ai_agent/proc/is_item_visible(obj/item/item, mob/eye/camera/ai/eye)
	if(QDELETED(item) || item.invisibility > eye.see_invisible)
		return FALSE
	if(item.item_flags & (ABSTRACT|HAND_ITEM))
		return FALSE
	return !HAS_TRAIT(item, TRAIT_NO_WORN_ICON) && !HAS_TRAIT(item, TRAIT_EXAMINE_SKIP)

/// Worn items in protocol slot order. IDs and pockets are never reported: their contents are not visible.
/datum/controller/subsystem/ai_agent/proc/serialize_visible_worn_items(mob/living/carbon/human/human, mob/eye/camera/ai/eye)
	var/hidden = human.obscured_slots
	var/list/slots = list(
		list("head", human.head, HIDEHEADGEAR),
		list("mask", human.wear_mask, HIDEMASK),
		list("eyes", human.glasses, HIDEEYES),
		list("ears", human.ears, HIDEEARS),
		list("neck", human.wear_neck, HIDENECK),
		list("uniform", human.w_uniform, HIDEJUMPSUIT),
		list("suit", human.wear_suit, NONE),
		list("back", human.back, NONE),
		list("belt", human.belt, HIDEBELT),
		list("gloves", human.gloves, HIDEGLOVES),
		list("shoes", human.shoes, HIDESHOES),
		list("suit_storage", human.s_store, HIDESUITSTORAGE),
	)
	var/list/worn = list()
	for(var/list/slot_data as anything in slots)
		var/obj/item/item = slot_data[2]
		if(!item || (hidden & slot_data[3]) || !is_item_visible(item, eye))
			continue
		var/item_name = sanitize_appearance_text(item.name)
		if(!item_name)
			continue
		worn += list(list("slot" = slot_data[1], "item" = item_name))
		if(length(worn) >= AI_AGENT_MAX_WORN_ITEMS)
			break
	return worn

/// Held items per hand; an existing empty hand is reported with a null item, unknown hands are omitted.
/datum/controller/subsystem/ai_agent/proc/serialize_visible_held_items(mob/living/carbon/human/human, mob/eye/camera/ai/eye)
	var/list/held = list()
	for(var/hand_index in 1 to min(length(human.held_items), AI_AGENT_MAX_HELD_HANDS))
		if(hand_index > length(human.hand_bodyparts) || !human.hand_bodyparts[hand_index])
			continue
		var/obj/item/item = human.held_items[hand_index]
		var/item_name
		if(item)
			if(!is_item_visible(item, eye))
				continue
			item_name = sanitize_appearance_text(item.name) || "item"
		held += list(list("hand" = IS_LEFT_INDEX(hand_index) ? "left" : "right", "item" = item_name))
	return held

#undef AI_AGENT_APPEARANCE_TEXT_LIMIT
#undef AI_AGENT_MAX_WORN_ITEMS
#undef AI_AGENT_MAX_HELD_HANDS
#undef AI_AGENT_APPEARANCE_BYTE_BUDGET
