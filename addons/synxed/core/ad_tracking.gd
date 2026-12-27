## A partner's ad comes with its own tracking addresses, called from the device as the ad plays:
## impression and start when its sound starts, the quartiles as that much is heard, complete at its
## end, click when the listener opens it, error when it can't play. Each event's addresses are called
## once, with a plain GET that carries nothing of ours (no install ID, no token, no header but the
## user agent), and never again: there are no retries, and nothing waits on the answer.
##
## This file only works out the addresses; the engine says when, and the HTTP layer calls them.
extends RefCounted

const UrlCheck = preload("url_check.gd")

const EVENTS := ["impression", "start", "first_quartile", "midpoint", "third_quartile", "complete", "click", "error"]
## The quartiles, in order, with how much of the ad each needs heard.
const QUARTILES := [["first_quartile", 0.25], ["midpoint", 0.5], ["third_quartile", 0.75]]
## At most this many addresses per event, as the contract caps them.
const MAX_PER_EVENT := 20
## [ERRORCODE]: the ad failed while it played, or its file couldn't be fetched.
const ERROR_WHILE_PLAYING := 400
const ERROR_FILE_NOT_FETCHED := 401


## The ad's tracking, or null when it has none (our own ads).
static func of(ad: Variant) -> Variant:
	if typeof(ad) != TYPE_DICTIONARY:
		return null
	var t: Variant = ad.get("tracking")
	return t if typeof(t) == TYPE_DICTIONARY else null


## The addresses to call for an event, with their macros filled in: [CACHEBUSTING] as 8 random
## digits, [TIMESTAMP] as the time (ISO 8601, UTC, percent-encoded) and, for an error, [ERRORCODE].
## Only plain https addresses with a host name are kept.
static func addresses(tracking: Variant, event: String, now_ms: int, error_code := 0) -> PackedStringArray:
	var out := PackedStringArray()
	if typeof(tracking) != TYPE_DICTIONARY or not EVENTS.has(event):
		return out
	var list: Variant = tracking.get(event)
	if typeof(list) != TYPE_ARRAY:
		return out
	var seen := {}
	for i in mini(list.size(), MAX_PER_EVENT):
		var raw: Variant = list[i]
		# An address listed twice is called once.
		if typeof(raw) != TYPE_STRING or seen.has(raw):
			continue
		seen[raw] = true
		var url := expand(raw, now_ms, error_code)
		if UrlCheck.is_plain_https(url):
			out.append(url)
	return out


## One address with its macros filled in. Other macros are left as they are.
static func expand(url: String, now_ms: int, error_code := 0) -> String:
	var s := url
	if s.contains("[CACHEBUSTING]"):
		s = s.replace("[CACHEBUSTING]", "%08d" % (randi() % 100000000))
	if s.contains("[TIMESTAMP]"):
		s = s.replace("[TIMESTAMP]", timestamp(now_ms).uri_encode())
	if error_code > 0 and s.contains("[ERRORCODE]"):
		s = s.replace("[ERRORCODE]", str(error_code))
	return s


## A time in Unix ms as ISO 8601 in UTC, to the millisecond: 2026-12-05T17:12:00.000Z.
static func timestamp(now_ms: int) -> String:
	var ms := maxi(0, now_ms)
	return Time.get_datetime_string_from_unix_time(ms / 1000) + ".%03dZ" % (ms % 1000)


## The host name of a plain https address.
static func host_of(url: String) -> String:
	var rest := url.substr(8)
	var end := rest.length()
	for sep in ["/", "?", "#"]:
		var at := rest.find(sep)
		if at >= 0 and at < end:
			end = at
	var authority := rest.substr(0, end)
	var colon := authority.rfind(":")
	return (authority.substr(0, colon) if colon >= 0 else authority).to_lower()
