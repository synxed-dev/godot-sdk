## The HTTP calls the radio makes. This base class is the tests' fake: each call is kept in
## `calls` and answered by the test with answer(). platform/godot_http.gd makes real calls.
## Every `done` callback runs on the main thread with a result dictionary (see result()).
extends RefCounted


class Call extends RefCounted:
	var url := ""
	var method := "GET"
	var body := ""
	var first_byte_ms := 0
	var total_ms := 0
	var max_bytes := 0
	var into = null
	var done: Callable
	var cancelled := false
	var answered := false
	## For ad audio, the checked public address to connect to (the name's own
	## lookup isn't used again), or "".
	var address := ""
	## A partner ad's tracking call (beacon()): only its user agent goes with it, and it is never resumed.
	var beacon := false
	var user_agent := ""

	var paused := false
	## The download's audio is the one playing: a stall ends it instead of carrying it on.
	var playing := false

	func cancel() -> void:
		cancelled = true

	func set_playing() -> void:
		playing = true

	## The quality the network chooses now is still this file's: if it breaks, it may carry on.
	var quality_ok := true

	func set_quality_ok(on: bool) -> void:
		quality_ok = on

	## A download waits, holding its connection, while paused.
	func set_paused(on: bool) -> void:
		paused = on


var calls: Array = []


## A result: status, body, and why it failed when it did.
static func result(status: int, body := PackedByteArray(), network_error := false, no_first_byte := false, cancelled := false, too_large := false) -> Dictionary:
	return {"status": status, "body": body, "network_error": network_error, "no_first_byte": no_first_byte,
		"cancelled": cancelled, "too_large": too_large}


static func ok(r: Dictionary) -> bool:
	return not r.network_error and not r.no_first_byte and not r.cancelled and not r.too_large and r.status >= 200 and r.status < 300


## POSTs JSON.
func post_json(url: String, json: String, timeout_ms: int, done: Callable) -> Call:
	var c := Call.new()
	c.url = url
	c.method = "POST"
	c.body = json
	c.total_ms = timeout_ms
	c.done = done
	calls.append(c)
	return c


## GETs a file fully, without following redirects, writing every byte into `into` (a
## growing_bytes, or null) as it arrives. Gives up with no_first_byte when nothing arrives
## within first_byte_ms, and too_large past max_bytes. Otherwise only a stall (no byte for 20 s)
## or total_ms, a safety cap, ends it (core/download_watch.gd). The caller marks `into` finished or failed.
## address: an IP address already checked to connect to instead of looking the name up again.
func get_stream(url: String, first_byte_ms: int, total_ms: int, max_bytes: int, into, done: Callable, address := "") -> Call:
	var c := Call.new()
	c.url = url
	c.first_byte_ms = first_byte_ms
	c.total_ms = total_ms
	c.max_bytes = max_bytes
	c.into = into
	c.done = done
	c.address = address
	calls.append(c)
	return c


## Calls a partner ad's tracking address once with a plain GET, sending only the given user agent
## (no install ID, token or header of ours), at the checked public `address`. Nobody waits on the
## answer and it is never tried again. Nothing about it is logged.
func beacon(url: String, user_agent: String, address: String) -> Call:
	var c := Call.new()
	c.url = url
	c.beacon = true
	c.user_agent = user_agent
	c.address = address
	c.done = func(_r): pass
	calls.append(c)
	return c


## Tests: answers a call (the oldest unanswered one whose URL contains `part`).
func answer(part: String, r: Dictionary) -> bool:
	for c in calls:
		if not c.answered and not c.cancelled and c.url.contains(part):
			c.answered = true
			if c.into != null and r.status > 0:
				c.into.set_status(r.status)
				c.into.append(r.body)
			c.done.call(r)
			return true
	return false


func pending(part: String) -> Array:
	return calls.filter(func(c): return not c.answered and not c.cancelled and c.url.contains(part))
