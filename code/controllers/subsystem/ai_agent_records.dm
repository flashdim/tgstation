/// Maximum number of crew records a single records read exposes.
#define AI_AGENT_MAX_RECORDS 100

/// Maximum number of crimes/citations/medical notes exposed per record.
#define AI_AGENT_MAX_RECORD_ITEMS 10

/// Maximum length (Unicode code points) for a sanitised record text field.
#define AI_AGENT_RECORD_TEXT_LIMIT 500

/// Shared resolver for records-console reads. The AI is always authenticated as silicon
/// in-game, so the remaining gates are console type/visibility/reach and power/broken
/// state — all revalidated here.
/// Syndicate record consoles are traitor devices; the agent never uses them.
/datum/controller/subsystem/ai_agent/proc/resolve_agent_records_console(console_ref, records_type)
	var/list/resolution = resolve_action_target(console_ref, /obj/machinery/computer/records)
	if(!resolution["target"])
		return resolution
	var/obj/machinery/computer/records/console = resolution["target"]
	if(!istype(console, records_type) || is_agent_syndicate_records_console(console) || \
		(console.machine_stat & (NOPOWER | BROKEN)))
		return list("reason" = "not_available")
	return list("target" = console)

/// Syndicate record consoles are identified by type alone; they carry no syndicate var.
/// The jailbroken laptop descends from security/laptop rather than security/syndie,
/// so every syndicate subtype is checked explicitly.
/datum/controller/subsystem/ai_agent/proc/is_agent_syndicate_records_console(obj/machinery/computer/records/console)
	return istype(console, /obj/machinery/computer/records/security/syndie) || \
		istype(console, /obj/machinery/computer/records/security/laptop/syndie) || \
		istype(console, /obj/machinery/computer/records/medical/syndie)

/// State flags for the records-console snapshot entity. The console type doubles as the
/// discriminator the agent needs (the Entity schema has no dedicated field for it).
/// EMP-scramble state is deliberately not reported: security consoles scramble record
/// fields in place (emp_act) without leaving any persistent marker, and tracking it
/// would require editing shared console code — see the follow-up issue.
/datum/controller/subsystem/ai_agent/proc/records_console_snapshot_state(obj/machinery/computer/records/console)
	var/list/state = list(istype(console, /obj/machinery/computer/records/security) ? "security" : "medical")
	if(console.machine_stat & NOPOWER)
		state += "no_power"
	if(console.machine_stat & BROKEN)
		state += "broken"
	if(is_agent_syndicate_records_console(console))
		state += "syndicate"
	return state

/// Optional sanitised record text field: null when absent or empty so the payload
/// stays small and the agent schema's nullable fields stay null.
/datum/controller/subsystem/ai_agent/proc/agent_record_field(mob/living/silicon/ai/agent_controlled/ai, value)
	if(!istext(value))
		return null
	var/field = trim(ai.sanitize_agent_text(value, AI_AGENT_RECORD_TEXT_LIMIT))
	return length(field) ? field : null

/datum/controller/subsystem/ai_agent/proc/add_agent_record_field(list/record, key, mob/living/silicon/ai/agent_controlled/ai, value)
	var/field = agent_record_field(ai, value)
	if(!isnull(field))
		record[key] = field

/// Crime and note authors are usually stored as text, but consoles may store a mob
/// reference; report the mob's real name so the wire field stays a plain string.
/datum/controller/subsystem/ai_agent/proc/agent_record_author(value)
	if(ismob(value))
		var/mob/mob_author = value
		return QDELETED(mob_author) ? null : mob_author.real_name
	return value

/datum/controller/subsystem/ai_agent/proc/serialize_agent_crimes(mob/living/silicon/ai/agent_controlled/ai, datum/record/crew/target)
	var/list/crimes = list()
	for(var/datum/crime/crime_entry in target.crimes)
		if(length(crimes) >= AI_AGENT_MAX_RECORD_ITEMS)
			return list("items" = crimes, "truncated" = TRUE)
		crimes += list(list(
			// Required wire fields fall back to the datum defaults.
			"name" = agent_record_field(ai, crime_entry.name) || "Crime",
			"details" = agent_record_field(ai, crime_entry.details) || "No details provided.",
			"author" = agent_record_field(ai, agent_record_author(crime_entry.author)) || "Anonymous",
			"time" = agent_record_field(ai, crime_entry.time) || "--:--:--",
			"valid" = crime_entry.valid ? TRUE : FALSE,
		))
	return list("items" = crimes, "truncated" = FALSE)

/datum/controller/subsystem/ai_agent/proc/serialize_agent_citations(mob/living/silicon/ai/agent_controlled/ai, datum/record/crew/target)
	var/list/citations = list()
	for(var/datum/crime/citation/citation_entry in target.citations)
		if(length(citations) >= AI_AGENT_MAX_RECORD_ITEMS)
			return list("items" = citations, "truncated" = TRUE)
		// pay_fine() drains `fine` as payments arrive, so it is the remaining balance.
		// A non-positive balance means the citation is fully settled; the wire contract
		// reports that as a boolean next to the remaining amount.
		var/remaining = isnum(citation_entry.fine) ? max(0, round(citation_entry.fine)) : 0
		citations += list(list(
			"name" = agent_record_field(ai, citation_entry.name) || "Citation",
			"details" = agent_record_field(ai, citation_entry.details) || "No details provided.",
			"author" = agent_record_field(ai, agent_record_author(citation_entry.author)) || "Anonymous",
			"time" = agent_record_field(ai, citation_entry.time) || "--:--:--",
			"valid" = citation_entry.valid ? TRUE : FALSE,
			"fine" = remaining,
			"paid" = remaining <= 0 ? TRUE : FALSE,
		))
	return list("items" = citations, "truncated" = FALSE)

/datum/controller/subsystem/ai_agent/proc/serialize_agent_medical_notes(mob/living/silicon/ai/agent_controlled/ai, datum/record/crew/target)
	var/list/notes = list()
	for(var/datum/medical_note/note in target.medical_notes)
		if(length(notes) >= AI_AGENT_MAX_RECORD_ITEMS)
			return list("items" = notes, "truncated" = TRUE)
		notes += list(list(
			"author" = agent_record_field(ai, agent_record_author(note.author)) || "Anonymous",
			"content" = agent_record_field(ai, note.content) || "No details provided.",
			"time" = agent_record_field(ai, note.time) || "--:--:--",
		))
	return list("items" = notes, "truncated" = FALSE)

/datum/controller/subsystem/ai_agent/proc/serialize_agent_security_record(mob/living/silicon/ai/agent_controlled/ai, datum/record/crew/target)
	var/list/record = list("name" = agent_record_field(ai, target.name) || "Unknown")
	// Stable game-side ref for write targeting (#188): the same datum-REF pattern TGUI exposes
	// as crew_ref and resolves on writes via locate() into GLOB.manifest.general.
	record["record_ref"] = REF(target)
	if(isnum(target.age))
		record["age"] = round(target.age)
	add_agent_record_field(record, "gender", ai, target.gender)
	add_agent_record_field(record, "species", ai, target.species)
	add_agent_record_field(record, "rank", ai, target.rank)
	add_agent_record_field(record, "trim", ai, target.trim)
	add_agent_record_field(record, "blood_type", ai, target.blood_type)
	add_agent_record_field(record, "dna_string", ai, target.dna_string)
	add_agent_record_field(record, "fingerprint", ai, target.fingerprint)
	add_agent_record_field(record, "voice", ai, target.voice)
	add_agent_record_field(record, "security_note", ai, target.security_note)
	// character_appearance is deliberately omitted: it is a mutable_appearance image
	// datum with no text representation, and the wire field is optional.
	// Wanted statuses are fixed game strings ("Arrest", "Incarcerated", ...); lowercasing
	// them yields exactly the wire literals. EMP scrambling can only pick from the same
	// list, so the mapping stays valid either way.
	if(istext(target.wanted_status) && (target.wanted_status in WANTED_STATUSES()))
		record["wanted_status"] = LOWER_TEXT(target.wanted_status)
	var/list/crimes = serialize_agent_crimes(ai, target)
	record["crimes"] = crimes["items"]
	record["crimes_truncated"] = crimes["truncated"]
	var/list/citations = serialize_agent_citations(ai, target)
	record["citations"] = citations["items"]
	record["citations_truncated"] = citations["truncated"]
	return record

/datum/controller/subsystem/ai_agent/proc/serialize_agent_medical_record(mob/living/silicon/ai/agent_controlled/ai, datum/record/crew/target)
	var/list/record = list("name" = agent_record_field(ai, target.name) || "Unknown")
	// Stable game-side ref for write targeting (#188): the same datum-REF pattern TGUI exposes
	// as crew_ref and resolves on writes via locate() into GLOB.manifest.general.
	record["record_ref"] = REF(target)
	if(isnum(target.age))
		record["age"] = round(target.age)
	add_agent_record_field(record, "gender", ai, target.gender)
	add_agent_record_field(record, "species", ai, target.species)
	add_agent_record_field(record, "rank", ai, target.rank)
	add_agent_record_field(record, "trim", ai, target.trim)
	add_agent_record_field(record, "blood_type", ai, target.blood_type)
	add_agent_record_field(record, "dna_string", ai, target.dna_string)
	add_agent_record_field(record, "fingerprint", ai, target.fingerprint)
	add_agent_record_field(record, "voice", ai, target.voice)
	add_agent_record_field(record, "physical_status", ai, target.physical_status)
	add_agent_record_field(record, "mental_status", ai, target.mental_status)
	add_agent_record_field(record, "cause_of_death", ai, target.cause_of_death)
	add_agent_record_field(record, "major_disabilities", ai, target.major_disabilities)
	add_agent_record_field(record, "major_disabilities_desc", ai, target.major_disabilities_desc)
	add_agent_record_field(record, "minor_disabilities", ai, target.minor_disabilities)
	add_agent_record_field(record, "minor_disabilities_desc", ai, target.minor_disabilities_desc)
	add_agent_record_field(record, "quirk_notes", ai, target.quirk_notes)
	var/list/notes = serialize_agent_medical_notes(ai, target)
	record["medical_notes"] = notes["items"]
	record["notes_truncated"] = notes["truncated"]
	return record

/// Every crew record's security data, bounded like the crew monitor: at most
/// AI_AGENT_MAX_RECORDS rows, with crimes/citations capped per record.
/datum/controller/subsystem/ai_agent/proc/get_agent_security_records(mob/living/silicon/ai/agent_controlled/ai)
	var/list/records = list()
	var/truncated = FALSE
	for(var/datum/record/crew/target in GLOB.manifest.general)
		if(length(records) >= AI_AGENT_MAX_RECORDS)
			truncated = TRUE
			break
		records += list(serialize_agent_security_record(ai, target))
	return list("truncated" = truncated, "records" = records)

/// Every crew record's medical data, with the same bounding as the security read.
/datum/controller/subsystem/ai_agent/proc/get_agent_medical_records(mob/living/silicon/ai/agent_controlled/ai)
	var/list/records = list()
	var/truncated = FALSE
	for(var/datum/record/crew/target in GLOB.manifest.general)
		if(length(records) >= AI_AGENT_MAX_RECORDS)
			truncated = TRUE
			break
		records += list(serialize_agent_medical_record(ai, target))
	return list("truncated" = truncated, "records" = records)

/// Read-only action: expose the crew manifest's security records. The payload is
/// sanitised per field and bounded overall; nothing on the game side is modified.
/datum/controller/subsystem/ai_agent/proc/handle_agent_read_security_records(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	if(QDELETED(ai) || ai.stat == DEAD)
		return agent_action_result("read_security_records", action_index, FALSE, "dead")
	if(!ai.is_agent_controlled || ai.client || ai.key)
		return agent_action_result("read_security_records", action_index, FALSE, "disabled")
	if(ai.incapacitated || ai.control_disabled)
		return agent_action_result("read_security_records", action_index, FALSE, "failed")
	var/list/resolution = resolve_agent_records_console(action["console_ref"], /obj/machinery/computer/records/security)
	if(!resolution["target"])
		return agent_action_result("read_security_records", action_index, FALSE, resolution["reason"])
	var/list/result = agent_action_result("read_security_records", action_index, TRUE)
	result["security_records"] = get_agent_security_records(ai)
	return result

/// Read-only action: expose the crew manifest's medical records. Same bounding and
/// sanitisation as the security read; nothing on the game side is modified.
/datum/controller/subsystem/ai_agent/proc/handle_agent_read_medical_records(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	if(QDELETED(ai) || ai.stat == DEAD)
		return agent_action_result("read_medical_records", action_index, FALSE, "dead")
	if(!ai.is_agent_controlled || ai.client || ai.key)
		return agent_action_result("read_medical_records", action_index, FALSE, "disabled")
	if(ai.incapacitated || ai.control_disabled)
		return agent_action_result("read_medical_records", action_index, FALSE, "failed")
	var/list/resolution = resolve_agent_records_console(action["console_ref"], /obj/machinery/computer/records/medical)
	if(!resolution["target"])
		return agent_action_result("read_medical_records", action_index, FALSE, resolution["reason"])
	var/list/result = agent_action_result("read_medical_records", action_index, TRUE)
	result["medical_records"] = get_agent_medical_records(ai)
	return result

/// Shared pre-check for record writes: the AI gates mirror the read handlers exactly, console gating goes through resolve_agent_records_console(), and record_ref resolves only inside GLOB.manifest.general — the same locate-into-manifest pattern TGUI uses for crew_ref. A REF() string is globally locatable, so scoping resolution to the manifest keeps a stray or hostile ref from ever reaching another datum.
/// Returns an agent_action_result failure, or list("console" = ..., "record" = ...).
/// Handlers audit via ai.investigate_log (an /atom/proc the subsystem itself cannot call),
/// making the acting AI mob the log source — stronger attribution than the console src
/// TGUI writes use; see code/modules/admin/admin_investigate.dm.
/datum/controller/subsystem/ai_agent/proc/resolve_agent_record_write(mob/living/silicon/ai/agent_controlled/ai, list/action, action_index, action_type, records_type)
	if(QDELETED(ai) || ai.stat == DEAD)
		return agent_action_result(action_type, action_index, FALSE, "dead")
	if(!ai.is_agent_controlled || ai.client || ai.key)
		return agent_action_result(action_type, action_index, FALSE, "disabled")
	if(ai.incapacitated || ai.control_disabled)
		return agent_action_result(action_type, action_index, FALSE, "failed")
	var/list/resolution = resolve_agent_records_console(action["console_ref"], records_type)
	if(!resolution["target"])
		return agent_action_result(action_type, action_index, FALSE, resolution["reason"])
	var/datum/record/crew/target = locate(action["record_ref"]) in GLOB.manifest.general
	if(!istype(target))
		return agent_action_result(action_type, action_index, FALSE, "invalid_ref")
	return list("console" = resolution["target"], "record" = target)

/// Writer label for audit logs and note authors: real_name when set, falling back to the mob's display name (test/ freshly spawned AIs may not have one).
/datum/controller/subsystem/ai_agent/proc/agent_record_write_author(mob/living/silicon/ai/agent_controlled/ai)
	var/author = ai.real_name
	return length(author) ? author : ai.name

/// Write action: set a crew member's wanted status through a visible security records console.
/// The wire enum is WANTED_STATUSES() lowercased by the read serializer, so mapping back with
/// LOWER_TEXT() (the macro — CI's grep check bans the raw proc form) keeps both sides honest.
/// Arrest requires at least one crime on file, mirroring the TGUI set_wanted path exactly, and
/// identical writes are no-ops via the shared write-state helpers from #191 (#171 trap: a repeated
/// unchanged write reports failed and starts no cooldown).
/datum/controller/subsystem/ai_agent/proc/handle_agent_set_wanted_status(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	var/list/precheck = resolve_agent_record_write(ai, action, action_index, "set_wanted_status", /obj/machinery/computer/records/security)
	if(isnull(precheck["record"]))
		return precheck
	var/datum/record/crew/target = precheck["record"]
	var/new_status = null
	for(var/status in WANTED_STATUSES())
		if(LOWER_TEXT(status) == action["status"])
			new_status = status
			break
	if(!new_status || (new_status == WANTED_ARREST && !length(target.crimes)))
		return agent_action_result("set_wanted_status", action_index, FALSE, "failed")
	var/old_status = target.wanted_status
	var/list/before = target.write_state_snapshot()
	target.wanted_status = new_status
	if(target.write_state_matches(before))
		return agent_action_result("set_wanted_status", action_index, FALSE, "failed")
	update_matching_security_huds(target.name)
	ai.investigate_log("[target.name] had its wanted status set from [old_status] to [new_status].", INVESTIGATE_RECORDS)
	return agent_action_result("set_wanted_status", action_index, TRUE)

/// Write action: replace a crew member's security note through a visible security records console.
/// Sanitisation mirrors the read serializer (HTML/control characters stripped, trimmed to AI_AGENT_RECORD_TEXT_LIMIT); an empty or unusable note clears the existing note per the frozen contract. Identical writes are no-ops (#171 trap).
/datum/controller/subsystem/ai_agent/proc/handle_agent_set_security_note(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	var/list/precheck = resolve_agent_record_write(ai, action, action_index, "set_security_note", /obj/machinery/computer/records/security)
	if(isnull(precheck["record"]))
		return precheck
	var/datum/record/crew/target = precheck["record"]
	var/note = trim(istext(action["note"]) ? ai.sanitize_agent_text(action["note"], AI_AGENT_RECORD_TEXT_LIMIT) : "")
	var/old_note = target.security_note
	var/list/before = target.write_state_snapshot()
	target.security_note = note
	if(target.write_state_matches(before))
		return agent_action_result("set_security_note", action_index, FALSE, "failed")
	ai.investigate_log("has changed the security note of record: \"[target.name]\" from \"[old_note]\" to \"[note]\".", INVESTIGATE_RECORDS)
	return agent_action_result("set_security_note", action_index, TRUE)

/// Write action: append a medical note through a visible medical records console. Sanitisation mirrors the TGUI add_note path exactly (reject_bad_name strict with allow_numbers), except for the stricter 500-code-point wire cap, and each record keeps only its three most recent notes. Agent-path writes are investigate_log'ed with AI attribution — closing the gap where medical writes were logged nowhere (#161); the shared TGUI path stays untouched per the ai_agent-only scoping rule.
/datum/controller/subsystem/ai_agent/proc/handle_agent_add_medical_note(list/action, action_index)
	var/mob/living/silicon/ai/agent_controlled/ai = agent_ai
	var/list/precheck = resolve_agent_record_write(ai, action, action_index, "add_medical_note", /obj/machinery/computer/records/medical)
	if(isnull(precheck["record"]))
		return precheck
	var/datum/record/crew/target = precheck["record"]
	var/content = reject_bad_name(action["note"], allow_numbers = TRUE, max_length = AI_AGENT_RECORD_TEXT_LIMIT, strict = TRUE, cap_after_symbols = FALSE)
	if(!content)
		return agent_action_result("add_medical_note", action_index, FALSE, "failed")
	var/list/before = target.write_state_snapshot()
	while(length(target.medical_notes) > 2)
		target.medical_notes.Cut(1, 2)
	var/datum/medical_note/appended = new(agent_record_write_author(ai), content, round_timestamp())
	target.medical_notes += appended
	if(target.write_state_matches(before))
		return agent_action_result("add_medical_note", action_index, FALSE, "failed")
	ai.investigate_log("has appended the medical note on record: \"[target.name]\": \"[content]\".", INVESTIGATE_RECORDS)
	return agent_action_result("add_medical_note", action_index, TRUE)

#undef AI_AGENT_MAX_RECORDS
#undef AI_AGENT_MAX_RECORD_ITEMS
#undef AI_AGENT_RECORD_TEXT_LIMIT
