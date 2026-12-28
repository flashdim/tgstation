// Wire-vocabulary parity for say_radio (#252): the tick payload must offer the model exactly
// the channel names TG's acceptance check accepts. Under-inclusion is the dangerous direction —
// a name missing from the vocabulary makes the agent suppress a channel TG would have accepted.
// Over-bound sets are omitted whole (fail-open), never truncated: truncation would mis-suppress,
// and an over-bound list would 422 the entire tick on the agent side.

/datum/unit_test/ai_agent_radio_channels

/datum/unit_test/ai_agent_radio_channels/Run()
	allocate(/datum/ai_agent_test_config_guard)
	var/mob/living/silicon/ai/agent_controlled/ai = allocate(
		/mob/living/silicon/ai/agent_controlled, run_loc_floor_bottom_left, null,
		/datum/ai_laws/default/asimov)
	var/datum/controller/subsystem/ai_agent/test_reset/test_tick/controller = allocate(
		/datum/controller/subsystem/ai_agent/test_reset/test_tick)
	controller.agent_ai = ai
	controller.reset_complete = TRUE
	controller.round_id = "radio-vocabulary-round"

	var/list/channels = controller.serialize_radio_channels(ai)
	TEST_ASSERT(islist(channels), "A usable AI radio must report the accepted channel vocabulary")
	TEST_ASSERT(channels.Find(RADIO_CHANNEL_COMMON), "Common must be offered while the radio sits on the common frequency")
	TEST_ASSERT(!channels.Find("Syndicate"), "Channels outside the headset must not be offered")

	var/obj/item/radio/headset/silicon/ai/ai_radio = ai.radio
	// Allocation may leave the key-derived channel list uninitialized; the fixtures below need it indexable.
	if(!islist(ai_radio.channels))
		ai_radio.channels = list()
	// The handler rejects falsy entries, so the vocabulary must omit them too.
	ai_radio.channels[RADIO_CHANNEL_SECURITY] = 0
	var/list/with_falsy = controller.serialize_radio_channels(ai)
	TEST_ASSERT(islist(with_falsy), "A still-usable radio must keep reporting its vocabulary")
	TEST_ASSERT(!with_falsy.Find(RADIO_CHANNEL_SECURITY), "Disabled radio channels must be omitted from the vocabulary")
	ai_radio.channels -= RADIO_CHANNEL_SECURITY

	// Over-bound sets are omitted, never truncated. The bounds mirror ai_agent.dm's
	// AI_AGENT_MAX_RADIO_CHANNELS / _LENGTH, which that file undefs per its convention.
	for(var/bulk in 1 to 32)
		ai_radio.channels["Bulk-[bulk]"] = 1
	TEST_ASSERT(isnull(controller.serialize_radio_channels(ai)), "An over-bound vocabulary must be omitted rather than truncated")
	for(var/bulk in 1 to 32)
		ai_radio.channels -= "Bulk-[bulk]"

	var/long_name = ""
	while(length(long_name) <= 64)
		long_name += "x"
	ai_radio.channels[long_name] = 1
	TEST_ASSERT(isnull(controller.serialize_radio_channels(ai)), "An over-long channel name must omit the whole vocabulary")
	ai_radio.channels -= long_name

	// An unusable radio reports nothing; those ticks fail dispatch with a v1 reason anyway.
	ai.radio_enabled = FALSE
	TEST_ASSERT(isnull(controller.serialize_radio_channels(ai)), "A disabled radio must not report a vocabulary")
	ai.radio_enabled = TRUE

	// Wire parity: the field rides the tick payload as a plain JSON string array.
	var/list/payload = list(
		"laws" = list(), "status" = list(), "camera" = list(),
		"snapshot" = list("entities" = list(), "truncated" = FALSE),
		"radio_channels" = list(RADIO_CHANNEL_COMMON, RADIO_CHANNEL_SECURITY)
	)
	var/json = controller.encode_tick_payload(payload)
	var/list/decoded = json_decode(json)
	var/list/vocabulary = islist(decoded) ? decoded["radio_channels"] : null
	TEST_ASSERT(islist(vocabulary), "The encoded tick must carry the channel vocabulary at the top level")
	TEST_ASSERT(length(vocabulary) == 2 && vocabulary[1] == RADIO_CHANNEL_COMMON && vocabulary[2] == RADIO_CHANNEL_SECURITY,
		"The vocabulary must encode as a JSON string array in payload order")
