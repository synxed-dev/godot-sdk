## Unsent events, kept across restarts up to a fixed size and sent in batches.
## An event is a dictionary; empty fields are left out.
##
## Each stored event carries a hash of the game key it was made under, and a send
## carries only the current key's events. Another key's events
## stay in the file, unsent, until they are OTHER_KEY_DAYS old, then go. Events saved by v0.1.9 and
## earlier carry no key: they belong to no key, are never sent, and go the same way.
extends RefCounted

const JsonUtil = preload("json_util.gd")

const StateKeeper = preload("state_keeper.gd")
const ServerClock = preload("server_clock.gd")

const FILE_NAME := "events.json"
const MAX_STORED := 500
const MAX_BATCH := 200
## The most a batch's events may take, encoded. The radio takes request bodies up to 64 KiB; this
## leaves room for the session token and the wrapper, whatever the events grow to.
const MAX_BATCH_BYTES := 48 * 1024
## How long another key's unsent events are kept before they go.
const OTHER_KEY_DAYS := 7
const _DAY_MS := 86400000
## The tag of events saved before events carried a key (v0.1.9 and earlier). No key hashes to it.
const NO_KEY := "none"

## The fields an event may carry, in the order they are written.
const FIELDS := ["event_id", "type", "occurred_at", "station_id", "track_id", "playlist_id", "show_id",
	"mix_part", "mix_cut", "played_ms", "reason", "ad_slot_id", "ad_source", "ad_id", "ad_reason",
	"from_station_id", "quality", "from_cache", "failed_address", "error_code", "sponsor_id", "sponsorship_id"]

var _store
var _host
## The current key's unsent events, oldest first: what a send carries.
var items: Array = []
## When each of items was made (the device's wall clock, ms), for its expiry once the key changes.
var _made: Array = []
## Other keys' unsent events, never sent under this key: {k: tag, t: wall ms, e: event}.
var _others: Array = []
## The current key's tag (set_key); events are added under it.
var key_tag := ""
var dirty := false
var sending := false
var _in_flight := 0
## The clock's moves back made while a batch was on its way, [by_ms, after_ms] each: applied to that batch's events if it
## comes back to be tried again (move_back).
var _owed: Array = []
## The most events the next batch may hold: MAX_BATCH, halved each time the server refuses a batch
## as too large, and back to MAX_BATCH once one is taken.
var batch_limit := MAX_BATCH
## Every event added since the log was made, sent or not (for checks).
var added := 0
## The last session that was on: {k: key tag, token, until: the device's wall clock (ms) past which
## it is no longer tried}. Saved with the events only while some wait, so a relaunch can send them
## under it even when the radio is off by then.
var _drain := {}
## Saves are numbered: one that lands after a newer one never overwrites it (a timed save waiting
## on the worker behind a cache write, then a save made at once as the game goes to the background).
var _save_seq := 0
var _written_seq := 0
var _write_lock := Mutex.new()


func _init(store, host) -> void:
	_store = store
	_host = host
	_others = _load()


## A key's tag: a hash of the key, so the file never holds the key itself.
static func tag_of(key: String) -> String:
	return key.sha256_text().substr(0, 16)


## The radio starts with a key: from now on events are added and sent under its tag. The previous
## key's waiting events go back among the others; this key's own come forward to be sent.
func set_key(key: String) -> void:
	var tag := tag_of(key)
	if tag == key_tag:
		return
	if sending:
		batch_failed()
	for i in items.size():
		_others.append({"k": key_tag, "t": _made[i], "e": items[i]})
	items = []
	_made = []
	var rest := []
	for x in _others:
		if x.k == tag:
			items.append(x.e)
			_made.append(x.t)
		else:
			rest.append(x)
	_others = rest
	key_tag = tag
	_expire()
	dirty = true


func count() -> int:
	return items.size()


## Other keys' events still waiting (for checks).
func others_count() -> int:
	return _others.size()


func add(e: Dictionary) -> void:
	added += 1
	if String(e.get("event_id", "")).is_empty():
		e.event_id = StateKeeper.new_uuid()
	items.append(clean(e))
	_made.append(_host.wall_ms)
	# The newest are kept: the oldest go first when the store is full, other keys' first of all.
	while items.size() + _others.size() > MAX_STORED:
		if not _others.is_empty():
			_others.pop_front()
			continue
		items.pop_front()
		_made.pop_front()
		if _in_flight > 0:
			_in_flight -= 1
	dirty = true


## The clock was put back by `by_ms` (negative, never more than it read ahead): the waiting events stamped later than
## `after_ms` (the last stamp before it first read ahead) came from the clock while it read ahead, and move back by as
## much, in their order (each at least 1 ms after the one
## before it). A batch already in flight keeps its stamps. Returns
## the last moved stamp, or 0 when none moved.
func move_back(by_ms: int, after_ms: int) -> int:
	if by_ms >= 0:
		return 0
	var first := _in_flight if sending else 0
	# The batch on its way went with its old stamps: should it come back (failed, or refused as too large), it is moved
	# then, before it is tried again.
	if first > 0:
		_owed.append([by_ms, after_ms])
	return _move(first, items.size(), by_ms, after_ms)


## Moves the events in [from, to) stamped later than `after_ms` back by `by_ms`, each at least 1 ms after the one before
## it in that range. Returns the last moved stamp, or 0.
func _move(from: int, to: int, by_ms: int, after_ms: int) -> int:
	var prev := 0
	var last := 0
	for i in range(from, mini(to, items.size())):
		var ms := ServerClock.parse_ms(String(items[i].get("occurred_at", "")))
		if ms > after_ms:
			ms = maxi(ms + by_ms, prev + 1)
			items[i].occurred_at = ServerClock.format_iso(ms)
			last = ms
			dirty = true
		if ms > 0:
			prev = ms
	return last


## A batch that came back to be tried again takes the clock's moves made while it was on its way.
func _settle_owed(n: int) -> void:
	for o in _owed:
		_move(0, n, int(o[0]), int(o[1]))
	_owed = []


## Only the schema's fields, empty strings and unset numbers (negative) left out.
static func clean(e: Dictionary) -> Dictionary:
	var out := {}
	for k in FIELDS:
		if not e.has(k):
			continue
		var v: Variant = e[k]
		match typeof(v):
			TYPE_STRING:
				if not v.is_empty():
					out[k] = v
			TYPE_INT, TYPE_FLOAT:
				if k == "from_cache":
					out[k] = int(v) == 1
				elif k in ["mix_part", "mix_cut"]:
					if int(v) >= 1:
						out[k] = int(v)
				elif int(v) >= 0:
					out[k] = int(v)
			TYPE_BOOL:
				if k == "from_cache":
					out[k] = v
	return out


## The next batch as an events request body, or "" when there is nothing to send.
##
## Song progress: `progress` gives the song playing at this moment as a `song_progress` event, or
## an empty dictionary when none is. It is asked for only when a batch goes anyway, rides that
## batch (at most one, and only when the batch has room), and is never stored: a batch that fails
## leaves only the stored events to be tried again. With `alone` (the timed send), it goes by itself
## when nothing else is waiting.
func begin_batch(session_token: String, progress := Callable(), alone := false) -> String:
	if sending or session_token.is_empty():
		return ""
	var p := {}
	if items.is_empty():
		if not alone or not progress.is_valid():
			return ""
		p = _progress_event(progress)
		if p.is_empty():
			return ""
		_in_flight = 0
		sending = true
		return JSON.stringify({"session_token": session_token, "events": [p]})
	# As many as fit: by count, by the limit a refusal set, and by encoded size.
	var cap := mini(mini(MAX_BATCH, batch_limit), items.size())
	var n := 0
	var bytes := 0
	while n < cap:
		var size := JSON.stringify(items[n]).to_utf8_buffer().size() + 1
		if n > 0 and bytes + size > MAX_BATCH_BYTES:
			break
		bytes += size
		n += 1
	var events: Array = items.slice(0, n)
	if n < MAX_BATCH and progress.is_valid():
		p = _progress_event(progress)
		if not p.is_empty():
			events.append(p)
	_in_flight = n
	sending = true
	return JSON.stringify({"session_token": session_token, "events": events})


static func _progress_event(progress: Callable) -> Dictionary:
	var e: Variant = progress.call()
	if typeof(e) != TYPE_DICTIONARY or (e as Dictionary).is_empty():
		return {}
	if String(e.get("event_id", "")).is_empty():
		e.event_id = StateKeeper.new_uuid()
	return clean(e)


## The batch reached the server: those events are done.
func batch_sent() -> void:
	var n := mini(_in_flight, items.size())
	items = items.slice(n)
	_made = _made.slice(n)
	_in_flight = 0
	_owed = []
	sending = false
	dirty = true
	# A limit a refusal set holds until the outbox is empty, so the next full batch isn't refused too.
	if items.is_empty():
		batch_limit = MAX_BATCH


## The server refused the batch as too large (413): it is kept and sent again in halves. A single
## event refused on its own can never be taken, and only then is it let go.
func batch_too_large() -> void:
	if _in_flight <= 1:
		batch_sent()
		return
	batch_limit = maxi(1, _in_flight / 2)
	_settle_owed(_in_flight)
	_in_flight = 0
	sending = false


## The batch didn't reach the server; it stays for the next try.
func batch_failed() -> void:
	_settle_owed(_in_flight)
	_in_flight = 0
	sending = false


## Saves unsent events off the main thread.
func persist() -> void:
	if not dirty:
		return
	dirty = false
	var json := _file_json()
	_save_seq += 1
	var seq := _save_seq
	_host.run_in_background(func(): _write(json, seq))


## Saves unsent events now, for when the game is closing.
func persist_now() -> void:
	dirty = false
	_save_seq += 1
	_write(_file_json(), _save_seq)


## Writes the file unless a newer save already has.
func _write(json: String, seq: int) -> void:
	_write_lock.lock()
	if seq > _written_seq:
		_store.write(FILE_NAME, json)
		_written_seq = seq
	_write_lock.unlock()


## The session the current key's waiting events go under while the radio is off: kept, and saved
## with them, until it is used up, refused or past `until_wall_ms`.
func set_drain(token: String, until_wall_ms: int) -> void:
	if token.is_empty():
		clear_drain()
		return
	_drain = {"k": key_tag, "token": token, "until": until_wall_ms}
	dirty = true


func clear_drain() -> void:
	if _drain.is_empty():
		return
	_drain = {}
	dirty = true


## The saved drain session for the current key, or "" (none, another key's, or past its time).
func drain_token() -> String:
	if _drain.is_empty() or _drain.k != key_tag:
		return ""
	if int(_host.wall_ms) >= int(_drain.until):
		clear_drain()
		return ""
	return _drain.token


## The file: every waiting event with its key's tag and when it was made, and the drain session.
func _file_json() -> String:
	_expire()
	var all := _others.duplicate()
	for i in items.size():
		all.append({"k": key_tag, "t": _made[i], "e": items[i]})
	var out := {"version": 2, "items": all}
	# The session is on the device only while it is needed: while this key's plays wait, and before
	# its time is up.
	if not _drain.is_empty() and _drain.k == key_tag and not items.is_empty() and int(_host.wall_ms) < int(_drain.until):
		out.drain = _drain
	return JSON.stringify(out)


## Other keys' events older than OTHER_KEY_DAYS go. A wall clock set back keeps them no longer
## than that from the moment it is noticed.
func _expire() -> void:
	var now: int = _host.wall_ms
	var keep := []
	for x in _others:
		if int(x.t) > now:
			x.t = now
		if now - int(x.t) < OTHER_KEY_DAYS * _DAY_MS:
			keep.append(x)
	if keep.size() != _others.size():
		dirty = true
	_others = keep


static func _well_formed(e: Variant) -> bool:
	return typeof(e) == TYPE_DICTIONARY and typeof(e.get("event_id")) == TYPE_STRING and typeof(e.get("type")) == TYPE_STRING \
			and not e.event_id.is_empty() and not e.type.is_empty()


## Everything in the file, as other keys' events until set_key brings the current key's forward.
func _load() -> Array:
	var out := []
	var parsed: Variant = JsonUtil.parse(_store.read(FILE_NAME))
	if typeof(parsed) == TYPE_DICTIONARY and typeof(parsed.get("items")) == TYPE_ARRAY:
		var v: Variant = parsed.get("version", 1)
		var tagged := typeof(v) in [TYPE_INT, TYPE_FLOAT] and int(v) >= 2
		var d: Variant = parsed.get("drain")
		if tagged and typeof(d) == TYPE_DICTIONARY and typeof(d.get("k")) == TYPE_STRING \
				and typeof(d.get("token")) == TYPE_STRING and typeof(d.get("until")) in [TYPE_INT, TYPE_FLOAT]:
			_drain = {"k": d.k, "token": d.token, "until": int(d.until)}
		for x in parsed.items:
			if tagged:
				if typeof(x) == TYPE_DICTIONARY and typeof(x.get("k")) == TYPE_STRING and _well_formed(x.get("e")) \
						and typeof(x.get("t")) in [TYPE_INT, TYPE_FLOAT]:
					out.append({"k": x.k, "t": int(x.t), "e": clean(x.e)})
			elif _well_formed(x):
				# Saved before events carried a key: nobody can say whose, so they are never sent.
				out.append({"k": NO_KEY, "t": int(_host.wall_ms), "e": clean(x)})
	while out.size() > MAX_STORED:
		out.pop_front()
	return out
