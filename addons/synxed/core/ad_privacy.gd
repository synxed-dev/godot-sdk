## What an ad ask carries about the device: its user agent, its language, and the privacy signals
## the game gave with Synxed.set_privacy(). Godot has no consent storage the add-on can read on every
## platform, and the add-on never reads an advertising ID itself, so the privacy signals are only ever
## the game's own. They are held in memory for the ad ask alone: never logged, saved or put in an event.
extends RefCounted

const KINDS := ["idfa", "gaid"]
const MAX_USER_AGENT := 512
const MAX_LANGUAGE := 35
const MAX_CONSENT := 4096
const MAX_GPP_SID := 100
const MAX_US_PRIVACY := 4
const MAX_AD_ID := 64


## The signals the game gave, kept to what the radio takes: each value of its own type and length,
## anything else left out. null clears them. Nothing usable denies the ID like no signal: limit_ad_tracking true.
## With `gdpr_by_country` (the radio says GDPR applies in the player's country, or can't tell the country), GDPR applies
## whatever the signals say of it. Signals cleaned already may be cleaned again: at the ask, with the radio's latest word.
static func clean(signals: Variant, gdpr_by_country := false) -> Variant:
	if typeof(signals) != TYPE_DICTIONARY:
		return null
	var out := {}
	var g: Variant = signals.get("gdpr_applies")
	if typeof(g) == TYPE_BOOL:
		out.gdpr_applies = 1 if g else 0
	elif (typeof(g) == TYPE_INT or typeof(g) == TYPE_FLOAT) and (g == 0 or g == 1):
		out.gdpr_applies = int(g)
	_text(out, signals, "tc_string", MAX_CONSENT)
	_text(out, signals, "gpp_string", MAX_CONSENT)
	_text(out, signals, "us_privacy", MAX_US_PRIVACY)
	# Consent tools keep the section IDs joined by underscores ("2_6"); the ask takes commas.
	var sid := _string(signals, "gpp_sid").replace("_", ",")
	if sid.length() <= MAX_GPP_SID and RegEx.create_from_string("^[0-9]{1,3}(,[0-9]{1,3})*\\z").search(sid) != null:
		out.gpp_sid = sid
	var lat: Variant = signals.get("limit_ad_tracking")
	if typeof(lat) == TYPE_BOOL:
		out.limit_ad_tracking = lat
	# An advertising ID goes only as the game gave it, and never when the game says tracking is limited.
	if not bool(out.get("limit_ad_tracking", false)):
		_text(out, signals, "ad_id", MAX_AD_ID)
		var kind: Variant = signals.get("ad_id_kind")
		if out.has("ad_id") and typeof(kind) == TYPE_STRING and KINDS.has(kind):
			out.ad_id_kind = kind
	# Nor when the consent values themselves deny it, those left out above included; the rest of the signals still go.
	if id_denied(out, gdpr_by_country) or _us_opts_out(signals):
		out.erase("ad_id")
		out.erase("ad_id_kind")
	# Whenever no ID goes, for any reason, the ask says tracking is limited; when the game's ID goes,
	# false (the add-on reads no value of the device's).
	out.limit_ad_tracking = not out.has("ad_id")
	return out


## What an ask made with no signals from the game carries: no signal denies the ID, so it says
## tracking is limited.
static func none() -> Dictionary:
	return {"limit_ad_tracking": true}


## The consent values deny passing an ad ID: GDPR applies, or isn't said, and the TC string doesn't consent to Purposes 1,
## 3 and 4; or a US value opts out. So no signal at all denies it. The country's verdict only ever tightens.
static func id_denied(signals: Dictionary, gdpr_by_country := false) -> bool:
	var said_not := not gdpr_by_country and signals.has("gdpr_applies") and int(signals.get("gdpr_applies", 1)) == 0
	if not said_not and not personalised_ads_consented(String(signals.get("tc_string", ""))):
		return true
	return _us_opts_out(signals)


## The US privacy string opts out of sale, or isn't one; or the GPP section IDs, with or without their string, name a US
## section (any from 6 up: the IAB adds states) or can't be read, or a GPP string has none. What a GPP section says isn't
## read, so the ID is held back rather than guessed. The server's rule, line by line.
static func _us_opts_out(signals: Dictionary) -> bool:
	var us := _string(signals, "us_privacy").strip_edges()
	if not us.is_empty() and (us.length() != 4 or us[0] != "1" or not us[2] in ["N", "n", "-"]):
		return true
	var sid := _string(signals, "gpp_sid")
	if sid.strip_edges().is_empty() and _string(signals, "gpp_string").strip_edges().is_empty():
		return false
	return RegEx.create_from_string("^0{0,2}[1-5]([,_]0{0,2}[1-5])*\\z").search(sid) == null


## A value that isn't a string can't be read, so it isn't none.
static func _string(signals: Dictionary, name: String) -> String:
	var v: Variant = signals.get(name)
	return v if typeof(v) == TYPE_STRING else "" if v == null else "?"


## Whether a TCF v2 string's core segment gives consent for Purposes 1 (store and access information on a device),
## 3 (a personalised ads profile) and 4 (personalised ads), in PurposesConsent, the 24-bit field from bit 152. False
## when the string can't be read.
static func personalised_ads_consented(tc: String) -> bool:
	var core := tc.get_slice(".", 0)
	if core.is_empty() or core.length() % 4 == 1:
		return false
	for i in core.length():
		var c := core.unicode_at(i)
		var ok := (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 45 or c == 95
		if not ok:
			return false
	var b64 := core.replace("-", "+").replace("_", "/")
	while b64.length() % 4 != 0:
		b64 += "="
	var raw := Marshalls.base64_to_raw(b64)
	# Bit 152 is byte 19's most significant bit; only in version 2's layout (the first 6 bits) do the purposes' consents
	# begin there, so any other version reads as no consent.
	if raw.size() < 20 or (raw[0] >> 2) != 2:
		return false
	return (raw[19] & 0xB0) == 0xB0


static func _text(out: Dictionary, signals: Dictionary, name: String, most: int) -> void:
	var v: Variant = signals.get(name)
	if typeof(v) != TYPE_STRING or v.is_empty() or v.length() > most:
		return
	for i in v.length():
		var c: int = v.unicode_at(i)
		if c < 32 or c >= 127:
			return
	out[name] = v


## SynxedRadio-Godot/<version> (<OS name>).
static func user_agent(version: String, os_name: String) -> String:
	var os := ""
	for i in os_name.length():
		var c := os_name.unicode_at(i)
		if c >= 32 and c < 127 and c != 40 and c != 41:
			os += os_name[i]
	os = os.strip_edges()
	if os.is_empty():
		os = "unknown"
	return ("SynxedRadio-Godot/%s (%s)" % [version, os]).substr(0, MAX_USER_AGENT)


## The device's locale (en_GB, sr_Latn_RS, ca_ES@valencia) as a BCP 47 tag (en-GB), or "" when it
## doesn't make one. Falls back to its language alone.
static func language(locale: String) -> String:
	var s := locale
	for cut in ["@", "."]:
		var at := s.find(cut)
		if at >= 0:
			s = s.substr(0, at)
	s = s.replace("_", "-").strip_edges()
	var tag := RegEx.create_from_string("^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$")
	if s.length() <= MAX_LANGUAGE and tag.search(s) != null:
		return s
	var first := s.get_slice("-", 0)
	return first if first.length() <= 8 and tag.search(first) != null else ""
