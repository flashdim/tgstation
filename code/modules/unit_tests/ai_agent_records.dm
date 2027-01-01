/// Records actions: the agent reads and writes crew records through visible records
/// consoles. Coverage mirrors ai_agent_shuttle_comms: snapshot entities, payload shape
/// and sanitisation, caps, console gates (type/syndicate/power/broken), per-console
/// cooldowns, stale refs, and the dead-AI gate — plus the #188 write matrix:
/// record_ref targeting/manifest scoping, enum mapping and the arrest-with-crimes rule,
/// no-op detection (#171 trap), note sanitisation parity with the TGUI paths, the
/// three-note medical trim, EMP non-gating (frozen #161 decision), and AI-state gates.

// A null batch return means the action gate rejected this tick; record the full gate
// state as a normal assertion failure instead of crashing on an index runtime.
/datum/unit_test/ai_agent_records_action/proc/do_action(datum/controller/subsystem/ai_agent/controller, list/action)
	// Station power events can trip the AI's restore-power routine while a test sleeps between probes;
	// that gate path is covered by ai_agent_lifecycle. Clear it here (atomic with respect to timers,
	// since no world.tick runs between these statements) so this feature test stays deterministic.
	controller.agent_ai?.setAiRestorePowerRoutine(POWER_RESTORATION_OFF)
	var/list/results = controller.handle_tick_actions(list(action))
	if(!islist(results))
		var/mob/living/silicon/ai/agent_controlled/probe_ai = controller.agent_ai
		TEST_FAIL("The batch gate rejected a [action["type"]] probe: cfg=[CONFIG_GET(flag/ai_agent_enabled)] reset=[controller.reset_complete]/[controller.reset_pending] can_send_tick=[controller.can_send_tick()] recheck=[controller.can_send_tick()] qdel=[QDELETED(probe_ai)] loc_type=[probe_ai?.loc?.type] loc=[probe_ai?.loc?.x],[probe_ai?.loc?.y],[probe_ai?.loc?.z] shunted=[probe_ai?.shunted] power_routine=[probe_ai?.aiRestorePowerRoutine] controlled=[probe_ai?.is_agent_controlled] key_set=[!isnull(probe_ai?.key)] client_set=[!isnull(probe_ai?.client)] stat=[probe_ai?.stat] ai_ref=[REF(controller.agent_ai)]")
	return results ? results[1] : null

/datum/unit_test/ai_agent_records_action/proc/read_security(datum/controller/subsystem/ai_agent/controller, console_ref)
	return do_action(controller, list("type" = "read_security_records", "console_ref" = console_ref))

/datum/unit_test/ai_agent_records_action/proc/read_medical(datum/controller/subsystem/ai_agent/controller, console_ref)
	return do_action(controller, list("type" = "read_medical_records", "console_ref" = console_ref))

// Look a manifest record up by name inside a read payload; records arrive in manifest
// order, so name lookup keeps the test independent of that order.
/datum/unit_test/ai_agent_records_action/proc/find_record(list/result, key, record_name)
	var/list/records = result[key]["records"]
	for(var/list/entry in records)
		if(entry["name"] == record_name)
			return entry
	return null

/datum/unit_test/ai_agent_records_action/Run()
	allocate(/datum/ai_agent_test_config_guard)
	var/turf/seen_turf = run_loc_floor_bottom_left
	var/turf/unseen_turf = run_loc_floor_top_right
	var/mob/living/silicon/ai/agent_controlled/ai = allocate(/mob/living/silicon/ai/agent_controlled, seen_turf, null, /datum/ai_laws/default/asimov)
	var/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot/controller = allocate(/datum/controller/subsystem/ai_agent/test_reset/camera_snapshot)
	controller.agent_ai = ai
	controller.reset_complete = TRUE
	controller.round_id = "records"
	controller.actions_enabled = TRUE
	allocate(/datum/ai_agent_test_agent_guard, ai)
	ai.eyeobj.setLoc(seen_turf)
	controller.test_eye_visible_turfs = list(seen_turf)
	controller.hidden_camera_turf = unseen_turf
	// Camera coverage is map-dependent; install a camera over the test turf so
	// can_see() succeeds on every station map (same pattern as ai_agent_shuttle_comms).
	var/obj/machinery/camera/camera = allocate(/obj/machinery/camera, seen_turf)
	camera.c_tag = "Records Test"
	var/datum/camerachunk/chunk = SScameras.generate_chunk(seen_turf.x, seen_turf.y, seen_turf.z)
	chunk.update()
	var/obj/machinery/computer/records/security/security_console = allocate(/obj/machinery/computer/records/security, seen_turf)
	security_console.invisibility = 0
	var/obj/machinery/computer/records/medical/medical_console = allocate(/obj/machinery/computer/records/medical, seen_turf)
	medical_console.invisibility = 0
	TEST_ASSERT(ai.can_see(security_console), "The test AI must have camera coverage of the records consoles")

	TEST_ASSERT_NULL(ai.client, "The test AI must be client-less")

	// Both consoles appear as records_console entities carrying their type flag.
	var/list/snapshot = controller.build_tick_snapshot()
	var/found_security = FALSE
	var/found_medical = FALSE
	for(var/list/entity in snapshot["entities"])
		if(entity["ref"] == REF(security_console))
			found_security = TRUE
			TEST_ASSERT_EQUAL(entity["kind"], "records_console", "The security console must appear as a records_console entity")
			TEST_ASSERT("security" in entity["state"], "The security console must carry a security state flag: [entity["state"]]")
			TEST_ASSERT(!("no_power" in entity["state"]) && !("broken" in entity["state"]) && !("syndicate" in entity["state"]), "A healthy console must carry no extra state flags: [entity["state"]]")
		else if(entity["ref"] == REF(medical_console))
			found_medical = TRUE
			TEST_ASSERT_EQUAL(entity["kind"], "records_console", "The medical console must appear as a records_console entity")
			TEST_ASSERT("medical" in entity["state"], "The medical console must carry a medical state flag: [entity["state"]]")
	TEST_ASSERT(found_security, "The visible security console must be present in the snapshot")
	TEST_ASSERT(found_medical, "The visible medical console must be present in the snapshot")

	// Manifest fixtures. /datum/record/crew registers itself in GLOB.manifest.general on
	// New() and unregisters in Destroy(); fields are set after allocation because the
	// record New() takes only named parameters.
	var/datum/record/crew/officer = allocate(/datum/record/crew)
	officer.name = "Ada Law"
	officer.rank = "Security Officer"
	officer.age = 34
	officer.gender = "Female"
	officer.voice = "<b>Measured</b> voice"
	officer.wanted_status = WANTED_ARREST
	officer.security_note = "Known <i>troublemaker</i>"
	var/datum/crime/theft = allocate(/datum/crime)
	theft.name = "Petty Theft"
	theft.details = "Stole a tool"
	theft.author = "Officer Smith"
	theft.valid = TRUE
	officer.crimes += theft
	var/datum/crime/voided = allocate(/datum/crime)
	voided.name = "Vandalism"
	voided.author = "Officer Smith"
	voided.valid = FALSE
	officer.crimes += voided
	var/datum/crime/citation/ticket = allocate(/datum/crime/citation)
	ticket.name = "Disorderly Conduct"
	ticket.details = "Started a bar fight"
	ticket.author = "Officer Jones"
	ticket.fine = 100
	officer.citations += ticket
	var/datum/record/crew/volunteer = allocate(/datum/record/crew)
	volunteer.name = "Bob Builder"
	volunteer.rank = "Assistant"
	volunteer.age = null
	var/datum/medical_note/note = allocate(/datum/medical_note)
	note.author = "Doctor"
	note.content = "Recovered well"
	note.time = round_timestamp()
	volunteer.medical_notes += note

	// Security read: sanitised, mapped to wire literals, and free of medical fields.
	controller.action_cooldowns = list()
	var/list/result = read_security(controller, REF(security_console))
	TEST_ASSERT(result["ok"], "Security records must be readable: [result["reason"]]")
	TEST_ASSERT_EQUAL(result["security_records"]["truncated"], FALSE, "A small manifest must not be truncated")
	TEST_ASSERT_EQUAL(length(result["security_records"]["records"]), 2, "Both manifest records must be exposed")
	var/list/security_record = find_record(result, "security_records", "Ada Law")
	TEST_ASSERT(!!security_record, "The security officer's record must be exposed")
	if(security_record)
		TEST_ASSERT_EQUAL(security_record["age"], 34, "Record ages must be exposed as numbers")
		TEST_ASSERT_EQUAL(security_record["gender"], "Female", "Record genders must be exposed")
		TEST_ASSERT_EQUAL(security_record["rank"], "Security Officer", "Record ranks must be exposed")
		TEST_ASSERT_EQUAL(security_record["wanted_status"], "arrest", "Wanted statuses must map to wire literals")
		TEST_ASSERT_EQUAL(security_record["voice"], "Measured voice", "Record text must be HTML-stripped")
		TEST_ASSERT_EQUAL(security_record["security_note"], "Known troublemaker", "Security notes must be HTML-stripped")
		TEST_ASSERT(!("character_appearance" in security_record), "Image-only fields must be omitted")
		TEST_ASSERT_EQUAL(length(security_record["crimes"]), 2, "Both crimes must be exposed")
		var/list/wire_theft = null
		for(var/list/crime_entry in security_record["crimes"])
			if(crime_entry["name"] == "Petty Theft")
				wire_theft = crime_entry
		TEST_ASSERT(!!wire_theft, "The theft crime must be exposed")
		if(wire_theft)
			TEST_ASSERT_EQUAL(wire_theft["details"], "Stole a tool", "Crime details must be exposed")
			TEST_ASSERT_EQUAL(wire_theft["author"], "Officer Smith", "Crime authors must be exposed")
			TEST_ASSERT_EQUAL(wire_theft["valid"], TRUE, "Active crimes must report valid=true")
			TEST_ASSERT(istext(wire_theft["time"]), "Crime timestamps must be exposed as text")
		var/list/wire_voided = null
		for(var/list/crime_entry in security_record["crimes"])
			if(crime_entry["name"] == "Vandalism")
				wire_voided = crime_entry
		if(wire_voided)
			TEST_ASSERT_EQUAL(wire_voided["valid"], FALSE, "Voided crimes must report valid=false")
		TEST_ASSERT_EQUAL(length(security_record["citations"]), 1, "The citation must be exposed")
		var/list/wire_ticket = security_record["citations"][1]
		TEST_ASSERT_EQUAL(wire_ticket["fine"], 100, "Unpaid citations must expose the remaining fine")
		TEST_ASSERT_EQUAL(wire_ticket["paid"], FALSE, "Unpaid citations must report paid=false")
		TEST_ASSERT(!("medical_notes" in security_record), "Security reads must not carry medical fields")

	// Payment tracking: pay_fine() drains the remaining fine, and paid flips once it hits zero.
	ticket.pay_fine(40)
	controller.action_cooldowns = list()
	result = read_security(controller, REF(security_console))
	security_record = find_record(result, "security_records", "Ada Law")
	if(security_record)
		var/list/wire_ticket = security_record["citations"][1]
		TEST_ASSERT_EQUAL(wire_ticket["fine"], 60, "Partially paid citations must expose the remaining fine")
		TEST_ASSERT_EQUAL(wire_ticket["paid"], FALSE, "Partially paid citations must report paid=false")
	ticket.pay_fine(60)
	controller.action_cooldowns = list()
	result = read_security(controller, REF(security_console))
	security_record = find_record(result, "security_records", "Ada Law")
	if(security_record)
		var/list/wire_ticket = security_record["citations"][1]
		TEST_ASSERT_EQUAL(wire_ticket["fine"], 0, "Fully paid citations must expose a zero remaining fine")
		TEST_ASSERT_EQUAL(wire_ticket["paid"], TRUE, "Fully paid citations must report paid=true")

	// Unknown wanted statuses must not leak onto the wire.
	officer.wanted_status = "Bogus Status"
	controller.action_cooldowns = list()
	result = read_security(controller, REF(security_console))
	security_record = find_record(result, "security_records", "Ada Law")
	if(security_record)
		TEST_ASSERT(!("wanted_status" in security_record), "Unknown wanted statuses must be omitted")
	officer.wanted_status = WANTED_ARREST

	// Medical read: the same manifest, different fields, no security payloads.
	controller.action_cooldowns = list()
	result = read_medical(controller, REF(medical_console))
	TEST_ASSERT(result["ok"], "Medical records must be readable: [result["reason"]]")
	var/list/medical_record = find_record(result, "medical_records", "Bob Builder")
	TEST_ASSERT(!!medical_record, "The volunteer's record must be exposed")
	if(medical_record)
		TEST_ASSERT(!("age" in medical_record), "Null ages must be omitted")
		TEST_ASSERT(!("crimes" in medical_record), "Medical reads must not carry security fields")
		TEST_ASSERT_EQUAL(length(medical_record["medical_notes"]), 1, "The medical note must be exposed")
		var/list/wire_note = medical_record["medical_notes"][1]
		TEST_ASSERT_EQUAL(wire_note["author"], "Doctor", "Note authors must be exposed")
		TEST_ASSERT_EQUAL(wire_note["content"], "Recovered well", "Note content must be exposed")
		TEST_ASSERT(istext(wire_note["time"]), "Note timestamps must be exposed as text")

	// Per-record item caps.
	for(var/extra_index in 1 to 11)
		var/datum/crime/extra = allocate(/datum/crime)
		extra.name = "Theft [extra_index]"
		extra.details = "Details [extra_index]"
		officer.crimes += extra
	controller.action_cooldowns = list()
	result = read_security(controller, REF(security_console))
	var/list/capped = find_record(result, "security_records", "Ada Law")
	if(capped)
		TEST_ASSERT_EQUAL(length(capped["crimes"]), 10, "Crimes must be capped at 10")
		TEST_ASSERT_EQUAL(capped["crimes_truncated"], TRUE, "Capped crime lists must report crimes_truncated")
	for(var/note_index in 1 to 11)
		var/datum/medical_note/extra_note = allocate(/datum/medical_note)
		extra_note.content = "Note [note_index]"
		officer.medical_notes += extra_note
	controller.action_cooldowns = list()
	result = read_medical(controller, REF(medical_console))
	var/list/capped_medical = find_record(result, "medical_records", "Ada Law")
	if(capped_medical)
		TEST_ASSERT_EQUAL(length(capped_medical["medical_notes"]), 10, "Medical notes must be capped at 10")
		TEST_ASSERT_EQUAL(capped_medical["notes_truncated"], TRUE, "Capped note lists must report notes_truncated")

	// The overall record cap bounds the payload like the crew monitor does.
	var/list/fillers = list()
	while(length(GLOB.manifest.general) < 101)
		var/datum/record/crew/filler = allocate(/datum/record/crew)
		filler.name = "Filler [length(fillers)]"
		fillers += filler
	controller.action_cooldowns = list()
	result = read_security(controller, REF(security_console))
	TEST_ASSERT_EQUAL(length(result["security_records"]["records"]), 100, "Record lists must be capped at 100")
	TEST_ASSERT_EQUAL(result["security_records"]["truncated"], TRUE, "Capped record lists must report truncated")
	for(var/datum/record/crew/filler in fillers)
		qdel(filler)

	// Console gates: wrong type, syndicate consoles, and unpowered/broken consoles are refused.
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(read_security(controller, REF(medical_console))["reason"], "not_available", "Medical consoles must not answer security reads")
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(read_medical(controller, REF(security_console))["reason"], "not_available", "Security consoles must not answer medical reads")
	var/obj/machinery/computer/records/security/syndie/syndie_console = allocate(/obj/machinery/computer/records/security/syndie, seen_turf)
	syndie_console.invisibility = 0
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(read_security(controller, REF(syndie_console))["reason"], "not_available", "Syndicate record consoles must never be readable")
	snapshot = controller.build_tick_snapshot()
	var/found_syndie = FALSE
	for(var/list/entity in snapshot["entities"])
		if(entity["ref"] == REF(syndie_console))
			found_syndie = TRUE
			TEST_ASSERT("syndicate" in entity["state"], "Syndicate consoles must carry a syndicate state flag: [entity["state"]]")
	TEST_ASSERT(found_syndie, "Syndicate consoles must appear in the snapshot")
	security_console.machine_stat |= NOPOWER
	security_console.machine_stat |= BROKEN
	snapshot = controller.build_tick_snapshot()
	for(var/list/entity in snapshot["entities"])
		if(entity["ref"] == REF(security_console))
			TEST_ASSERT("no_power" in entity["state"], "Unpowered consoles must carry a no_power state flag: [entity["state"]]")
			TEST_ASSERT("broken" in entity["state"], "Broken consoles must carry a broken state flag: [entity["state"]]")
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(read_security(controller, REF(security_console))["reason"], "not_available", "Unpowered or broken consoles must not be readable")
	security_console.machine_stat &= ~NOPOWER
	security_console.machine_stat &= ~BROKEN

	// Per-console cooldowns: a repeat read is denied, other consoles are unaffected.
	controller.action_cooldowns = list()
	TEST_ASSERT(read_security(controller, REF(security_console))["ok"], "The first read must succeed")
	TEST_ASSERT_EQUAL(read_security(controller, REF(security_console))["reason"], "cooldown", "Repeat reads must respect the console cooldown")
	controller.action_cooldowns = list()
	TEST_ASSERT(read_medical(controller, REF(medical_console))["ok"], "Reads on a different console must not be blocked by another console's cooldown")

	// Stale and malformed refs are rejected.
	controller.action_cooldowns = list()
	var/stale_ref = REF(syndie_console)
	qdel(syndie_console)
	TEST_ASSERT_EQUAL(read_security(controller, stale_ref)["reason"], "invalid_ref", "Refs to deleted consoles must be rejected")
	controller.action_cooldowns = list()
	TEST_ASSERT_EQUAL(read_security(controller, "not-a-ref")["reason"], "invalid_ref", "Malformed refs must be rejected")

	// A dead AI cannot read records.
	var/original_stat = ai.stat
	ai.stat = DEAD
	TEST_ASSERT_EQUAL(controller.handle_agent_read_security_records(list("type" = "read_security_records", "console_ref" = REF(security_console)), 0)["reason"], "dead", "A dead AI's security reads must be rejected")
	TEST_ASSERT_EQUAL(controller.handle_agent_read_medical_records(list("type" = "read_medical_records", "console_ref" = REF(medical_console)), 0)["reason"], "dead", "A dead AI's medical reads must be rejected")
	ai.stat = original_stat

	// ---- Record writes (#188) ---------------------------------------------------------
	// Read rows expose a manifest-scoped record_ref so write actions can target them.
	controller.action_cooldowns = list()
	result = read_security(controller, REF(security_console))
	var/list/ref_row = find_record(result, "security_records", "Ada Law")
	TEST_ASSERT(!!ref_row && istext(ref_row["record_ref"]) && ref_row["record_ref"] == REF(officer), \
		"Security rows must expose a manifest-resolvable record_ref: [ref_row ? ref_row["record_ref"] : null]")

	// Happy path: the wire literal maps onto the canonical game status and lands on the record.
	controller.action_cooldowns = list()
	var/list/wanted_write = do_action(controller, list("type" = "set_wanted_status", "console_ref" = REF(security_console), "record_ref" = REF(officer), "status" = "discharged"))
	TEST_ASSERT(wanted_write["ok"], "A wanted-status write must succeed: [wanted_write["reason"]]")
	TEST_ASSERT_EQUAL(officer.wanted_status, WANTED_DISCHARGED, "The wire enum must map onto the canonical game status string")

	// A repeat of an identical write is a no-op failure that starts no cooldown (#171 trap).
	controller.action_cooldowns = list()
	wanted_write = do_action(controller, list("type" = "set_wanted_status", "console_ref" = REF(security_console), "record_ref" = REF(officer), "status" = "discharged"))
	TEST_ASSERT(!wanted_write["ok"], "Repeating an identical wanted status must be reported as a no-op failure")
	TEST_ASSERT_EQUAL(officer.wanted_status, WANTED_DISCHARGED, "A failed no-op write must not alter the record")
	TEST_ASSERT(!controller.action_on_cooldown("set_wanted_status", REF(security_console)), "No-op writes must not start a cooldown")

	// Arrest without crimes on file is refused game-side, mirroring the console rule.
	var/record_before_arrest = volunteer.wanted_status
	controller.action_cooldowns = list()
	wanted_write = do_action(controller, list("type" = "set_wanted_status", "console_ref" = REF(security_console), "record_ref" = REF(volunteer), "status" = "arrest"))
	TEST_ASSERT(!wanted_write["ok"], "Arrest must be refused for a record with no crimes on file")
	TEST_ASSERT_EQUAL(volunteer.wanted_status, record_before_arrest, "A refused arrest write must not alter the record")

	// Unknown wire enum values never reach the record.
	controller.action_cooldowns = list()
	wanted_write = do_action(controller, list("type" = "set_wanted_status", "console_ref" = REF(security_console), "record_ref" = REF(officer), "status" = "bogus"))
	TEST_ASSERT(!wanted_write["ok"], "Unknown wanted statuses must be refused")

	// Console pairing and gates mirror the reads: only the matching console type works.
	controller.action_cooldowns = list()
	wanted_write = do_action(controller, list("type" = "set_wanted_status", "console_ref" = REF(medical_console), "record_ref" = REF(officer), "status" = "discharged"))
	TEST_ASSERT_EQUAL(wanted_write["reason"], "not_available", "Security writes must be refused on medical consoles")
	controller.action_cooldowns = list()
	var/list/note_probe = do_action(controller, list("type" = "set_security_note", "console_ref" = REF(medical_console), "record_ref" = REF(officer), "note" = "nope"))
	TEST_ASSERT_EQUAL(note_probe["reason"], "not_available", "Security note writes must be refused on medical consoles")

	// record_ref resolves only inside the crew manifest: refs to other datums and malformed refs fail closed.
	controller.action_cooldowns = list()
	wanted_write = do_action(controller, list("type" = "set_wanted_status", "console_ref" = REF(security_console), "record_ref" = REF(camera), "status" = "discharged"))
	TEST_ASSERT_EQUAL(wanted_write["reason"], "invalid_ref", "Record refs must resolve only inside the crew manifest")
	controller.action_cooldowns = list()
	wanted_write = do_action(controller, list("type" = "set_wanted_status", "console_ref" = REF(security_console), "record_ref" = "not-a-ref", "status" = "discharged"))
	TEST_ASSERT_EQUAL(wanted_write["reason"], "invalid_ref", "Malformed record refs must be refused")

	// Security note writes: sanitised replacement, identical repeats are no-ops, empty clears.
	controller.action_cooldowns = list()
	var/list/note_write = do_action(controller, list("type" = "set_security_note", "console_ref" = REF(security_console), "record_ref" = REF(officer), "note" = "<b>Updated</b> note"))
	TEST_ASSERT(note_write["ok"], "A security note write must succeed: [note_write["reason"]]")
	TEST_ASSERT_EQUAL(officer.security_note, "Updated note", "Security notes must be HTML-stripped on write")
	controller.action_cooldowns = list()
	note_write = do_action(controller, list("type" = "set_security_note", "console_ref" = REF(security_console), "record_ref" = REF(officer), "note" = "<b>Updated</b> note"))
	TEST_ASSERT(!note_write["ok"], "Re-setting an identical security note must be reported as a no-op failure")
	controller.action_cooldowns = list()
	note_write = do_action(controller, list("type" = "set_security_note", "console_ref" = REF(security_console), "record_ref" = REF(officer), "note" = ""))
	TEST_ASSERT(note_write["ok"], "An empty security note must clear the record: [note_write["reason"]]")
	TEST_ASSERT_EQUAL(officer.security_note, "", "An empty security note write must clear the stored note")

	// Medical note appends mirror the TGUI trim loop and keep only the three most recent notes.
	controller.action_cooldowns = list()
	var/list/med_note_write = do_action(controller, list("type" = "add_medical_note", "console_ref" = REF(medical_console), "record_ref" = REF(officer), "note" = "Patient stabilized"))
	TEST_ASSERT(med_note_write["ok"], "A medical note write must succeed: [med_note_write["reason"]]")
	TEST_ASSERT(length(officer.medical_notes) <= 3, "Medical notes must be trimmed to the three most recent: [length(officer.medical_notes)]")
	var/datum/medical_note/latest_note = officer.medical_notes[length(officer.medical_notes)]
	// reject_bad_name's default cap_at_start capitalises word starts exactly as it does on the TGUI
	// add_note path (which passes no override either) — parity means the stored text is title-cased.
	TEST_ASSERT_EQUAL(latest_note.content, "Patient Stabilized", "Stored medical notes must match the TGUI sanitisation result, including reject_bad_name's default cap_at_start")

	// Strict rejection parity with the TGUI path: unusable content is refused without a runtime.
	controller.action_cooldowns = list()
	med_note_write = do_action(controller, list("type" = "add_medical_note", "console_ref" = REF(medical_console), "record_ref" = REF(officer), "note" = "..weird"))
	TEST_ASSERT(!med_note_write["ok"], "Strictly-invalid medical note content must be refused")

	// EMP is deliberately neither gated nor tracked (frozen #161 decision): a scrambled console still accepts writes.
	security_console.obj_flags |= EMAGGED
	controller.action_cooldowns = list()
	wanted_write = do_action(controller, list("type" = "set_wanted_status", "console_ref" = REF(security_console), "record_ref" = REF(officer), "status" = "arrest"))
	TEST_ASSERT(wanted_write["ok"], "Writes on an EMP-scrambled console must still succeed (EMP is not tracked): [wanted_write["reason"]]")
	security_console.obj_flags &= ~EMAGGED

	// Incapacitated and keyed-AI refusals mirror the read guards (direct handler calls).
	var/was_incapacitated = ai.incapacitated
	ai.incapacitated = TRUE
	TEST_ASSERT_EQUAL(controller.handle_agent_set_wanted_status(list("type" = "set_wanted_status", "console_ref" = REF(security_console), "record_ref" = REF(officer), "status" = "discharged"), 0)["reason"], "failed", "An incapacitated AI's writes must be refused")
	ai.incapacitated = was_incapacitated
	var/old_key = ai.key
	ai.key = "records-write-probe"
	TEST_ASSERT_EQUAL(controller.handle_agent_add_medical_note(list("type" = "add_medical_note", "console_ref" = REF(medical_console), "record_ref" = REF(volunteer), "note" = "Patient stabilized"), 0)["reason"], "disabled", "A keyed AI's writes must be refused")
	ai.key = old_key

	// Remove the fixture records from the shared manifest so later tests start clean.
	qdel(officer)
	qdel(volunteer)
