## One ad slot being filled: the fill list is tried in order and the first entry that
## works plays. When nothing fills in time the music carries on; it never waits on an ad.
## Godot has no partner ad SDK, so a `client` fill is skipped (the engine has no adapters).
## A slot asks for its ad once. When the radio goes quiet before the ad plays, the
## answer is kept (its download waits) and played when sound comes back; only an answer out of
## date by its own terms (its signed addresses) is asked for again, and that is a new ask.
extends RefCounted

const AdHosts = preload("ad_hosts.gd")
const AdTracking = preload("ad_tracking.gd")

const JsonUtil = preload("json_util.gd")

const PlayItem = preload("play_item.gd")
const Http = preload("http.gd")
const ApiTypes = preload("api_types.gd")

enum Step { NONE, WAIT_AUDIO, ASKING, CLIENT, HELD }

const DEFAULT_ASK_TIMEOUT_MS := 3000
## The whole slot, every fill together: then the music carries on.
const SLOT_BUDGET_MS := 15000

var _engine
var _slot: Dictionary
var _station_id := ""
var _playing
var _crossfade := 0.0
var _prepared = null
var _index := -1
var _step: Step = Step.NONE
var _deadline := 0.0
var _item = null
var _fill = null
var _ask = null
var _adapter = null
var _started := false
var _slot_deadline := 0.0
## The slot's own clock, in seconds: it moves only while the slot is ticked with sound on, a frame
## at a time (never more than MAX_STEP), so a quiet spell or a game held in the background (no
## frames at all) never runs its time out. Deadlines are on this clock.
var _clock := 0.0
var _last_now := -1.0
const MAX_STEP := 0.25
## A quiet spell lets an out-of-date answer be asked for once more.
var _may_ask_again := false
## When the item's signed addresses stop working (Unix ms), read once per item.
var _until_of = null
var _until_ms := 0
var done := false
## When the song list this slot came from stops being valid (server ms; 0 when unknown).
var _list_until_ms := 0


func _init(engine, slot: Dictionary, playing, prepared, crossfade: float) -> void:
	_engine = engine
	_slot = slot
	_playing = playing
	_station_id = playing.station_id
	_list_until_ms = engine.list_valid_until_ms()
	_prepared = prepared
	_crossfade = crossfade


## A refresh carried this slot into a newer song list: it plays within that list's validity. A slot
## whose own list had already run out when the newer one came (a sleep) stays out of date: it ends.
func take_list_until(ms: int, server_now_ms: int) -> void:
	if _list_until_ms <= 0 or server_now_ms < _list_until_ms:
		_list_until_ms = ms


func begin(now: float) -> void:
	_last_now = now
	_slot_deadline = _clock + SLOT_BUDGET_MS / 1000.0
	_engine.ad_slot_reached(_slot, _playing)
	_next_fill(now)


func tick(now: float) -> void:
	if done:
		return
	if _engine.kids_mode():
		_no_ads()
		return
	if _last_now >= 0:
		_clock += clampf(now - _last_now, 0.0, MAX_STEP)
	_last_now = now
	match _step:
		Step.HELD:
			# The next fill waited for sound to come back.
			_step = Step.NONE
			_next_fill(now)
		Step.WAIT_AUDIO:
			# An answer out of date by its own terms is never fetched or played, downloaded or not.
			if _expired():
				_renew(now)
				return
			# Nothing new starts while the radio resyncs after a sleep, ads included: the slot waits,
			# and its time doesn't run meanwhile. Nothing starts from a list past its valid_until.
			match _engine.ad_may_start(_list_until_ms):
				_engine.AdStart.AD_WAIT:
					return
				_engine.AdStart.AD_EXPIRED:
					_end_on_expired_list()
					return
			# A kept answer still in date once sound is back has had
			# its chance: if it runs out of date later, with sound, it can't play.
			_may_ask_again = false
			if _item.state == PlayItem.Fetch.NONE and _engine.may_download():
				_engine._load_item(_item, now)
			if _item.is_ready():
				_play()
			elif _item.state == PlayItem.Fetch.FAILED or _item.prepare_failed():
				_fail(now, "load_failed")
			elif _clock >= _deadline:
				_fail(now, "timeout")
		Step.ASKING, Step.CLIENT:
			if _clock >= _deadline:
				_fail(now, "timeout")


## While nobody can hear the radio the slot waits: its clock stops, so the silence never runs
## its time out.
func delay(_seconds: float) -> void:
	_last_now = -1.0


## The radio went quiet before the ad played. The slot keeps its answer; an ask under
## way is left to answer, so the slot is never asked twice.
func quiet() -> void:
	if not done:
		_may_ask_again = true


func _expired() -> bool:
	if _item == null or _item.kind != PlayItem.Kind.AD:
		return false
	# Audio already on the device needs no address.
	if _engine._cache != null and _engine._cache.has(_item.cache_id()):
		return false
	if _until_of != _item:
		_until_of = _item
		_until_ms = AdHosts.file_signed_until_ms(_item.file(_engine.quality_now()))
	return _engine.server_now_ms() >= _until_ms


## An asked-for answer out of date after a quiet spell is asked for again, once (a new
## ask); any other out-of-date entry can't play, and the next is tried.
func _renew(now: float) -> void:
	if _fill != null and _fill.get("kind", "") == "ask" and _may_ask_again:
		_may_ask_again = false
		_item.release()
		_item = null
		_until_of = null
		_index -= 1 # the same entry, asked again
		_next_fill(now)
	else:
		_fail(now, "load_failed")


## While the radio is quiet the ad being fetched for this slot waits, and carries on after.
func set_downloads_paused(on: bool) -> void:
	for it in [_item, _prepared]:
		if it != null and it.fetch != null:
			it.fetch.set_paused(on)


## Whether this slot is using the item (its fill, or the ad readied for it).
func holds(item) -> bool:
	return item != null and not done and (item == _item or item == _prepared)


## Stops trying, for a station change, a long silence or the radio stopping.
func abandon() -> void:
	if done:
		return
	done = true
	if _ask != null:
		_ask.cancel()
	_ask = null
	if _adapter != null:
		_adapter.cancel()
	if not _started:
		if _item != null:
			_item.release()
		if _prepared != null and _prepared != _item:
			_prepared.release()


func _next_fill(now: float) -> void:
	_step = Step.NONE
	_item = null
	_index += 1
	var fills: Array = _slot.get("fill", [])
	if _index >= fills.size() or _clock >= _slot_deadline:
		_finish()
		return
	if _engine.kids_mode():
		_no_ads()
		return
	if not _engine.audible:
		# An answer or a failure that arrived while the radio was quiet: the next entry
		# is tried when sound comes back, so nothing is asked for or fetched unheard.
		_index -= 1
		_step = Step.HELD
		return
	_fill = fills[_index]
	if typeof(_fill) != TYPE_DICTIONARY:
		_fill = null
		_next_fill(now)
		return
	# Nothing is asked for or fetched while the radio resyncs after a sleep (the entry waits, as
	# it does for sound), and nothing at all from a list past its valid_until: the slot ends.
	match _engine.ad_may_start(_list_until_ms):
		_engine.AdStart.AD_WAIT:
			_fill = null
			_index -= 1
			_step = Step.HELD
			return
		_engine.AdStart.AD_EXPIRED:
			_end_on_expired_list()
			return
	match _fill.get("kind", ""):
		"audio":
			if not _engine.audio_ad_usable(_fill.get("audio")):
				_fail(now, "load_failed")
				return
			if _prepared != null and _prepared.ad.get("ad_id", "") == _fill.audio.ad_id:
				_item = _prepared
				_prepared = null
				# It names the slot's programme, the one whose queue made it.
				_item.station_id = _playing.station_id
				_item.playlist_id = _playing.playlist_id
				_item.show_id = _playing.show_id
			else:
				_item = _new_ad_item(_fill.audio)
			_wait_for_audio(now)
		"ask":
			if _engine.token().is_empty() or not _engine.network_up():
				_fail(now, "no_fill")
				return
			var ask: Variant = _fill.get("ask")
			var timeout := int(ask.timeout_ms) if typeof(ask) == TYPE_DICTIONARY and int(ask.get("timeout_ms", 0)) > 0 else DEFAULT_ASK_TIMEOUT_MS
			_step = Step.ASKING
			_deadline = minf(_clock + timeout / 1000.0, _slot_deadline)
			var fill = _fill
			var holder := [null]
			holder[0] = _engine.http().post_json(_engine.base_url() + "/v1/ads/ask", _engine.ask_body(_slot, _station_id), timeout,
				func(r): _on_ask(holder[0], fill, r))
			_ask = holder[0]
		"client":
			# Kids mode is checked before a slot is reached, and again here. No ad adapter exists for
			# Godot, so a client fill is passed over.
			var client: Variant = _fill.get("client")
			var adapter_name: String = client.get("adapter", "") if typeof(client) == TYPE_DICTIONARY else ""
			if _engine.kids_mode() or adapter_name.is_empty() or not _engine.adapters.has(adapter_name):
				_fail(now, "not_supported")
				return
			_adapter = _engine.adapters[adapter_name]
			_step = Step.CLIENT
			_deadline = minf(_clock + _engine.ad_fill_timeout_ms() / 1000.0, _slot_deadline)
			var client_fill = _fill
			_adapter.play(client.get("placement", ""), _engine.ad_fill_timeout_ms(), func(played: bool):
				if done or client_fill != _fill:
					return
				_engine.ad_client_done(_slot, client_fill, played, _playing)
				if played:
					_finish()
				else:
					_fail(_engine.host().now, "partner_error"))
		_:
			_fail(now, "not_supported")


func _new_ad_item(audio_ad: Dictionary):
	var it := PlayItem.new()
	it.kind = PlayItem.Kind.AD
	it.ad = audio_ad
	it.ad_slot_id = _slot.get("id", "")
	it.ad_source = _fill.get("source", "")
	it.station_id = _playing.station_id
	it.playlist_id = _playing.playlist_id
	it.show_id = _playing.show_id
	return it


func _wait_for_audio(now: float) -> void:
	_step = Step.WAIT_AUDIO
	_deadline = minf(_clock + _engine.ad_fill_timeout_ms() / 1000.0, _slot_deadline)
	_item.ad_source = _fill.get("source", "")
	_item.ad_slot_id = _slot.get("id", "")
	# An answer out of date by its own terms is never fetched or played.
	if _expired():
		_renew(now)
		return
	if _item.state == PlayItem.Fetch.NONE:
		if not _engine.network_up():
			_fail(now, "load_failed")
			return
		# An answer that arrives while the radio is quiet loads its ad once sound is back.
		if _engine.may_download():
			_engine._load_item(_item, now)
	if _item.is_ready():
		_play()
	elif _item.state == PlayItem.Fetch.FAILED or _item.prepare_failed():
		_fail(now, "load_failed")


func _on_ask(call, fill, r: Dictionary) -> void:
	if call != _ask:
		return
	_ask = null
	if done or r.cancelled or fill != _fill or _step != Step.ASKING:
		return
	var now: float = _engine.host().now
	if not Http.ok(r):
		_fail(now, "timeout" if r.no_first_byte else "no_fill")
		return
	var answer: Variant = ApiTypes.read("AdAskResponse", JsonUtil.parse(r.body.get_string_from_utf8()))
	if answer == null or not _engine.audio_ad_usable(answer.audio):
		# A partner's ad with no file to fetch can't play: of its tracking, only error is called.
		if answer != null and typeof(answer.audio) == TYPE_DICTIONARY and AdTracking.of(answer.audio) != null:
			_engine.track_ad(_new_ad_item(answer.audio), "error", AdTracking.ERROR_FILE_NOT_FETCHED)
		_fail(now, "no_fill")
		return
	_item = _new_ad_item(answer.audio)
	# Only a quiet spell after this answer lets it be asked for again; one that arrives while quiet
	# is kept through it.
	_may_ask_again = not _engine.audible
	_wait_for_audio(now)


func _play() -> void:
	if _engine.kids_mode():
		_no_ads()
		return
	# The radio resyncs or the slot's list has expired: the ad waits (WAIT_AUDIO), and the next tick
	# plays it, or ends the slot once its list can't play any more.
	if _engine.ad_may_start(_list_until_ms) != _engine.AdStart.AD_GO:
		_step = Step.WAIT_AUDIO
		return
	# A partner's ad far longer than it says can't play: it fails before its start, and the next fill is tried.
	if _item.playback != null and _engine.partner_ad_too_long(_item, _item.playback.duration()):
		_step = Step.WAIT_AUDIO
		_fail(_engine.host().now, "load_failed")
		return
	_started = true
	done = true
	_engine._start_item(_item, _crossfade)


func _fail(now: float, reason: String) -> void:
	# A partner ad whose file couldn't be fetched (or played from what came) never started: of its
	# tracking, only error is called.
	if _step == Step.WAIT_AUDIO and _item != null:
		_engine.track_ad(_item, "error", AdTracking.ERROR_FILE_NOT_FETCHED)
	_report_failed(reason)
	_next_fill(now)


## The slot's song list ran out (its valid_until passed): the entry under way fails, once, and the
## slot ends there. Its other entries are never asked for or fetched.
func _end_on_expired_list() -> void:
	_report_failed("load_failed")
	_finish()


func _report_failed(reason: String) -> void:
	var ad_id := ""
	if _fill != null and typeof(_fill.get("audio")) == TYPE_DICTIONARY:
		ad_id = _fill.audio.get("ad_id", "")
	elif _item != null:
		ad_id = _item.ad.get("ad_id", "")
	if _fill != null:
		_engine.ad_failed(_slot, _fill, ad_id, reason, _playing)
	if _ask != null:
		_ask.cancel()
	_ask = null
	if _item != null and _item != _prepared:
		_item.release()


## A slot kept through a quiet spell can outlive a switch to kids mode: no ad then, and
## nothing more asked for.
func _no_ads() -> void:
	if _ask != null:
		_ask.cancel()
	_ask = null
	if _item != null and _item != _prepared:
		_item.release()
	_item = null
	_finish()


func _finish() -> void:
	done = true
	if _prepared != null:
		_prepared.release()
	_prepared = null
