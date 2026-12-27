## Real HTTP calls, each on its own thread with Godot's HTTPClient, so nothing waits on the
## main thread. Results are handed back on the main thread through the host. Redirects
## are not followed. Tells the host when the network seems to be down or back.
extends "../core/http.gd"

const USER_AGENT := "SynxedGodot"
## How long a download cut part-way is held for the network to come back (watched time
## only, as core/download_watch.gd counts it), and how often it is asked for again meanwhile.
const RESUME_HOLD_MS := 30000
const RESUME_GAP_MS := 1000
## And never more tries than this in a row without a byte, whatever the time.
const RESUME_MAX_TRIES := 40
## A tracking call's whole time, and the most of its answer read before it is dropped.
const BEACON_TIMEOUT_MS := 10000
const BEACON_MAX_BYTES := 65536
const AdHosts = preload("../core/ad_hosts.gd")
const DownloadWatch = preload("../core/download_watch.gd")

## No byte for this long ends a download that had begun, and a cut download is held this long
## (tests shorten both).
var stall_ms := DownloadWatch.STALL_MS
var resume_hold_ms := RESUME_HOLD_MS
## Tests move the downloads' clock on, as if the device had slept.
var clock_offset_ms := 0


func _now() -> int:
	return Time.get_ticks_msec() + clock_offset_ms

var _host
var _threads: Array[Thread] = []
var _threads_lock := Mutex.new()
var _active: Array = []
## The game is closing (drain): no tracking call starts after it.
var _closed := false


class RealCall extends Call:
	var _lock := Mutex.new()

	func cancel() -> void:
		_lock.lock()
		cancelled = true
		_lock.unlock()

	func is_cancelled() -> bool:
		_lock.lock()
		var c := cancelled
		_lock.unlock()
		return c

	func set_paused(on: bool) -> void:
		_lock.lock()
		paused = on
		_lock.unlock()

	func is_paused() -> bool:
		_lock.lock()
		var p := paused
		_lock.unlock()
		return p

	func set_playing() -> void:
		_lock.lock()
		playing = true
		_lock.unlock()

	func is_playing() -> bool:
		_lock.lock()
		var p := playing
		_lock.unlock()
		return p

	func set_quality_ok(on: bool) -> void:
		_lock.lock()
		quality_ok = on
		_lock.unlock()

	## Audio that plays carries on at its own quality; one not yet playing only at the network's.
	func may_resume() -> bool:
		_lock.lock()
		var ok := playing or quality_ok
		_lock.unlock()
		return ok


func _init(host) -> void:
	_host = host


func post_json(url: String, json: String, timeout_ms: int, done: Callable) -> Call:
	var c := RealCall.new()
	c.url = url
	c.method = "POST"
	c.body = json
	c.first_byte_ms = timeout_ms
	c.total_ms = timeout_ms
	c.max_bytes = 4 * 1024 * 1024
	c.done = done
	_run(c)
	return c


func get_stream(url: String, first_byte_ms: int, total_ms: int, max_bytes: int, into, done: Callable, address := "") -> Call:
	var c := RealCall.new()
	c.url = url
	c.address = address
	c.first_byte_ms = first_byte_ms
	c.total_ms = total_ms
	c.max_bytes = max_bytes
	c.into = into
	c.done = done
	_run(c)
	return c


## A partner ad's tracking call: a GET on its own thread, never on the audio's path, at the address the
## engine checked as public, with only a user agent and Accept. Its answer is read and dropped; a
## redirect isn't followed, and it is never tried again.
func beacon(url: String, user_agent: String, address: String) -> Call:
	var c := RealCall.new()
	if _closed:
		# The game is closing and the threads have been joined: no new one is started.
		c.cancelled = true
		return c
	c.url = url
	c.beacon = true
	c.user_agent = user_agent
	c.address = address
	c.first_byte_ms = BEACON_TIMEOUT_MS
	c.total_ms = BEACON_TIMEOUT_MS
	c.max_bytes = BEACON_MAX_BYTES
	c.done = func(_r): pass
	_run(c)
	return c


func _run(c: RealCall) -> void:
	# Drained (the game closing, or its data erased): no new call goes out; it ends as cancelled.
	if _closed:
		c.cancel()
		return
	var t := Thread.new()
	_threads_lock.lock()
	_threads.append(t)
	_active = _active.filter(func(a): return not a.answered)
	_active.append(c)
	_threads_lock.unlock()
	t.start(func(): _work(c))


## Main thread: joins threads that have finished.
func pump() -> void:
	_threads_lock.lock()
	var i := 0
	while i < _threads.size():
		if not _threads[i].is_alive():
			_threads[i].wait_to_finish()
			_threads.remove_at(i)
		else:
			i += 1
	_threads_lock.unlock()


## When the game closes: the last events' call gets a moment to finish; then every call still
## running is cancelled (each notices within a few milliseconds) and its thread joined.
func drain(seconds: float) -> void:
	_closed = true
	_threads_lock.lock()
	for c in _active:
		# The last events, and tracking calls already on their way (what the ad reached), get the moment too.
		if not c.url.ends_with("/v1/events") and not c.beacon:
			c.cancel()
	_threads_lock.unlock()
	var until := _now() + int(seconds * 1000)
	while _now() < until:
		pump()
		_threads_lock.lock()
		var left := _threads.size()
		_threads_lock.unlock()
		if left == 0:
			return
		OS.delay_msec(10)
	_threads_lock.lock()
	for c in _active:
		c.cancel()
	var threads := _threads.duplicate()
	_threads.clear()
	_threads_lock.unlock()
	for t in threads:
		t.wait_to_finish()


static func split_url(url: String) -> Dictionary:
	var https := url.begins_with("https://")
	if not https and not url.begins_with("http://"):
		return {}
	var rest := url.substr(8 if https else 7)
	# A fragment is never sent.
	var hash := rest.find("#")
	if hash >= 0:
		rest = rest.substr(0, hash)
	# The host ends at the first "/" or "?" (https://host?x=1 asks for /?x=1).
	var end := rest.length()
	for sep in ["/", "?"]:
		var at := rest.find(sep)
		if at >= 0 and at < end:
			end = at
	var authority := rest.substr(0, end)
	var path := rest.substr(end)
	if not path.begins_with("/"):
		path = "/" + path
	var host := authority
	var port := 443 if https else 80
	var colon := authority.rfind(":")
	if colon > 0:
		host = authority.substr(0, colon)
		port = int(authority.substr(colon + 1))
	if host.is_empty() or port <= 0:
		return {}
	return {"https": https, "host": host, "port": port, "path": path}


func _work(c: RealCall) -> void:
	var r := _fetch(c)
	c.answered = true
	var host = _host
	# Only the radio's own server says whether the network is there: a CDN or image address that
	# fails is that address failing.
	var radio: bool = c.url.begins_with(host._probe_url) if "_probe_url" in host else false
	if r.network_error and radio:
		host.network_failed()
	elif r.status > 0:
		host.network_ok()
	host.post_to_main(func():
		# The callback is let go once it has run or been dropped: it often holds the call itself
		# (through the caller's holder), and a cycle like that would keep both alive.
		var done := c.done
		c.done = Callable()
		c.into = null
		if c.is_cancelled() or not done.is_valid():
			return
		done.call(r))


func _fetch(c: RealCall) -> Dictionary:
	var u := split_url(c.url)
	if u.is_empty():
		return result(0, PackedByteArray(), true)
	var watch := DownloadWatch.new(_now(), c.first_byte_ms, c.total_ms, stall_ms)
	var tls := _tls_for(c, u)
	if not c.address.is_empty() and (not u.https or not AdHosts.is_public(c.address)):
		# Refused as an address that fails the name check: the next is tried.
		return result(0, PackedByteArray())
	var client := HTTPClient.new()
	if client.connect_to_host(_connect_to(c, u), u.port, tls) != OK:
		return result(0, PackedByteArray(), true)
	while true:
		if c.is_cancelled():
			client.close()
			return result(0, PackedByteArray(), false, false, true)
		client.poll()
		var st := client.get_status()
		if st == HTTPClient.STATUS_CONNECTED:
			break
		if st in [HTTPClient.STATUS_CANT_RESOLVE, HTTPClient.STATUS_CANT_CONNECT, HTTPClient.STATUS_CONNECTION_ERROR, HTTPClient.STATUS_TLS_HANDSHAKE_ERROR, HTTPClient.STATUS_DISCONNECTED]:
			client.close()
			return result(0, PackedByteArray(), true)
		if watch.check(_now(), 0) != DownloadWatch.Verdict.GOING:
			client.close()
			return result(0, PackedByteArray(), false, true)
		OS.delay_msec(5)
	return _request(c, u, client, tls, watch)


## Ad audio connects to the address that was checked, as an IP address, so the name
## is never looked up again between the check and the fetch. TLS still names the address's own host,
## for SNI and for checking its certificate. Godot's HTTPClient doesn't show the socket it opened, so
## the address it reached isn't read back: it connects to exactly the IP address it is given.
static func _connect_to(c: RealCall, u: Dictionary) -> String:
	return u.host if c.address.is_empty() else c.address


static func _tls_for(c: RealCall, u: Dictionary) -> TLSOptions:
	if not u.https:
		return null
	return TLSOptions.client() if c.address.is_empty() else TLSOptions.client(null, u.host)


## The Host header a connection to an address sends itself (HTTPClient would name the address).
static func _host_header(c: RealCall, u: Dictionary) -> PackedStringArray:
	if c.address.is_empty():
		return PackedStringArray()
	return PackedStringArray(["Host: " + (u.host if u.port == 443 else "%s:%d" % [u.host, u.port])])


## A request's headers (a POST adds its Content-Type). A tracking call sends its own user agent, Accept and,
## connecting to an address, Host: nothing of ours.
static func _headers(c: RealCall, u: Dictionary) -> PackedStringArray:
	var headers := PackedStringArray(["User-Agent: " + (c.user_agent if c.beacon else USER_AGENT), "Accept: */*"])
	headers.append_array(_host_header(c, u))
	return headers


func _request(c: RealCall, u: Dictionary, client: HTTPClient, tls: TLSOptions, watch: DownloadWatch) -> Dictionary:
	var headers := _headers(c, u)
	var err := OK
	if c.method == "POST":
		headers.append("Content-Type: application/json")
		err = client.request(HTTPClient.METHOD_POST, u.path, headers, c.body)
	else:
		err = client.request(HTTPClient.METHOD_GET, u.path, headers)
	if err != OK:
		client.close()
		return result(0, PackedByteArray(), true)
	watch.ask_again(_now())
	while true:
		if c.is_cancelled():
			client.close()
			return result(0, PackedByteArray(), false, false, true)
		client.poll()
		var st := client.get_status()
		if st == HTTPClient.STATUS_BODY or st == HTTPClient.STATUS_CONNECTED:
			break
		if st != HTTPClient.STATUS_REQUESTING:
			client.close()
			return result(0, PackedByteArray(), true)
		# No first byte within the time the settings give.
		if watch.check(_now(), 0) != DownloadWatch.Verdict.GOING:
			client.close()
			return result(0, PackedByteArray(), false, true)
		OS.delay_msec(5)
	# The first-byte limit runs on until the body's first byte, not just the answer's headers.
	var status := client.get_response_code()
	# The file's validator, so a resumed download only ever joins the same file (If-Range).
	var validator := ""
	for h in client.get_response_headers():
		var l := h.to_lower()
		if l.begins_with("etag:"):
			validator = h.substr(5).strip_edges()
		elif l.begins_with("last-modified:") and validator.is_empty():
			validator = h.substr(14).strip_edges()
	if c.into != null:
		c.into.set_status(status)
	var body := PackedByteArray()
	var length := client.get_response_body_length()
	if length > c.max_bytes:
		client.close()
		return result(status, PackedByteArray(), false, false, false, true)
	# Only a stall ends a download whose bytes keep coming, or the safety cap.
	var stalled := false
	while client.get_status() == HTTPClient.STATUS_BODY:
		if c.is_cancelled():
			client.close()
			return result(0, PackedByteArray(), false, false, true)
		if c.is_paused():
			# Nobody can hear the radio: read nothing, and the time spent waiting doesn't count.
			OS.delay_msec(20)
			watch.hold(_now())
			continue
		client.poll()
		var chunk := client.read_response_body_chunk()
		if body.size() + chunk.size() > c.max_bytes:
			client.close()
			return result(status, PackedByteArray(), false, false, false, true)
		body.append_array(chunk)
		if c.into != null and not chunk.is_empty():
			c.into.append(chunk, c.max_bytes)
		var verdict := watch.check(_now(), body.size())
		if verdict == DownloadWatch.Verdict.TOO_LONG:
			# Past the safety cap: never carried on.
			client.close()
			return result(status, body, true)
		if verdict == DownloadWatch.Verdict.NO_FIRST_BYTE:
			# Headers, then no byte of the body in time: as a slow first byte, the next address.
			client.close()
			return result(status, PackedByteArray(), false, true)
		if verdict != DownloadWatch.Verdict.GOING:
			# No byte for the stall limit. Audio that plays ends where it stopped; a download
			# not yet playing carries on from the byte it reached, below.
			stalled = true
			break
		if chunk.is_empty():
			OS.delay_msec(5)
	var end := client.get_status()
	client.close()
	var short := length >= 0 and body.size() < length
	if stalled and (c.is_playing() or c.method != "GET"):
		return result(status, body, true)
	if (short or stalled or (end != HTTPClient.STATUS_CONNECTED and end != HTTPClient.STATUS_DISCONNECTED)) \
			and status == 200 and length > 0 and c.method == "GET" and not c.beacon and c.may_resume():
		# The server closed a download that waited while the radio was quiet, the connection or
		# the network dropped part-way, or a download not yet playing stalled. It carries on from
		# the byte it reached, from the same address, once the network answers again.
		if _resume(c, u, tls, body, length, watch, validator):
			return result(status, body)
		if c.is_cancelled():
			return result(0, PackedByteArray(), false, false, true)
		return result(status, body, true)
	if stalled or (end != HTTPClient.STATUS_CONNECTED and end != HTTPClient.STATUS_DISCONNECTED):
		return result(status, body, true)
	if short:
		return result(status, body, true)
	return result(status, body)


## Asks for the rest of a download from the byte it reached (a Range request), and appends it to
## body (and the call's buffer). True once the whole file is here. A few tries; a server that
## answers with anything but 206 for that range ends it, and so does the safety cap: a download
## past it is never carried on. Audio already playing that stalls again ends where it stopped.
func _resume(c: RealCall, u: Dictionary, tls: TLSOptions, body: PackedByteArray, length: int, watch: DownloadWatch, validator: String) -> bool:
	# The song holds while the network is away. It is asked for again every
	# RESUME_GAP_MS for up to resume_hold_ms and RESUME_MAX_TRIES tries, both counted again from
	# each try that brought bytes. The hold is the watch's own time: neither the radio held quiet
	# nor a device asleep (a gap over 2 s) uses it up.
	var hold_from := watch.watched_ms()
	var attempt := 0
	while true:
		if attempt > 0:
			var gap_end := _now() + RESUME_GAP_MS
			while _now() < gap_end:
				if c.is_cancelled():
					return false
				OS.delay_msec(20)
				if c.is_paused():
					watch.hold(_now())
				else:
					watch.check(_now(), body.size())
		# While nobody can hear the radio, nothing is asked for; it carries on when sound is back.
		while c.is_paused():
			if c.is_cancelled():
				return false
			OS.delay_msec(20)
			watch.hold(_now())
		watch.check(_now(), body.size())
		if watch.watched_ms() - hold_from > resume_hold_ms or attempt >= RESUME_MAX_TRIES:
			return false
		if watch.over_cap(_now()) or not c.may_resume():
			return false
		attempt += 1
		if c.is_cancelled():
			return false
		var client := HTTPClient.new()
		if client.connect_to_host(_connect_to(c, u), u.port, tls) != OK:
			continue
		watch.ask_again(_now())
		var ok := false
		while true:
			if c.is_cancelled():
				client.close()
				return false
			client.poll()
			var st := client.get_status()
			if st == HTTPClient.STATUS_CONNECTED:
				ok = true
				break
			if st not in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING] or watch.check(_now(), body.size()) != DownloadWatch.Verdict.GOING:
				break
			OS.delay_msec(5)
		if not ok:
			client.close()
			continue
		var headers := PackedStringArray(["User-Agent: " + USER_AGENT, "Accept: */*", "Range: bytes=%d-" % body.size()])
		headers.append_array(_host_header(c, u))
		if not validator.is_empty():
			headers.append("If-Range: " + validator) # a changed file answers 200, which ends the resume
		if client.request(HTTPClient.METHOD_GET, u.path, headers) != OK:
			client.close()
			continue
		watch.ask_again(_now())
		while client.get_status() == HTTPClient.STATUS_REQUESTING and watch.check(_now(), body.size()) == DownloadWatch.Verdict.GOING:
			if c.is_cancelled():
				client.close()
				return false
			client.poll()
			OS.delay_msec(5)
		if not client.has_response():
			client.close() # no answer: the network is still away, asked again
			continue
		if client.get_status() != HTTPClient.STATUS_BODY or client.get_response_code() != 206:
			client.close()
			return false
		# Only the rest of this same file: the range must start at the byte asked for, and the
		# file's length must be the one the first answer gave.
		var range := ""
		for h in client.get_response_headers():
			if h.to_lower().begins_with("content-range:"):
				range = h.substr(14).strip_edges()
		if range != "bytes %d-%d/%d" % [body.size(), length - 1, length]:
			client.close()
			return false
		var had := body.size()
		var stalled := false
		while client.get_status() == HTTPClient.STATUS_BODY:
			if c.is_cancelled():
				client.close()
				return false
			if c.is_paused():
				OS.delay_msec(20)
				watch.hold(_now())
				continue
			client.poll()
			var chunk := client.read_response_body_chunk()
			if body.size() + chunk.size() > length:
				client.close()
				return false
			body.append_array(chunk)
			if c.into != null and not chunk.is_empty():
				c.into.append(chunk, c.max_bytes)
			var verdict := watch.check(_now(), body.size())
			if verdict == DownloadWatch.Verdict.TOO_LONG:
				client.close()
				return false
			if verdict != DownloadWatch.Verdict.GOING:
				stalled = true
				break
			if chunk.is_empty():
				OS.delay_msec(5)
		client.close()
		if body.size() == length:
			return true
		if stalled and c.is_playing():
			return false # audio that plays and stalls ends where it stopped
		if body.size() > had:
			# Bytes came: the hold and the tries count again from here.
			hold_from = watch.watched_ms()
			attempt = 0
	return false
