#define HOLOPAD_MAX_DIAL_TIME 200

// Connected holocalls with no relayed speech for this long (decs) auto-close in Check() instead of
// hanging open forever. Bumped by any speech relayed through either pad or by the AI's
// speak_via_holopad handler (#76 follow-up).
#define HOLOPAD_CALL_IDLE_TIMEOUT 1200

#define HOLORECORD_DELAY "delay"
#define HOLORECORD_SAY "say"
#define HOLORECORD_SOUND "sound"
#define HOLORECORD_LANGUAGE "lang"
#define HOLORECORD_PRESET "preset"
#define HOLORECORD_RENAME "rename"

#define HOLORECORD_MAX_LENGTH 200
