/**
 * Shared pre/post write-state detection for record consoles (#188 prerequisite).
 *
 * The #171 trap: a repeated write that leaves the record unchanged must be detectable so callers
 * can treat identical re-submissions as no-ops (skip redundant audit-log noise) and so ambiguous
 * retries of non-idempotent writes can verify whether their first attempt actually landed.
 * Snapshots are plain data only, so they survive notes being deleted between capture and compare.
 * Kept in ai_agent scope per the tgstation-side scoping rule; attached to /datum/record/crew here.
 */

/// Capture the fields a record write can mutate as comparable plain data: wanted status, security
/// note, and medical notes rendered as "author @ time: content" strings (notes are datums that may
/// be deleted before comparison; strings keep snapshots valid).
/datum/record/crew/proc/write_state_snapshot()
	var/list/note_strings = list()
	for(var/n in medical_notes)
		var/datum/medical_note/note = n
		note_strings += "[note.author] @ [note.time]: [note.content]"
	return list(
		"wanted_status" = wanted_status,
		"security_note" = security_note,
		"notes" = note_strings,
	)

/**
 * TRUE only when this record's current writable state is identical to `snapshot`.
 * Any non-list, missing-key or malformed input yields FALSE ("state changed"), so a broken guard
 * can never mask a real write. compare_list() handles the notes list shape mismatch fail-closed.
 */
/datum/record/crew/proc/write_state_matches(list/snapshot)
	if(!islist(snapshot))
		return FALSE
	var/list/current = write_state_snapshot()
	for(var/key in current)
		if(!(key in snapshot))
			return FALSE
	if(current["wanted_status"] != snapshot["wanted_status"])
		return FALSE
	if(current["security_note"] != snapshot["security_note"])
		return FALSE
	return compare_list(current["notes"], snapshot["notes"])
