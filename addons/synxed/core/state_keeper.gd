## What the add-on keeps between runs, and the likes.
## The player is known only by the random install ID.
extends RefCounted

const JsonUtil = preload("json_util.gd")

const STATE_FILE := "state.json"
## In an earlier version the likes were one file for the install; now each game has its own
## ("likes-<tag>.json").
const LIKES_FILE := "likes.json"
## What belongs to a game, kept under its key's tag in state.json's "games". The
## rest (the install ID, mute, Shuffle, the ident gap and the clock) is the install's. Resume values are each
## marked with their game's tag ("game"), so a device that switches keys never sends one key's value under the other.
const PER_GAME := ["skips", "ads_day", "ads_count", "recently_played", "last_station", "last_kind", "last_id", "open_song", "open_ad", "rhythm"]
## Games kept at most; the one used longest ago goes first.
const MAX_GAMES := 20
const MAX_LIKES := 500
const MAX_RESUMES := 100
const MAX_PLAYED := 200

var _store
var _host
## The game key's tag (EventLog.tag_of); "" before start, when nothing per game is read.
var key_tag := ""
## Other games' values, by tag: {tag: {per-game key: value}}.
var _games := {}
## The saved state. Keys: install_id, muted, last_station, last_kind, last_id, shuffle, resumes
## ([{id, value}]), skips ([ms]), recently_played ([{track_id, at_ms}]), ads_day, ads_count,
## last_ident_ms, clock_server_ms, clock_wall_ms, and open_song: on a phone, the song that was
## playing as the game went to the background, as the song_stopped (reason background) that would
## end it, or {} (sent at the next start if the system ended the game meanwhile); open_ad, the same
## for an ad, as its ad_failed; and rhythm, the ad rhythm a relaunch brings back (rhythm_from).
var state: Dictionary
## [{track_id, title, artist, spotify, apple_music, youtube, cover_small, cover_large, liked_at, mix_entry}]
var likes: Array = []


static func defaults() -> Dictionary:
	return {
		"install_id": "", "muted": false, "last_station": "", "last_kind": "", "last_id": "",
		"shuffle": false, "resumes": [], "skips": [], "recently_played": [], "ads_day": "",
		"ads_count": 0, "last_ident_ms": 0, "ident_times": {}, "clock_server_ms": 0, "clock_wall_ms": 0, "open_song": {},
		"open_ad": {}, "rhythm": {},
	}


func _init(store, host) -> void:
	_store = store
	_host = host
	state = load_state(store)
	_games = _load_games(store)
	# Until a key is known, the per-game values are the install-wide ones saved before v0.1.11
	# (defaults when there are none): they become the first game's that has none of its own.
	likes = _load_likes(LIKES_FILE)


var _save_seq := 0
var _written_seq := 0
var _write_lock := Mutex.new()


## True until the values in `state` belong to a game.
var _unclaimed := true


## The radio starts with this key. Its game's skips, ads, recent songs, last
## programme and likes are read; an old install-wide value is read once as this game's, then moved.
func set_key(key: String) -> void:
	var tag := key.sha256_text().substr(0, 16) # as EventLog.tag_of: the key itself is never kept
	if tag == key_tag:
		return
	if not key_tag.is_empty():
		_games[key_tag] = _game_values()
	key_tag = tag
	var mine = _games.get(tag)
	if mine != null:
		_games.erase(tag)
		for k in PER_GAME:
			state[k] = mine[k]
		likes = _load_likes(_likes_file())
	elif _unclaimed:
		# The old install-wide values, read once as this game's, then moved.
		var old_likes := likes.duplicate()
		likes = _load_likes(_likes_file())
		if likes.is_empty() and not old_likes.is_empty():
			likes = old_likes
			# The old file is cleared only once the new one really holds them.
			var json := JSON.stringify({"items": likes})
			var store = _store
			var file := _likes_file()
			_host.run_in_background(func():
				store.write(file, json)
				if store.read(file) == json:
					store.write(LIKES_FILE, ""))
	else:
		for k in PER_GAME:
			state[k] = defaults()[k]
		likes = _load_likes(_likes_file())
	_unclaimed = false
	save_state()


func _game_values() -> Dictionary:
	var v := {}
	for k in PER_GAME:
		v[k] = state[k].duplicate(true) if typeof(state[k]) in [TYPE_ARRAY, TYPE_DICTIONARY] else state[k]
	return v


func _likes_file() -> String:
	return "likes-%s.json" % key_tag


## Other games' values as saved, each with every key of its own type.
static func _load_games(store) -> Dictionary:
	var out := {}
	var parsed: Variant = JsonUtil.parse(store.read(STATE_FILE)) if store != null else null
	if typeof(parsed) != TYPE_DICTIONARY or typeof(parsed.get("games")) != TYPE_DICTIONARY:
		return out
	for tag in parsed.games:
		if typeof(tag) != TYPE_STRING or not RegEx.create_from_string("^[0-9a-f]{16}$").search(tag) or typeof(parsed.games[tag]) != TYPE_DICTIONARY:
			continue
		var s := load_state_from(parsed.games[tag])
		var v := {}
		for k in PER_GAME:
			v[k] = s[k]
		out[tag] = v
	return out


## The saved state as it is on disk, with every key of its own type.
static func load_state(store) -> Dictionary:
	return load_state_from(JsonUtil.parse(store.read(STATE_FILE)) if store != null else null)


static func load_state_from(parsed: Variant) -> Dictionary:
	var s := defaults()
	if typeof(parsed) != TYPE_DICTIONARY:
		return s
	for k in ["install_id", "last_station", "last_kind", "last_id", "ads_day"]:
		if typeof(parsed.get(k)) == TYPE_STRING:
			s[k] = parsed[k]
	for k in ["muted", "shuffle"]:
		if typeof(parsed.get(k)) == TYPE_BOOL:
			s[k] = parsed[k]
	for k in ["ads_count", "last_ident_ms", "clock_server_ms", "clock_wall_ms"]:
		if typeof(parsed.get(k)) in [TYPE_INT, TYPE_FLOAT]:
			s[k] = int(parsed[k])
	if typeof(parsed.get("skips")) == TYPE_ARRAY:
		for t in parsed.skips:
			if typeof(t) in [TYPE_INT, TYPE_FLOAT]:
				s.skips.append(int(t))
	if typeof(parsed.get("resumes")) == TYPE_ARRAY:
		# At most MAX_RESUMES, the newest (the last written) kept, as writes keep them; read from the newest back, so a
		# long file costs no more than that.
		var kept := []
		var all: Array = parsed.resumes
		var i := all.size() - 1
		while i >= 0 and kept.size() < MAX_RESUMES:
			var r = all[i]
			i -= 1
			# A value over the API's 1024-byte limit, or that isn't a string, is dropped.
			if typeof(r) == TYPE_DICTIONARY and typeof(r.get("id")) == TYPE_STRING and typeof(r.get("value")) == TYPE_STRING \
					and String(r.value).length() <= 1024 and String(r.value).to_utf8_buffer().size() <= 1024:
				var entry := {"id": r.id, "value": r.value}
				# The game it was given under; one kept before games were told apart has none.
				if typeof(r.get("game")) == TYPE_STRING and not String(r.game).is_empty():
					entry["game"] = r.game
				# The played count kept with it (0.1.41 on); a negative one is dropped.
				if typeof(r.get("played")) in [TYPE_INT, TYPE_FLOAT] and int(r.played) >= 0:
					entry["played"] = int(r.played)
				kept.append(entry)
		kept.reverse()
		s.resumes = kept
	if typeof(parsed.get("recently_played")) == TYPE_ARRAY:
		for p in parsed.recently_played:
			if typeof(p) == TYPE_DICTIONARY and typeof(p.get("track_id")) == TYPE_STRING and is_uuid(p.track_id) and typeof(p.get("at_ms")) in [TYPE_INT, TYPE_FLOAT]:
				s.recently_played.append({"track_id": p.track_id, "at_ms": int(p.at_ms)})
	# When each sponsor's ident last played, by "game tag/sponsor ID".
	if typeof(parsed.get("ident_times")) == TYPE_DICTIONARY:
		for k in parsed.ident_times:
			var v = parsed.ident_times[k]
			if typeof(k) == TYPE_STRING and typeof(v) in [TYPE_INT, TYPE_FLOAT]:
				s.ident_times[k] = int(v)
	s.open_song = open_song_from(parsed.get("open_song"))
	s.open_ad = open_ad_from(parsed.get("open_ad"))
	s.rhythm = rhythm_from(parsed.get("rhythm"))
	return s


## A saved open ad as it was written, or {}: only an ad_failed (playback_failed) with its event ID,
## time, slot and source (as the event schema asks) is ever sent.
static func open_ad_from(v: Variant) -> Dictionary:
	if typeof(v) != TYPE_DICTIONARY:
		return {}
	var d: Dictionary = v
	if d.get("type") != "ad_failed" or d.get("ad_reason") != "playback_failed":
		return {}
	if typeof(d.get("event_id")) != TYPE_STRING or not is_uuid(d.event_id) or typeof(d.get("occurred_at")) != TYPE_STRING:
		return {}
	# What the event schema asks of every ad event: its slot and its source, within their limits. One
	# the radio would refuse would take the waiting plays' batch with it.
	for k in ["ad_slot_id", "ad_source"]:
		if typeof(d.get(k)) != TYPE_STRING or String(d[k]).is_empty() or String(d[k]).length() > 64:
			return {}
	if not RegEx.create_from_string("^[a-z0-9_]{1,40}$").search(String(d.ad_source)):
		return {}
	var out := {}
	for k in ["event_id", "type", "occurred_at", "ad_reason", "ad_slot_id", "ad_source"]:
		out[k] = d[k]
	if typeof(d.get("ad_id")) == TYPE_STRING and RegEx.create_from_string("^[A-Za-z0-9_.:-]{1,64}$").search(String(d.ad_id)):
		out.ad_id = d.ad_id
	for k in ["station_id", "playlist_id", "show_id"]:
		if typeof(d.get(k)) == TYPE_STRING and is_uuid(d[k]):
			out[k] = d[k]
	for k in ["mix_part", "mix_cut"]:
		if typeof(d.get(k)) in [TYPE_INT, TYPE_FLOAT]:
			out[k] = int(d[k])
	return out


## A saved ad rhythm as it was written, or {}: songs since the last ad slot (0 to 2), whether a slot
## was the last thing reached, whether a slot had been reached, the mix track the last part played,
## and when it was kept (the device's wall clock, ms).
static func rhythm_from(v: Variant) -> Dictionary:
	if typeof(v) != TYPE_DICTIONARY:
		return {}
	var d: Dictionary = v
	if typeof(d.get("since")) not in [TYPE_INT, TYPE_FLOAT] or typeof(d.get("at")) not in [TYPE_INT, TYPE_FLOAT]:
		return {}
	var track: String = d.track if typeof(d.get("track")) == TYPE_STRING and String(d.track).length() <= 64 else ""
	return {"since": clampi(int(d.since), 0, 2), "after": d.get("after") == true, "slot": d.get("slot") == true,
		"track": track, "at": int(d.at)}


## A saved open song as it was written, or {} for anything else: only a song_stopped with reason
## background, a song's UUIDs, a time and a heard time is ever sent.
static func open_song_from(v: Variant) -> Dictionary:
	if typeof(v) != TYPE_DICTIONARY:
		return {}
	var d: Dictionary = v
	if d.get("type") != "song_stopped" or d.get("reason") != "background":
		return {}
	for k in ["event_id", "track_id"]:
		if typeof(d.get(k)) != TYPE_STRING or not is_uuid(d[k]):
			return {}
	if typeof(d.get("occurred_at")) != TYPE_STRING or typeof(d.get("played_ms")) not in [TYPE_INT, TYPE_FLOAT] or int(d.played_ms) < 0:
		return {}
	var out := {}
	for k in ["event_id", "type", "occurred_at", "track_id", "reason", "quality"]:
		if typeof(d.get(k)) == TYPE_STRING:
			out[k] = d[k]
	for k in ["station_id", "playlist_id", "show_id"]:
		if typeof(d.get(k)) == TYPE_STRING and is_uuid(d[k]):
			out[k] = d[k]
	for k in ["played_ms", "mix_part", "mix_cut"]:
		if typeof(d.get(k)) in [TYPE_INT, TYPE_FLOAT]:
			out[k] = int(d[k])
	return out


func _load_likes(file: String) -> Array:
	var out := []
	var parsed: Variant = JsonUtil.parse(_store.read(file))
	if typeof(parsed) == TYPE_DICTIONARY and typeof(parsed.get("items")) == TYPE_ARRAY:
		for l in parsed.items:
			if typeof(l) == TYPE_DICTIONARY and typeof(l.get("track_id")) == TYPE_STRING:
				var e := {}
				for k in ["track_id", "title", "artist", "spotify", "apple_music", "youtube", "cover_small", "cover_large", "liked_at"]:
					e[k] = l[k] if typeof(l.get(k)) == TYPE_STRING else ""
				e["mix_entry"] = int(l.get("mix_entry", 0)) if typeof(l.get("mix_entry")) in [TYPE_INT, TYPE_FLOAT] else 0
				out.append(e)
	return out


static func _last_used(v: Dictionary) -> int:
	var last := 0
	for t in v.skips:
		last = maxi(last, t)
	for p in v.recently_played:
		last = maxi(last, p.at_ms)
	return last


static func is_uuid(s: String) -> bool:
	var re := RegEx.create_from_string("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
	return re.search(s) != null


## A random version-4 UUID from the system's secure random source.
static func new_uuid() -> String:
	var b := Crypto.new().generate_random_bytes(16)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]


const MAX_IDENT_TIMES := 50


## When this sponsor's ident last played in this game: each sponsor's gap is its own. A sponsor with none of its
## own falls back to the install-wide time kept before (last_ident_ms), which the radio no longer writes.
func ident_at(sponsor_id: String) -> int:
	return int(state.ident_times.get(_ident_key(sponsor_id), state.last_ident_ms))


## This sponsor's ident played (or was passed over) now, in this game.
func set_ident_at(sponsor_id: String, server_ms: int) -> void:
	var times: Dictionary = state.ident_times
	times[_ident_key(sponsor_id)] = server_ms
	while times.size() > MAX_IDENT_TIMES:
		var oldest := ""
		for k in times:
			if oldest.is_empty() or int(times[k]) < int(times[oldest]):
				oldest = k
		times.erase(oldest)


## For tests: no ident has played yet, for any sponsor.
func clear_ident_times() -> void:
	state.ident_times = {}
	state.last_ident_ms = 0


func _ident_key(sponsor_id: String) -> String:
	return "%s/%s" % [key_tag, sponsor_id]


## The install ID is made once and kept.
func install_id() -> String:
	if not is_uuid(state.install_id):
		state.install_id = new_uuid()
		save_state()
	return state.install_id


## Ads heard today, by the device's own day.
func ads_heard_today() -> int:
	return state.ads_count if state.ads_day == _host.local_today else 0


func count_ad_heard() -> void:
	if state.ads_day != _host.local_today:
		state.ads_day = _host.local_today
		state.ads_count = 0
	state.ads_count += 1
	save_state()


## Track IDs played in the last hour, oldest first, at most 200. Before the server's time is
## known, the age comes from the last known server time plus what the device says has passed.
func recently_played(server_now_ms: int) -> Array:
	var now := server_now_ms
	if now <= 0:
		if state.clock_server_ms <= 0:
			return []
		now = state.clock_server_ms + maxi(0, _host.wall_ms - state.clock_wall_ms)
	_prune(now)
	var out := []
	# Only well-formed IDs go: the request takes UUIDs only, and one bad entry would have it refused.
	for p in state.recently_played:
		if is_uuid(String(p.track_id)):
			out.append(p.track_id)
	return out


func add_played(track_id: String, server_now_ms: int) -> void:
	if not is_uuid(track_id):
		return
	_prune(server_now_ms)
	state.recently_played.append({"track_id": track_id, "at_ms": server_now_ms})
	state.clock_server_ms = server_now_ms
	state.clock_wall_ms = _host.wall_ms
	while state.recently_played.size() > MAX_PLAYED:
		state.recently_played.pop_front()
	save_state()


func _prune(server_now_ms: int) -> void:
	if server_now_ms <= 0:
		return
	var cutoff := server_now_ms - 3600000
	state.recently_played = state.recently_played.filter(func(p): return p.at_ms >= cutoff and not p.track_id.is_empty())


## Whether a kept resume value is this game's.
func _mine(r: Dictionary) -> bool:
	return String(r.get("game", "")) == key_tag


## Values kept before games were told apart are read once under the current key, then kept under it: marked as
## this game's, so no other key reads them.
func _adopt_old() -> void:
	if key_tag.is_empty():
		return
	var changed := false
	for r in state.resumes:
		if not r.has("game"):
			r["game"] = key_tag
			changed = true
	if changed:
		save_state()


func resume_for(id: String) -> String:
	_adopt_old()
	for r in state.resumes:
		if r.id == id and _mine(r):
			return r.value
	return ""


func set_resume(id: String, value: String) -> void:
	# Before a game has started there is no key to keep it under, so nothing is kept.
	if id.is_empty() or key_tag.is_empty():
		return
	_adopt_old()
	state.resumes = state.resumes.filter(func(r): return not (r.id == id and _mine(r)))
	# The contract caps a resume value at 1024 bytes; a longer one is not kept.
	if not value.is_empty() and value.length() <= 1024 and value.to_utf8_buffer().size() <= 1024:
		var entry := {"id": id, "value": value}
		if not key_tag.is_empty():
			entry["game"] = key_tag
		state.resumes.append(entry)
	while state.resumes.size() > MAX_RESUMES:
		state.resumes.pop_front()
	save_state()


## The played count kept with this resume value, so a relaunch carries on where the player was;
## -1 when the kept resume value is another one, or none was counted with it.
func played_for(id: String, resume: String) -> int:
	if id.is_empty() or resume.is_empty():
		return -1
	_adopt_old()
	for r in state.resumes:
		if r.id == id and _mine(r):
			return int(r.played) if r.value == resume and r.has("played") else -1
	return -1


## Keeps the played count with the resume value it counts from, in the same entry, so it is kept as
## long and cleared with it. Nothing is kept when the entry holds another resume value (or none).
## `save` false: the caller saves the state itself straight after.
func set_played(id: String, resume: String, played: int, save := true) -> void:
	if id.is_empty() or resume.is_empty():
		return
	_adopt_old()
	for r in state.resumes:
		if r.id == id and _mine(r):
			if r.value != resume:
				return
			played = maxi(0, played)
			if int(r.get("played", -1)) == played:
				return
			r["played"] = played
			if save:
				save_state()
			return


## Skips in the hour before server_now_ms, kept on the device and across restarts.
func skips_in_last_hour(server_now_ms: int) -> int:
	var n := 0
	for t in state.skips:
		if t > server_now_ms - 3600000 and t <= server_now_ms + 60000:
			n += 1
	return n


## A skip (or a charged switch) at `at_ms`, on the server's clock. Stamps are dropped once an hour older than
## `prune_now_ms` (the clock without the wall-clock steps the radio hasn't confirmed, so a device clock set forward
## erases nothing; `at_ms` when not given). A stamp ahead of now is never dropped, only not counted until its time.
func add_skip(at_ms: int, prune_now_ms := 0) -> void:
	var now := prune_now_ms if prune_now_ms > 0 else at_ms
	state.skips = state.skips.filter(func(t): return t > now - 3600000)
	state.skips.append(at_ms)
	while state.skips.size() > 120:
		state.skips.pop_front()
	save_state()


## The synced clock moved by `by_ms` (one answer far ahead, or the next one putting it right): everything stamped with
## it moves too, so no skip limit is lifted, no song played counts as old and no ident's gap is cut or stretched.
## Every game's values move: they share the clock. A move forward never puts a stamp past `now_ms` (the clock after
## it): one that only catches up a short sleep the clock didn't see would otherwise leave stamps made before it ahead.
func shift_clock(by_ms: int, now_ms := 0) -> void:
	if by_ms == 0:
		return
	var cap := now_ms if by_ms > 0 and now_ms > 0 else 0
	_shift_game(state, by_ms, cap)
	for tag in _games:
		_shift_game(_games[tag], by_ms, cap)
	var times: Dictionary = state.ident_times
	for k in times:
		if int(times[k]) > 0:
			times[k] = _moved(int(times[k]), by_ms, cap)
	if int(state.last_ident_ms) > 0:
		state.last_ident_ms = int(state.last_ident_ms) + by_ms
	if int(state.clock_server_ms) > 0:
		state.clock_server_ms = int(state.clock_server_ms) + by_ms
	save_state()


static func _moved(t: int, by_ms: int, cap: int) -> int:
	return mini(t + by_ms, maxi(t, cap)) if cap > 0 else t + by_ms


static func _shift_game(v: Dictionary, by_ms: int, cap := 0) -> void:
	if typeof(v.get("skips")) == TYPE_ARRAY:
		var moved := []
		for t in v.skips:
			moved.append(_moved(int(t), by_ms, cap))
		v.skips = moved
	if typeof(v.get("recently_played")) == TYPE_ARRAY:
		for p in v.recently_played:
			if typeof(p) == TYPE_DICTIONARY and p.has("at_ms"):
				p.at_ms = _moved(int(p.at_ms), by_ms, cap)


static func like_key(like: Dictionary) -> String:
	return like.track_id + ":e" + str(like.mix_entry) if int(like.get("mix_entry", 0)) > 0 else like.track_id


func has_like(key: String) -> bool:
	for l in likes:
		if like_key(l) == key:
			return true
	return false


## Kept on the device, newest first. False when it was already there.
func add_like(like: Dictionary) -> bool:
	if has_like(like_key(like)):
		return false
	likes.insert(0, like)
	while likes.size() > MAX_LIKES:
		likes.pop_back()
	_save_likes()
	return true


func _save_likes() -> void:
	if key_tag.is_empty():
		return
	var json := JSON.stringify({"items": likes})
	var store = _store
	var file := _likes_file()
	_host.run_in_background(func(): store.write(file, json))


## The install's values at the top, this game's and the other games' under "games" by tag. Old
## install-wide values not yet moved to a game stay where they were until a game takes them.
## now: written before this returns (the game is going to the background, where the system may
## end it at any moment); otherwise off the main thread.
func save_state(now := false) -> void:
	var out := state.duplicate(true)
	while _games.size() >= MAX_GAMES:
		var oldest := ""
		for t in _games:
			if oldest.is_empty() or _last_used(_games[t]) < _last_used(_games[oldest]):
				oldest = t
		_games.erase(oldest)
	var games := _games.duplicate(true)
	for k in PER_GAME:
		out.erase(k)
	if not key_tag.is_empty():
		games[key_tag] = _game_values()
	elif _unclaimed:
		for k in PER_GAME:
			out[k] = state[k]
	out["games"] = games
	var json := JSON.stringify(out)
	_save_seq += 1
	var seq := _save_seq
	if now:
		_write_state(json, seq)
		return
	_host.run_in_background(func(): _write_state(json, seq))


## Writes state.json unless a newer save already has: a save made now never loses to an older one
## still waiting on the worker.
func _write_state(json: String, seq: int) -> void:
	_write_lock.lock()
	if seq > _written_seq:
		_store.write(STATE_FILE, json)
		_written_seq = seq
	_write_lock.unlock()
