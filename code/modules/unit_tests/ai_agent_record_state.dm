// No-op detection for record writes (#188 prerequisite): snapshot/matches semantics on crew
// records, including the fail-closed behaviour expected from malformed or partial snapshots.
// Pure datum-level checks; no console or tick plumbing involved.

/datum/unit_test/ai_agent_record_state/Run()
	var/datum/record/crew/fixture = allocate(/datum/record/crew)

	// Baseline: a fresh record matches its own snapshot, and re-snapshotting an untouched record is stable.
	var/list/baseline = fixture.write_state_snapshot()
	TEST_ASSERT(fixture.write_state_matches(baseline), "A fresh record's state must match its own snapshot")
	TEST_ASSERT(fixture.write_state_matches(fixture.write_state_snapshot()), "Re-snapshotting an untouched record must keep matching the baseline")

	// No-op writes (#171): re-assigning identical values keeps the state matching.
	fixture.wanted_status = WANTED_NONE
	TEST_ASSERT(fixture.write_state_matches(baseline), "Re-setting wanted status to its current value must count as unchanged")
	fixture.security_note = baseline["security_note"]
	TEST_ASSERT(fixture.write_state_matches(baseline), "Re-setting the security note to its current value must count as unchanged")

	// A real security-note change is detected, and reverting restores the match.
	fixture.security_note = "agent test note"
	TEST_ASSERT(!fixture.write_state_matches(baseline), "A changed security note must not report unchanged state")
	fixture.security_note = baseline["security_note"]
	TEST_ASSERT(fixture.write_state_matches(baseline), "Reverting the security note must restore the unchanged match")

	// A real wanted-status change is detected, and reverting restores the match.
	var/saved_wanted = fixture.wanted_status
	fixture.wanted_status = "__unit_test_changed__"
	TEST_ASSERT(!fixture.write_state_matches(baseline), "A changed wanted status must not report unchanged state")
	fixture.wanted_status = saved_wanted
	TEST_ASSERT(fixture.write_state_matches(baseline), "Reverting the wanted status must restore the unchanged match")

	// Medical notes: appending is a change; removing the same note again restores the baseline.
	var/datum/medical_note/note = new("Unit Test Author", "test note contents")
	fixture.medical_notes += note
	TEST_ASSERT(!fixture.write_state_matches(baseline), "An added medical note must not report unchanged state")
	TEST_ASSERT(fixture.write_state_matches(fixture.write_state_snapshot()), "A record with a new note must match its own fresh snapshot")
	fixture.medical_notes -= note
	qdel(note)
	TEST_ASSERT(fixture.write_state_matches(baseline), "Removing the added medical note must restore the unchanged match")

	// Malformed or partial snapshots fail closed ("state changed"), never masking a real write.
	TEST_ASSERT(!fixture.write_state_matches(null), "A non-list snapshot must not report unchanged state")
	var/list/empty = list()
	TEST_ASSERT(!fixture.write_state_matches(empty), "An empty snapshot must not report unchanged state")
	var/list/partial = list("wanted_status" = baseline["wanted_status"], "notes" = baseline["notes"])
	TEST_ASSERT(!fixture.write_state_matches(partial), "A snapshot missing a tracked field must not report unchanged state")
	var/list/bad_notes = list("wanted_status" = baseline["wanted_status"], "security_note" = baseline["security_note"], "notes" = "not-a-list")
	TEST_ASSERT(!fixture.write_state_matches(bad_notes), "A non-list notes field in the snapshot must not report unchanged state")

	// Remove the fixture record from the shared manifest so later tests start clean.
	qdel(fixture)
