/// Restore the appearance config even if a test assertion aborts Run().
/datum/ai_agent_test_appearance_guard
	var/datum/config_entry/flag/entry
	var/old_value

/datum/ai_agent_test_appearance_guard/New(enabled = TRUE)
	. = ..()
	entry = config.entries_by_type[/datum/config_entry/flag/ai_agent_send_crew_appearance]
	old_value = entry.config_entry_value
	entry.config_entry_value = enabled

/datum/ai_agent_test_appearance_guard/Destroy()
	entry.config_entry_value = old_value
	entry = null
	return ..()

/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/appearance

/datum/unit_test/ai_agent_crew_appearance
	var/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/appearance/controller
	var/mob/living/silicon/ai/agent_controlled/ai
	var/turf/crew_turf

/datum/unit_test/ai_agent_crew_appearance/proc/setup()
	allocate(/datum/ai_agent_test_config_guard)
	crew_turf = run_loc_floor_bottom_left
	ai = allocate(/mob/living/silicon/ai/agent_controlled, crew_turf, null, /datum/ai_laws/default/asimov)
	controller = allocate(/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/appearance)
	controller.agent_ai = ai
	controller.test_eye_visible_turfs = list(crew_turf)
	ai.eyeobj.setLoc(crew_turf)

/datum/unit_test/ai_agent_crew_appearance/proc/spawn_crew()
	var/mob/living/carbon/human/crew = allocate(/mob/living/carbon/human/consistent, crew_turf)
	crew.mind_initialize()
	return crew

/datum/unit_test/ai_agent_crew_appearance/proc/crew_entity()
	var/list/snapshot = controller.build_tick_snapshot()
	TEST_ASSERT_NOTNULL(snapshot, "A visible turf must yield a snapshot")
	for(var/list/entity as anything in snapshot["entities"])
		if(entity["kind"] == "crew")
			return entity
	return null

/datum/unit_test/ai_agent_crew_appearance/proc/worn_slots(list/appearance)
	var/list/slots = list()
	for(var/list/worn as anything in appearance["worn"])
		slots[worn["slot"]] = worn["item"]
	return slots

/datum/unit_test/ai_agent_crew_appearance/Run()
	setup()
	var/mob/living/carbon/human/crew = spawn_crew()

	// With no visible crew the snapshot has no crew entities.
	crew.forceMove(run_loc_floor_top_right)
	allocate(/datum/ai_agent_test_appearance_guard)
	TEST_ASSERT_NULL(crew_entity(), "Crew outside the visible turfs must not appear")
	crew.forceMove(crew_turf)

	// The gate keeps the old wire shape when the flag is off.
	var/datum/ai_agent_test_appearance_guard/off_guard = new(FALSE)
	var/list/gated = crew_entity()
	TEST_ASSERT_NOTNULL(gated, "Visible crew must be reported")
	TEST_ASSERT(!("appearance" in gated) && !("held" in gated), "Appearance fields must stay off unless configured")
	qdel(off_guard)

	// Worn items, empty hands and a visible face.
	var/obj/item/clothing/under/color/grey/uniform = allocate(/obj/item/clothing/under/color/grey)
	crew.equip_to_slot_or_del(uniform, ITEM_SLOT_ICLOTHING)
	var/list/entity = crew_entity()
	var/list/appearance = entity["appearance"]
	TEST_ASSERT_NOTNULL(appearance, "Enabled config must add appearance to crew")
	TEST_ASSERT_EQUAL(appearance["face_obscured"], FALSE, "An uncovered face is visible")
	TEST_ASSERT_EQUAL(worn_slots(appearance)["uniform"], uniform.name, "A worn uniform must be listed")
	var/list/held = entity["held"]
	TEST_ASSERT_EQUAL(length(held), 2, "Both existing hands must be reported")
	for(var/list/hand as anything in held)
		TEST_ASSERT_NULL(hand["item"], "An empty hand must be explicitly null")
	TEST_ASSERT_EQUAL(held[1]["hand"], "left", "Hand index one is the left hand")
	TEST_ASSERT_EQUAL(held[2]["hand"], "right", "Hand index two is the right hand")

	// Held items, with markup stripped from the name.
	var/obj/item/storage/toolbox/mechanical/toolbox = allocate(/obj/item/storage/toolbox/mechanical)
	toolbox.name = "<b>toolbox</b>[repeat_string(200, "x")]"
	crew.put_in_l_hand(toolbox)
	held = crew_entity()["held"]
	TEST_ASSERT_NOTNULL(held[1]["item"], "A held item must be named")
	TEST_ASSERT(findtext(held[1]["item"], "<") == 0 && length(held[1]["item"]) <= 80, "Held item names must be sanitized and bounded")
	TEST_ASSERT_NULL(held[2]["item"], "The other hand stays empty")

	// An invisible held item is not reported, and its hand becomes unknown.
	toolbox.invisibility = INVISIBILITY_MAXIMUM
	held = crew_entity()["held"]
	TEST_ASSERT_EQUAL(length(held), 1, "An unseen item must not leak or masquerade as an empty hand")
	TEST_ASSERT_EQUAL(held[1]["hand"], "right", "Only the known hand remains")
	toolbox.invisibility = 0

	// Face-obscuring headgear hides the face, the identity and what it covers; the suit hides the uniform.
	var/obj/item/clothing/head/helmet/space/helmet = allocate(/obj/item/clothing/head/helmet/space)
	var/obj/item/clothing/suit/space/suit = allocate(/obj/item/clothing/suit/space)
	crew.equip_to_slot_or_del(helmet, ITEM_SLOT_HEAD)
	crew.equip_to_slot_or_del(suit, ITEM_SLOT_OCLOTHING)
	appearance = crew_entity()["appearance"]
	var/list/slots = worn_slots(appearance)
	TEST_ASSERT_EQUAL(appearance["face_obscured"], TRUE, "A face-covering helmet must obscure the face")
	TEST_ASSERT_EQUAL(appearance["visible_name"], "Unknown", "An obscured face must not reveal the real name")
	TEST_ASSERT_EQUAL(slots["head"], helmet.name, "The helmet itself is visible")
	TEST_ASSERT_EQUAL(slots["suit"], suit.name, "The suit is visible")
	TEST_ASSERT(!("uniform" in slots), "A uniform hidden by a suit must not leak")
	TEST_ASSERT_NOTEQUAL(crew_entity()["name"], crew.real_name, "The real name must not leak through the entity")

	// IDs and pocket contents are never reported.
	var/obj/item/card/id/card = allocate(/obj/item/card/id)
	crew.equip_to_slot_or_del(card, ITEM_SLOT_ID)
	slots = worn_slots(crew_entity()["appearance"])
	TEST_ASSERT(!("id" in slots) && !("pocket" in slots), "ID and pocket contents must not be reported")

/datum/unit_test/ai_agent_crew_appearance_limits

/datum/unit_test/ai_agent_crew_appearance_limits/Run()
	allocate(/datum/ai_agent_test_config_guard)
	allocate(/datum/ai_agent_test_appearance_guard)
	var/turf/crew_turf = run_loc_floor_bottom_left
	var/mob/living/silicon/ai/agent_controlled/ai = allocate(/mob/living/silicon/ai/agent_controlled, crew_turf, null, /datum/ai_laws/default/asimov)
	var/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/appearance/controller = allocate(/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/appearance)
	controller.agent_ai = ai
	controller.test_eye_visible_turfs = list(crew_turf)
	ai.eyeobj.setLoc(crew_turf)

	// Appearance data is dropped, not the entity, once the byte budget is spent.
	var/list/entity = list("kind" = "crew")
	var/mob/living/carbon/human/crew = allocate(/mob/living/carbon/human/consistent, crew_turf)
	controller.appearance_bytes_used = 1000000
	controller.add_crew_appearance(entity, crew, ai.eyeobj)
	TEST_ASSERT(!("appearance" in entity) && !("held" in entity), "An exhausted budget must omit appearance")
	controller.appearance_bytes_used = 0
	controller.add_crew_appearance(entity, crew, ai.eyeobj)
	TEST_ASSERT(("appearance" in entity) && ("held" in entity), "A fresh budget must include appearance")
	TEST_ASSERT_EQUAL(length(json_encode(entity)) < 65536, TRUE, "Appearance must stay under the request limit")

	// Invisible-man crew are left unknown.
	ADD_TRAIT(crew, TRAIT_INVISIBLE_MAN, TRAIT_SOURCE_UNIT_TESTS)
	entity = list("kind" = "crew")
	controller.add_crew_appearance(entity, crew, ai.eyeobj)
	TEST_ASSERT(!("appearance" in entity) && !("held" in entity), "Invisible crew must have unknown appearance")
