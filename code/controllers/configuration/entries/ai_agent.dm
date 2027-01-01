/// Enable the external AI agent integration.
/datum/config_entry/flag/ai_agent_enabled

/// Allow controller-generated speech into agent perception.
/datum/config_entry/flag/ai_agent_hear_controller_speech

/// Send operator personality presets to a compatible agent service.
/datum/config_entry/flag/ai_agent_personality_presets

/// Base URL of the AI agent service.
/datum/config_entry/string/ai_agent_url
	default = "http://tgstation-agent:8000"

/// Name of the environment variable containing the agent bearer token, not the token itself.
/datum/config_entry/string/ai_agent_token_env
	default = "AGENT_TOKEN"
	protection = CONFIG_ENTRY_LOCKED

/// Minimum time after a completed agent tick before sending another, in deciseconds.
/datum/config_entry/number/ai_agent_tick_interval_ds
	default = 10
	min_val = 1

/// Timeout for an agent HTTP request, in seconds. Must exceed the agent's internal
/// generation deadline (11s): a lower value here discards an otherwise-valid response
/// and re-sends the tick's events under a fresh tick_id, duplicating threads (#269).
/datum/config_entry/number/ai_agent_timeout_seconds
	default = 15
	min_val = 1
	integer = FALSE

/// Maximum events in a tick, bounded by protocol v1.
/datum/config_entry/number/ai_agent_max_events
	default = 50
	min_val = 1
	max_val = 50
