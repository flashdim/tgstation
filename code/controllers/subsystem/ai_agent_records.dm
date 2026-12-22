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
		record["wanted_status"] = LOWWER_TEXT(target.wanted_status)
	var/list/crimes = serialize_agent_crimes(ai, target)
	record["crimes"] = crimes["items"]
	record["crimes_truncated"] = crimes["truncated"]
	var/list/citations = serialize_agent_citations(ai, target)
	record["citations"] = citations["items"]
	record["citations_truncated"] = citations["truncated"]
	return record

/datum/controller/subsystem/ai_agent/proc/serialize_agent_medical_record(mob/living/silicon/ai/agent_controlled/ai, datum/record/crew/target)
	var/list/record = list("name" = agent_record_field(ai, target.name) || "Unknown")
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

#undef AI_AGENT_MAX_RECORDS
#undef AI_AGENT_MAX_RECORD_ITEMS
#undef AI_AGENT_RECORD_TEXT_LIMIT
