## The radio. The server decides what plays; this follows the queue and the settings it is given
## and does nothing else. Everything here runs
## on the main thread from tick(); file, network and decoding work runs elsewhere. Nothing here
## may stop the game: every entry point is guarded by the singleton.
extends RefCounted

const JsonUtil = preload("json_util.gd")

const ApiTypes = preload("api_types.gd")
const Backoff = preload("backoff.gd")
const ServerClock = preload("server_clock.gd")
const Programme = preload("programme.gd")
const PlayItem = preload("play_item.gd")
const FileFetch = preload("file_fetch.gd")
const DownloadWatch = preload("download_watch.gd")
const AdRun = preload("ad_run.gd")
const AdHosts = preload("ad_hosts.gd")
const StateKeeper = preload("state_keeper.gd")
const EventLog = preload("event_log.gd")
const UrlCheck = preload("url_check.gd")
const Release = preload("release.gd")
const Http = preload("http.gd")
const Host = preload("host.gd")
const CoverLoader = preload("cover_loader.gd")
const AdTracking = preload("ad_tracking.gd")
const AdPrivacy = preload("ad_privacy.gd")

## How long the next song waits for the cache to open before it is downloaded all the same.
const CACHE_OPEN_WAIT_SECONDS := 1.0
## How much longer than it says a partner's ad may run, and the most one that says nothing may.
const PARTNER_AD_SLACK_SECONDS := 5.0
const PARTNER_AD_MAX_SECONDS := 120.0
## The fill sources that are our own ads; every other source is an ad partner's.
const OWN_AD_SOURCES := ["house", "test"]

signal ready
signal now_playing_changed(np)
signal state_changed(state: int)
signal error(code: String)
signal liked(like: Dictionary)
signal session_changed

enum Phase { STOPPED, STARTING, RUNNING, RETRYING, OFF }
## What the game sees. Same order as Synxed.RadioState.
enum State { STOPPED, STARTING, PLAYING, PAUSED, MUTED, WAITING, OFF }
enum Mode { REFRESH, CHANGE, DEFERRED }

## Marks a session's own queue of a station taken while the station had a kept resume value (never sent).
const HELD_SESSION_QUEUE := "_held_session"

const SESSION_TIMEOUT_MS := 30000
const QUEUE_TIMEOUT_MS := 20000
const EVENTS_TIMEOUT_MS := 20000
const DEFAULT_FIRST_BYTE_TIMEOUT_MS := 5000
const DEFAULT_AD_FILL_TIMEOUT_MS := 8000
const SKIP_FADE_SECONDS := 0.3
## A game switched off asks again after this long.
const OFF_RETRY_SECONDS := 300.0
## A session start or renewal from an SDK older than the radio's minimum.
const PLAYER_TOO_OLD_STATUS := 426
const PLAYER_TOO_OLD := "player_too_old"
const LOWERED_VOLUME := 0.3
const DUCK_SECONDS := 0.4
const STATION_SWITCH_FADE_SECONDS := 0.3
## The idle stop fades the radio out over its last this-many seconds; it never
## cuts the sound at full level.
const IDLE_FADE_SECONDS := 0.5
## Tuned from the ring, the old song and the new one cross in this long.
const CROSS_SECONDS := 0.15
const PERSIST_EVERY_SECONDS := 5.0
const READY_AHEAD_SONGS := 2
## A queue is asked for again this long before its valid_until.
const REFRESH_BEFORE_EXPIRY_MS := 60000
## While a tune-in is on its way, the old programme doesn't move on for this long.
const CHANGE_HOLD_SECONDS := 5.0
## When the radio goes quiet, its downloads stop after this long, so a quick toggle reloads
## nothing.
const DOWNLOAD_GRACE_SECONDS := 1.0
## The contract's largest `played`.
const MAX_PLAYED := 200
const PLATFORM := "godot"
## The link code's ask, and how long a code is good for at most.
const LINK_TIMEOUT_MS := 15000
const REPORT_TIMEOUT_MS := 15000
## The radio's answer to an ad's report, in the sheet's terms.
enum ReportAnswer { SENT, OFFLINE, TOO_MANY, REFUSED }
const LINK_CODE_MS := 600000
## Six of 2 to 9 and A to Z without I and O.
const LINK_CODE_PATTERN := "^[2-9A-HJ-NP-Z]{6}$"

var _http
var _audio
var _host
## The cache open for this session: null with no session.
var _cache
## Opens the cache with each session's cache key (core/cache_door.gd), or null for no cache.
var _cache_door
var _base_url := ""
var _sdk_version := ""
var adapters := {}
var clock := ServerClock.new()
var _session_backoff := Backoff.new()
var _queue_backoff := Backoff.new()
var _events_backoff := Backoff.new(5, 600)
var _fetch_backoff := Backoff.new()
var _removed := {}
var saved: StateKeeper
var event_log: EventLog

var _kids_latched := false
var phase: Phase = Phase.STOPPED
var state: State = State.STOPPED
var _start_decided := false
var _key := ""
var _token := ""
## When the radio goes off, the last session that was on: what waits is sent under it, or held for the next session that is on.
## It is kept through the off retry; the last session that was on is also saved with the events
## (event_log.set_drain), so after a relaunch what waits still goes under it. Only a session that is
## on, the radio refusing it, or nothing left to send ends it.
var _drain_token := ""
## The batch on its way went under this session (the current one or the drain).
var _events_sent_token := ""
## The radio refused the session's token (a 401): nothing more is sent under it before the renewal.
var _token_refused := false
var _session_expires_ms := 0
## When the current session really ends (server ms), as it said: _session_expires_ms may be moved
## earlier to bring a renewal forward.
var _token_expires_ms := 0
var settings: Dictionary = settings_defaults(null)
var stations: Array = []
var playlists: Array = []
var shows: Array = []
var is_test := false
var _retry_at := 0.0
var _session_call = null
## Bumped on every start() and every queue call: an answer parsed for an earlier one is dropped.
var _generation := 0
var _queue_generation := 0
## The queue generation whose answer is being read off the main thread: until it is applied or
## refused, that call is still in flight, and the same change is never asked for again.
var _queue_parsing_gen := -1
var _queue_parsing_at := 0.0
var _session_parsing_at := 0.0
## Set by on_quit: answers that arrive while the game closes change nothing.
var _closing := false
var _pending_at := 0.0
## The shuffle choice remembered when the listener tapped away from what plays, put back by a tap back before the
## change goes ahead (null: no tap away waits). Kept in memory only.
var _shuffle_before_away = null
## A tap since what plays was left recorded station_changed: a change dropped then records one back.
var _away_recorded := false
## A change's queue that landed during an ad, held aside until the ad ends ({queue, marks}; null: none).
var _held_change = null
var _renewing := false
## A failed session start is told to the game once, until a session starts again.
var _session_error_sent := false
var _internal_error_sent := false
## Errors for the game, sent at the end of the tick once the radio's own state is settled, so a game
## that stops the radio from its handler never cuts into the add-on's work. Before the state.
var _errors_due: PackedStringArray = []
var _renewal_delayed := false

var queue = null
var _valid_until_ms := 0
var next_index := 0
## What the queue plays now ("" before the first queue).
var programme := ""
var _queue_call = null
var _queue_mode: Mode = Mode.REFRESH
## Being tuned in.
var pending := ""
## Lined up to start when the song ends.
var waiting := ""
var _waiting_queue = null
var _queue_retry_at := 0.0
var _queue_refresh_done := false
## The valid_until a refresh was asked for a minute ahead of, so it is asked once.
var _early_refresh_for := 0
var _off_by_switch := false
var _passed_slots: Array = []
## Songs and mix parts started from the last queue of each playlist, show or station, by its ID.
var _played := {}
var _played_at_request := 0
## Whether the queue request whose answer is awaited carried a resume value (a station's then carries on by its
## count, as a playlist's does).
var _resumed_at_request := false
## While a session's own queue is taken: the station whose kept resume value and count that queue (asked for without
## them, since a session can't carry them) must not replace. One refresh then sends them.
var _held_resume_for := ""
## The kept value each station's refresh after a session last sent, by programme, this run.
var _followed_up := {}
## Sessions since a song last started (or the listener last tapped) that a playlist's or show's queue 401 started,
## or that came with a token already due. One is allowed; a second stops asking until a song starts or the listener
## taps, so a playlist or show refill never sets off session after session.
var _due_sessions := 0
## The guard held a playlist's or show's refused request: once nothing is left to start, the next refill after its
## wait may renew once more, so a playlist or show whose songs ran out is never left silent for good.
var _due_held := false
## The tracks a session's own held queue of a station started, since it was taken.
var _held_started: Array = []
## Songs heard since the last ad slot: a song counts once it has played 30 seconds or to its end.
var songs_since_ad := 0
## The song playing that hasn't counted yet toward songs_since_ad (heard less than 30 s), or null.
var _uncounted = null
## An empty slot passed over in the look ahead while `_uncounted` played: that song belongs before
## it, so once heard it counts into the rhythm the slot keeps (given back if it is never reached).
var _uncounted_before = null
## The DJ mix track the last part started plays (track ID and track-list entry), or "": a part that
## carries on the same track is the same song, and doesn't count again toward the songs since an ad.
var _last_mix_track := ""
## The ad rhythm came from the last run of this game (kept per game, as the radio keeps its own count
## for a day), so the first session sends it: a relaunch never puts the next ad off.
var _rhythm_restored := false
var _kept_rhythm := ""
var _kept_rhythm_at := -INF
var _songs_started := 0
var _songs_started_at_request := 0
## Ad slots reached so far, and at the last queue request, so an answer knows
## whether a slot was reached while it was on its way.
var _slots_reached := 0
## An ad slot was reached since the radio started, so the songs since it are known.
var _slot_passed := false
var _slots_reached_at_request := 0
## A filled ad slot was the last thing reached, with no song started since: a new queue's own
## first slot then goes behind its first song, whatever path adopts it.
var _slot_is_last := false
var _ever_started := false
var _last_network := Host.NET_WIFI

var current = null
var _outgoing = null
var _current_fade := 1.0
var _current_fade_rate := 0.0
var _outgoing_fade := 0.0
var _outgoing_fade_rate := 0.0
var next_item = null
var _ident = null
var _ident_round := 0
var _ad_run = null
var _ad_run_index := -1
## The last item started was a sponsor's ident: never two in a row.
var _last_was_ident := false
## Nothing has started yet: an ident due before the first song waits for that song to be ready.
var _nothing_started := true
var _fetch_retry_at := 0.0

var _game_paused := false
var _held := false
var _held_at_start := false
var _lowered := false
var duck := 1.0
## The ring's own dip in the music while its light is on its way, against 1; never over an ad or an ident.
var _dip := 1.0
var _dip_to := 1.0
var _dip_rate := 0.0
## The song tuned away from by the ring: it plays on until the new source's first song can be heard.
var _under = null
## A change asked for by the ring: nothing new is heard before its light has landed. -1: not the ring's.
var _land_at := -1.0
## The skips an hour that what was tuned to or lined up allows, from its first song on. -1: nothing waits.
var _skips_from_start := -1
var _waiting_skips := -1
var _last_input := 0.0
var _silent_since := -1.0
## When the radio last went quiet for downloads (_quiet_for_downloads), or -1.
var _quiet_since := -1.0
var _silence_reason := ""
var audible := false
var idle := false
var _last_tick := -1.0
var _next_events_at := 0.0
## After a sleep: nothing new starts until a renewed session and a fresh queue are applied.
var _resync := false
## The programme playing when the last session request went out.
var _session_asked_for := ""
## Sleeps seen so far. Each session and queue request keeps the count and both clocks from when
## it went out (_ask_mark); an answer to a request from before a sleep is never applied.
var _sleeps := 0
## The renewal asked for after a sleep is on its way.
var _resync_asked := false
## After a sleep: the renewal was applied; a fresh song list is what is left.
var _resync_renewed := false
## The last request sent songs_since_ad 2: the expired slot waiting next is left out of its answer.
var _drop_due_slot := false
## The marks of the session request on its way (see _request_marks).
var _session_marks := {}
## When the cache began to open, or -1 when it isn't opening.
var _cache_opening_since := -1.0
## The next send carries on with what was left of the last one: not a timed send.
var _events_more := false
## The send on its way carries only a song's progress.
var _events_alone := false
var _next_persist_at := 0.0
var _events_call = null
## What the player shows for the item playing, or null. Keys: is_ad, is_ident, track_id,
## item_key, title, artist, station_id, station_name, sponsor_name, advertiser, ad_link, links,
## cover, share_url, duration_seconds; ad_ref for an ad (_ad_ref_of); and drawn (true) for a song drawn
## after a silent skip that hasn't started yet.
var now_playing = null
## The song drawn after a silent skip, until a song really starts.
var _drawn = null
## The last song started, which the player still shows once it has ended (while the next one loads, or drawn
## again after a kids cut): the heart likes that song.
var _last_song = null
## The last song started, while nothing has come between it and the next song: an ad slot reached, a new programme,
## a stop or a switch-off lets it go. A next part that joins it still joins once it has ended and that part is
## still loading, so no ident goes between them.
var _last_started_song = null
## Until when no ident is fetched, after one whose file was missing or wouldn't decode (host time).
var _ident_retry_at := -INF
## Until when the queue waits after a failed request (host time).
var _queue_failed_until := -INF
## The skips left when the radio kept the order a tap asked for (-1: not resting).
var _shuffle_rested_at := -1
## The order a tap asked for, until the request carrying it is answered or fails (null: none).
var _shuffle_asked_for = null
## A tap made while a playlist played with a row lined up whose queue isn't held: the playlist playing is asked first, and the row right after that request lands; a playlist row in the new order, marked as the tap's too.
var _shuffle_row_owed := false
## The queue call on its way (or its answer being read) asks for a playlist (the radio may charge it a shuffle switch).
var _queue_call_playlist := false
## Playlist calls given up while on their way, kept only to count the switch their answer says was charged, as
## [call, game key tag]. Never cancelled past a cap: each ends within its own timeout, so the list stays bounded.
var _draining: Array = []
## Playlist answers given up while being read, as [generation, when, game key tag], counted the same way when they are.
var _draining_gens: Array = []
## The mark of a tap whose request a sleep cut off, for the resync's playlist request (null: none).
var _shuffle_carried = null
var _shuffle_carried_for := ""
## What the queue call on its way (or the answer being read) asks for.
var _queue_call_programme := ""
## How long an ident that couldn't be played waits before the sponsor's next one is tried.
const IDENT_RETRY_SECONDS := 30.0
## The one ask for a link code the player is waiting on: its answer callback, the call, when it
## was asked, and whether a renewal was started for it. Nothing of the code is kept past the answer.
var _link_done: Callable
var _link_call = null
var _link_asked_at := 0.0
var _link_renewed := false
## This install is linked to a Hub account in this game: the session said so, or the one ask after a
## return from the Hub did. Only the true or false; never stored, logged or sent, never in kids mode.
var _hub_linked := false
var _hub_ask_call = null

## The privacy signals the game gave (set_privacy), cleaned, or null. Held in memory for the ad ask
## only: never logged, saved or put in an event.
var _privacy = null
## A Shuffle tapped while a playlist's request was on its way: the choice it made, applied once that
## request has settled (asked for then if the playlist doesn't already play in it), or null.
var _shuffle_held = null
## The choice before the first tap held, which a request that fails puts back. Behind a tap's own request that
## failed, the choice that loss put back.
var _shuffle_held_before = null


func _init(http, audio, host, store, cache, base_url: String, sdk_version: String) -> void:
	_http = http
	_audio = audio
	_host = host
	_cache_door = cache
	_cache = null
	_base_url = base_url.trim_suffix("/")
	assert(_base_url.begins_with("https://") or _base_url.begins_with("http://127.0.0.1") or _base_url.begins_with("http://localhost"))
	_sdk_version = sdk_version
	saved = StateKeeper.new(store, host)
	event_log = EventLog.new(store, host)
	_last_input = host.now


# ---- what the player and the tests read ----

## The session says kids mode. Once a session says so it stays on for the run.
func kids_mode() -> bool:
	return _kids_latched or bool(settings.kids_mode)


func is_muted() -> bool:
	return saved.state.muted


## Held by the player's pause button, or waiting to be started.
func is_held() -> bool:
	return _held


func game_paused() -> bool:
	return _game_paused


## The play/pause button shows play while the player holds it or the game holds the radio.
func shows_play() -> bool:
	return _held or _game_holds() or _host.audio_focus == Host.FOCUS_LOST


## The game holds the radio with its pause, and with its mute (the radio's mute,
## the game's master bus, or the radio's bus at zero): nothing sounds.
func _game_holds() -> bool:
	return _game_paused or saved.state.muted or _host.game_muted


## The player is drawn.
func visible() -> bool:
	return (phase == Phase.RUNNING or (phase == Phase.RETRYING and not _token.is_empty())) and not _offline_and_quiet()


func _offline_and_quiet() -> bool:
	return _host.network == Host.NET_NONE and current == null and _ad_run == null


## The station whose queue plays, or "".
func station_id() -> String:
	return Programme.id_of(programme) if Programme.kind_of(programme) == Programme.STATION else ""


## The row drawn active.
func active() -> String:
	if not pending.is_empty():
		return pending
	if not waiting.is_empty():
		return waiting
	return programme


## What the song playing came from, while it finishes.
func playing_from() -> String:
	if current == null or current.kind != PlayItem.Kind.SONG:
		return ""
	if not current.station_id.is_empty():
		return Programme.station(current.station_id)
	if not current.playlist_id.is_empty():
		return Programme.playlist(current.playlist_id)
	return Programme.show(current.show_id) if not current.show_id.is_empty() else ""


## The shuffle state drawn: on a playlist, what its queue says it plays (a switch shows once an answer confirms it, and a
## switch the radio kept back shows as kept); elsewhere the choice remembered for the next playlist.
func shuffle() -> bool:
	# While a station or show is being tuned to, the choice remembered for the next playlist is
	# drawn, so a tap then shows at once and a second tap acts.
	if not String(pending).is_empty() and Programme.kind_of(pending) != Programme.PLAYLIST:
		return saved.state.shuffle
	if Programme.kind_of(programme) == Programme.PLAYLIST and queue != null and Programme.of_queue(queue) == programme:
		return bool(queue.get("shuffle", false))
	return saved.state.shuffle


## Shuffle can be switched now: a switch spends one of the hour's skips, so with none left it can't, as skip can't.
## Nor after the radio kept the order, until a skip frees up or a new session starts.
func can_shuffle() -> bool:
	return phase == Phase.RUNNING and clock.synced and not _resync and skips_left() > 0 and not _shuffle_resting() \
		and not _shuffle_waiting() and not _session_busy()


## While a playlist plays (or is being tuned to), Shuffle waits out the queue's retry wait after a failed
## request, dimmed and inert as skip is with none left, and comes back when the wait ends.
func _shuffle_waiting() -> bool:
	if _host.now >= _queue_failed_until:
		return false
	var p: String = programme if String(pending).is_empty() else pending
	return Programme.kind_of(p) == Programme.PLAYLIST


## A queue request failed: the next try waits, and Shuffle on a playlist with it.
func _queue_failed() -> void:
	_queue_retry_at = _host.now + _queue_backoff.fail()
	_queue_failed_until = _queue_retry_at


## The radio kept the order a tap asked to switch (it had no skip left for it, by its
## own count). Shuffle rests, dimmed and inert, until one of the player's own skips frees up (more left than at the refusal)
## or a new session starts, so a tap never sends request after request.
func _shuffle_resting() -> bool:
	if _shuffle_rested_at < 0:
		return false
	if skips_left() > _shuffle_rested_at:
		_shuffle_rested_at = -1
	return _shuffle_rested_at >= 0


func likes() -> Array:
	return saved.likes


func valid_until_ms() -> int:
	return _valid_until_ms


func ad_playing() -> bool:
	return _ad_run != null or (current != null and current.kind == PlayItem.Kind.AD)


func first_byte_timeout_ms() -> int:
	return settings.first_byte_timeout_ms


func ad_fill_timeout_ms() -> int:
	return settings.ad_fill_timeout_ms


func _is_silenced() -> bool:
	return not _silence_reason.is_empty()


func _game_pause_holds_downloads() -> bool:
	return _game_paused and _ever_started


## The radio is quiet, so nothing downloads: muted, in the background, at zero volume, idle,
## or paused by the listener or the game once it has played. A radio held before its first song
## still gets that song ready: it hasn't gone quiet, it hasn't started.
func _quiet_for_downloads() -> bool:
	return _is_silenced() or idle or ((_game_paused or _held) and (_ever_started or current != null))


## Nothing downloads while nobody can hear the radio.
func may_download() -> bool:
	return not _quiet_for_downloads() and _host.network != Host.NET_NONE


## Covers are small and drawn even while nothing sounds; they need
## only the network and a running radio.
func may_fetch_covers() -> bool:
	return phase == Phase.RUNNING and _host.network != Host.NET_NONE


func server_now_ms() -> int:
	return clock.now_ms(_host.now)


## Whether an ad slot under way may start its ad now. While the radio resyncs after a sleep it
## waits (AD_WAIT). Once the song list the slot came from has passed its valid_until it can't play
## (AD_EXPIRED), as nothing else from that list may start. Otherwise it goes (AD_GO).
enum AdStart { AD_GO, AD_WAIT, AD_EXPIRED }


func ad_may_start(list_until_ms: int) -> AdStart:
	if _resync:
		return AdStart.AD_WAIT
	if list_until_ms > 0 and clock.now_ms(_host.now) >= list_until_ms:
		return AdStart.AD_EXPIRED
	return AdStart.AD_GO


## When the song list playing now stops being valid (server ms), for a slot reached from it.
func list_valid_until_ms() -> int:
	return _valid_until_ms if queue != null else 0


func install_id() -> String:
	return saved.install_id()


func http():
	return _http


func host():
	return _host


func base_url() -> String:
	return _base_url


func token() -> String:
	return _token


func network_up() -> bool:
	return _host.network != Host.NET_NONE


func cache():
	return _cache


## With no session, nothing of the cache is open.
func _close_cache() -> void:
	_cache = null
	_cache_opening_since = -1.0
	if _cache_door != null:
		_cache_door.close()


## The cache this session opened, on the main thread.
func _on_cache_open(c) -> void:
	_cache_opening_since = -1.0
	if phase == Phase.STOPPED or phase == Phase.OFF or _closing:
		return
	_cache = c
	if _cache != null:
		_cache.shift_clock(_cache_shift_pending)
		_cache_shift_pending = 0
		_prepare_cache()
		# Takedowns that came while it was opening are deleted now.
		if not _removed.is_empty():
			_cache.remove(_removed.keys())


func _prepare_cache() -> void:
	_cache.days = int(settings.cache_days)
	_cache.now_ms = clock.now_ms(_host.now)
	_cache.prune(clock.now_ms(_host.now), int(settings.cache_days))


## The sponsor of a station for this player, or null. None in a kids-mode game.
func sponsor_of(sid: String):
	if kids_mode() or sid.is_empty():
		return null
	if queue != null and Programme.kind_of(programme) == Programme.STATION and queue.station_id == sid and _has_sponsor(queue.sponsor):
		return queue.sponsor
	for s in stations:
		if s.id == sid and _has_sponsor(s.sponsor):
			return s.sponsor
	return null


## The sponsor of a station, or of the show being played, whose queue names it: a show's sponsor works as a
## station's, for its badge. None in a kids-mode game.
func sponsor_of_item(sid: String, show: String):
	if not sid.is_empty():
		return sponsor_of(sid)
	if kids_mode() or show.is_empty() or queue == null or Programme.kind_of(programme) != Programme.SHOW:
		return null
	if String(queue.get("show_id", "")) == show and _has_sponsor(queue.sponsor):
		return queue.sponsor
	return null


## The show whose queue plays, or "".
func show_id() -> String:
	return Programme.id_of(programme) if Programme.kind_of(programme) == Programme.SHOW else ""


func station_name(sid: String) -> String:
	if sid.is_empty():
		return ""
	var sponsor = sponsor_of(sid)
	if sponsor != null and not String(sponsor.display_name).is_empty():
		return sponsor.display_name
	for s in stations:
		if s.id == sid:
			return s.name
	return ""


# ---- the game's calls ----

func start(key: String) -> void:
	key = key.strip_edges()
	# A key too short to be one is told as invalid_key and never sent.
	if key.length() < 16:
		error.emit("invalid_key") # the game's own call: told at once
		return
	if phase != Phase.STOPPED and _key == key:
		return
	if phase != Phase.STOPPED:
		stop()
	_key = key
	event_log.set_key(key) # Events go only under the key they were made under
	# A session left from a run that went off with plays waiting: they still go under it.
	_drain_token = event_log.drain_token()
	saved.set_key(key) # What belongs to a game is kept per game key
	saved.install_id() # Made once and kept
	_send_open_song()
	_host.reclaim_audio() # a new start takes the sound back, whoever had it before
	_last_input = _host.now
	_held = false
	_held_at_start = false
	_start_decided = false
	_kids_latched = false
	_ever_started = false
	_nothing_started = true # a new session places its first ident as any other
	_last_was_ident = false
	# Each start tells its errors afresh.
	_session_error_sent = false
	_internal_error_sent = false
	_played.clear()
	_followed_up.clear()
	_due_sessions = 0
	_due_held = false
	songs_since_ad = 0
	_slot_passed = false # no slot reached yet in this run (its first is held like any other)
	_slot_is_last = false
	_last_mix_track = ""
	_uncounted = null
	_uncounted_before = null
	_rhythm_restored = false
	_kept_rhythm = ""
	_kept_rhythm_at = -INF
	_restore_rhythm()
	_generation += 1
	_queue_failed_until = -INF # no earlier run's failed request holds Shuffle back
	_start_session(false)


func stop() -> void:
	if phase == Phase.STOPPED:
		return
	_host.release_audio()
	_stop_current("exit")
	_release_outgoing()
	_release_next()
	_cancel_ad_run()
	_release_ident()
	if _session_call != null:
		_session_call.cancel()
	_session_call = null
	# A playlist call on its way is let land as _go_off does: the radio has likely served and charged it, and its charge
	# is counted into its own game key's skips, kept across stop() and start() (dropped only when another key started).
	if _queue_call != null or _queue_busy():
		_cancel_queue_call()
	_queue_call = null
	_shuffle_carried = null
	_drop_link()
	_drop_hub_ask()
	_hub_linked = false
	_shuffle_asked_for = null
	_shuffle_row_owed = false
	_queue_failed_until = -INF # a failed request's wait is this run's; the next session's queue is its own answer
	# Nothing of this session is carried into the next start, as _go_off.
	_resync = false
	_resync_asked = false
	_resync_renewed = false
	pending = ""
	_shuffle_before_away = null
	_shuffle_held = null
	_shuffle_held_before = null
	_away_recorded = false
	_held_change = null
	waiting = ""
	_waiting_queue = null
	_forget_ring_change()
	_passed_slots.clear()
	flush_events(false, false)
	event_log.persist()
	phase = Phase.STOPPED
	_token = ""
	_drain_token = ""
	_token_refused = false
	_close_cache()
	queue = null
	now_playing = null
	_drawn = null
	_last_song = null
	_last_started_song = null
	_ident_retry_at = -INF # a stopped or switched-off radio starts its idents fresh
	_set_state(State.STOPPED)
	now_playing_changed.emit(null)
	session_changed.emit()


## Lower the radio, for dialogue and for the game's pause screen.
func lower() -> void:
	_lowered = true


## Back to the normal volume.
func restore() -> void:
	_lowered = false


## Pause the radio, for a cutscene or anything else with sound of its own.
func pause() -> void:
	_game_paused = true


## Carry on after pause(). Also starts a radio waiting to be started.
func resume() -> void:
	_game_paused = false
	_host.reclaim_audio()
	if _held_at_start:
		_held = false
		_held_at_start = false
	_last_input = _host.now


## The player's play/pause button holds the song where it is. While the game holds the
## radio, a press only ever clears the player's own hold, never sets it, and never ends the game's pause.
func toggle_play() -> void:
	_last_input = _host.now
	# After another app took the sound for good the player sees play: a press takes it back.
	if _host.audio_focus == Host.FOCUS_LOST and not _game_holds():
		_host.reclaim_audio()
		_held = false
		_held_at_start = false
		return
	_held = false if _game_holds() else not _held
	_held_at_start = false


## Skips the player has left this hour, counted against the clock the radio has confirmed: a wall-clock step it hasn't
## (a sleep, or the device's clock set forward) frees no skip until its next answer says which it was.
func skips_left() -> int:
	var limit := maxi(0, int(settings.skips_per_hour))
	return maxi(0, limit - saved.skips_in_last_hour(clock.age_now_ms(_host.now)))


## The skip button works now: a song plays, it isn't an ad, and a skip is left.
func can_skip() -> bool:
	# After a jump of the device's clock nothing is skipped until the server's time is back: the
	# hourly count is kept on the server's clock, which the jump moved on.
	return phase == Phase.RUNNING and current != null and current.kind == PlayItem.Kind.SONG \
		and _ad_run == null and clock.synced and not _resync and skips_left() > 0


## Skips forward to the next item in the queue. The next item may be an ad slot: a skip
## never avoids an ad. There is no way back, no seek and no choosing a song.
func skip() -> bool:
	_last_input = _host.now
	if not can_skip():
		return false
	var item = current
	var played_ms := int(item.playback.position() * 1000) if item.playback != null else 0
	var e := _event("skip")
	item.describe(e)
	e.track_id = item.song.track_id
	e.played_ms = played_ms
	item.describe_mix(e)
	event_log.add(e)
	saved.add_skip(clock.now_ms(_host.now), clock.age_now_ms(_host.now))
	if audible:
		_fade_out_current(SKIP_FADE_SECONDS)
	else:
		# Paused or muted, the skipped song is let go at once,
		# so none of its fade is heard when sound returns, and the next song is drawn now.
		current = null
		_release_outgoing()
		item.release()
		_draw_upcoming(item.station_id)
	return true


## While silent after a skip, the player shows the song that plays next: the
## first song of a row waiting in Add to Queue when no ad slot comes first,
## otherwise the next song of the queue. It is drawn, not started: the game's
## song_changed waits for its real start, and the heart likes it.
func _draw_upcoming(station_id: String) -> void:
	var drawn = null
	if _waiting_queue != null and _next_slot() == null:
		for it in _waiting_queue.get("items", []):
			if it != null and it.type == "song" and it.song != null and not _removed.has(it.song.track_id):
				drawn = PlayItem.new()
				drawn.kind = PlayItem.Kind.SONG
				drawn.song = it.song
				var k := String(_waiting_queue.get("kind", ""))
				drawn.station_id = String(_waiting_queue.get("station_id", "")) if k == "station" else ""
				drawn.playlist_id = String(_waiting_queue.get("playlist_id", "")) if k == "playlist" else ""
				drawn.show_id = String(_waiting_queue.get("show_id", "")) if k == "show" else ""
				break
	if drawn == null:
		if next_item != null and next_item.kind == PlayItem.Kind.SONG:
			drawn = next_item
		else:
			var song = upcoming_song()
			if song == null:
				return
			drawn = _new_song_item(song, -1)
	var song: Dictionary = drawn.song
	if not drawn.station_id.is_empty():
		station_id = drawn.station_id
	var sponsor = sponsor_of_item(station_id, drawn.show_id)
	var np := {
		"is_ad": false, "is_ident": false, "track_id": song.track_id, "item_key": PlayItem.key_of(song), "title": song.get("title", ""),
		"artist": song.get("artist", ""), "station_id": station_id, "show_id": drawn.show_id, "station_name": station_name(station_id),
		"sponsor_name": sponsor.name if sponsor != null else "", "advertiser": "", "ad_link": "",
		"links": null if kids_mode() else _safe_links(song.get("links")), "cover": song.get("cover"),
		"share_url": "", "duration_seconds": float(song.get("duration_ms", 0)) / 1000.0, "started_at": _host.now,
		"drawn": true,
	}
	var share: String = song.get("share_url", "")
	np.share_url = share if not kids_mode() and UrlCheck.is_plain_https(share) else ""
	_drawn = drawn
	# The song drawn now is the one the heart likes once nothing plays (an ad after it, cut by kids mode).
	_last_song = drawn
	now_playing = np
	now_playing_changed.emit(np)


## Random order for playlists, remembered. On a playlist the radio is asked at once for its queue in that order: the song
## playing plays on and the new order follows it, and the button changes when the answer confirms it. Elsewhere the
## choice is kept for the next playlist, whose queue decides. With no skip left, nothing happens.
func set_shuffle(on: bool) -> void:
	_last_input = _host.now
	if not can_shuffle() or shuffle() == on:
		return
	# Already asked for, its answer not in yet (a second tap while the button waits): nothing more to ask.
	if saved.state.shuffle == on:
		return
	# A playlist's request is on its way (a tap's, a tune's, a row's or a refill; off a playlist the button shows the
	# choice at once, so taps pass the checks above). The radio serves and charges every request it gets, so no tap
	# cancels one: its answer is read and its charged switch counted. The tap applies to what that request waits for
	# (the change waiting, or the playlist playing): the choice is taken now, and once the request has settled it is
	# asked for if that playlist doesn't already play in it (_apply_held_shuffle).
	if _shuffle_asked_for != null or (_queue_busy() and _queue_call_playlist):
		if _shuffle_held == null:
			_shuffle_held_before = saved.state.shuffle
		saved.state.shuffle = on
		saved.save_state()
		_shuffle_held = on
		return
	saved.state.shuffle = on
	saved.save_state()
	# A playlist being tuned to, or lined up with Add to Queue, was asked for in the old order: it is asked for again in
	# the new one, so its answer doesn't put the old order back.
	if not String(pending).is_empty():
		if Programme.kind_of(pending) == Programme.PLAYLIST:
			_ask_shuffle(pending, Mode.CHANGE, on)
		return
	var row_is_playlist: bool = not waiting.is_empty() and Programme.kind_of(waiting) == Programme.PLAYLIST
	# A playlist lined up was fetched in the old order: its held queue is dropped, so the queue fetched before the tap
	# never decides.
	if row_is_playlist:
		_waiting_queue = null
	if Programme.kind_of(programme) != Programme.PLAYLIST:
		if row_is_playlist:
			_ask_shuffle(waiting, Mode.DEFERRED, on)
		return
	# A playlist plays: it is always asked for, whatever is lined up, so the button follows its answer and
	# cancelling the row later leaves nothing unasked. A refill or a row's request already on its way is asked again
	# afterwards; a playlist lined up is asked in the new order once this one lands.
	if _queue_busy():
		_cancel_queue_call()
		_queue_call = null
	_ask_shuffle(programme, Mode.REFRESH, on)
	# The row lined up whose queue isn't held (a playlist's, or one whose request this replaced) is asked right after.
	_shuffle_row_owed = not waiting.is_empty() and _waiting_queue == null and _queue_call != null


## A Shuffle tapped while a playlist's request was on its way, now that the request has settled. On the playlist
## waited for (the change waiting, or the playlist playing) it is asked for, as the tap's, unless that playlist
## already plays (or its queue held aside comes) in the order chosen. Behind a request that failed it can't be asked:
## it goes back, so nothing switches later without a new tap. Off a playlist it stays the choice for the next one.
func _apply_held_shuffle() -> void:
	var on := bool(_shuffle_held)
	var before := bool(_shuffle_held_before)
	_shuffle_held = null
	_shuffle_held_before = null
	if _host.now < _queue_failed_until:
		# Back to the choice before the first tap held (or the one a lost tap's request put back), whatever taps came
		# after it.
		saved.state.shuffle = before
		saved.save_state()
		_choice_follows_playing()
		return
	if not String(pending).is_empty() and Programme.kind_of(pending) == Programme.PLAYLIST and _held_change != null:
		if bool(_held_change.queue.get("shuffle", false)) == on:
			saved.state.shuffle = on
			saved.save_state()
			return
		_held_change = null # its queue came in the order before the tap: asked again in the new one
	# The tap as it would have been taken with nothing on its way: from the choice before it, so the playlist waited
	# for (the change, the one playing) or the one lined up is asked for in the new order where it doesn't already
	# play in it.
	saved.state.shuffle = before
	if shuffle() == on:
		saved.state.shuffle = on
		saved.save_state()
		return
	# The order shown differs from the tap's: asked for from the other choice, so set_shuffle doesn't take it as asked.
	saved.state.shuffle = not on
	set_shuffle(on)
	if saved.state.shuffle != on:
		# It couldn't be asked (no skip left): the choice stays as it was, following what plays.
		saved.state.shuffle = before
		saved.save_state()
		_choice_follows_playing()


## A playlist's queue asked for with a tap's switch, marked so its answer or failure settles the tap.
func _ask_shuffle(p: String, mode: Mode, on: bool) -> void:
	_request_queue(p, mode)
	# Marked after asking: a request it replaced is cancelled, and a cancelled request settles no tap.
	if _queue_call != null:
		_shuffle_asked_for = on


## A playlist answer. A switch the radio says it charged (switch_charged) is one of the hour's skips; the player
## never compares orders itself. The answer to the request carrying a tap: the radio kept the order instead, so Shuffle rests; either way
## the tap is answered.
func _take_shuffle_answer(plays: bool, charged: bool, sent, answered_at := "", ask := {}) -> void:
	if charged:
		_count_charge(answered_at, ask)
	if _shuffle_asked_for != null and sent != null and sent == _shuffle_asked_for:
		if plays != bool(sent):
			_shuffle_rested_at = skips_left()
		_shuffle_asked_for = null
	saved.save_state()


## The request carrying a tap's switch failed (no network, a timeout, a refusal, an unreadable
## or unusable answer, one dropped after a sleep). The remembered choice goes back to the order playing: a
## playlist's own order when one plays, else the order before the tap. So the next tap asks again and no later refill
## switches without a tap. A playlist lined up behind it is then asked in that order as a plain refill, not as the tap's.
func _shuffle_ask_lost(sent) -> void:
	if _shuffle_asked_for == null or sent == null or sent != _shuffle_asked_for:
		return
	saved.state.shuffle = not bool(_shuffle_asked_for)
	_shuffle_asked_for = null
	_shuffle_row_owed = false
	saved.save_state()
	# A lined-up playlist's request failing after the playlist playing confirmed the switch keeps that switch.
	_choice_follows_playing()
	# A tap held behind this one never reached the radio either: the choice before it is now the one put back, so
	# that request's failure leaves the choice there, and nothing later asks for the lost order.
	if _shuffle_held != null:
		_shuffle_held_before = saved.state.shuffle


## A change on its way was given up and a playlist plays on: a tap made meanwhile (on the choice
## remembered for the next playlist) never reached the radio, so the choice goes back to the order
## playing and no later refill switches without a tap.
func _choice_follows_playing() -> void:
	if Programme.kind_of(programme) != Programme.PLAYLIST or queue == null or Programme.of_queue(queue) != programme:
		return
	var plays := bool(queue.get("shuffle", false))
	if saved.state.shuffle != plays:
		saved.state.shuffle = plays
		saved.save_state()


static func _same_sponsorship(a, b) -> bool:
	var ha: bool = a is Dictionary and not String(a.get("sponsor_id", "")).is_empty()
	var hb: bool = b is Dictionary and not String(b.get("sponsor_id", "")).is_empty()
	if not ha or not hb:
		return ha == hb
	return String(a.sponsor_id) == String(b.sponsor_id) and String(a.get("sponsorship_id", "")) == String(b.get("sponsorship_id", ""))


## The current song's share link, with a share event; "" when there is none or in kids mode.
func share() -> String:
	_last_input = _host.now
	if not share_available():
		return ""
	var it = _song_shown()
	var url: String = it.song.get("share_url", "")
	var e := _event("share")
	it.describe(e)
	it.describe_mix(e)
	e.track_id = it.song.track_id
	event_log.add(e)
	return url


## Whether Share has a link to give now: a song is shown (playing, or drawn waiting: a radio that
## starts quiet shows its first song paused, and a silent skip draws the next), not an ad or an
## ident, it has a share link, and the game isn't a kids game. Otherwise Share is drawn dimmed and
## does nothing.
func share_available() -> bool:
	if kids_mode() or _ad_run != null:
		return false
	var it = _song_shown()
	return it != null and UrlCheck.is_plain_https(String(it.song.get("share_url", "")))


## The song the player shows, as the heart takes it: the one playing, or the one drawn waiting (after
## a silent skip, or a radio that starts quiet holding its first song). null for an ad, an ident or
## nothing.
func _song_shown():
	var it = current if current != null else _drawn
	if it == null and is_held() and next_item != null and next_item.kind == PlayItem.Kind.SONG:
		it = next_item
	if it == null or it.kind != PlayItem.Kind.SONG or it.song == null:
		return null
	return it


## An ad as "About this ad" asks about and reports it: slot_id, source, ad_id, partner_ad_id, advertiser,
## station_id (only when a station's queue played it) and about, the radio's lines in its order (an unknown
## kind shown by its text, an empty text left out), or null when the ad came with none.
static func _ad_ref_of(ad_item) -> Dictionary:
	var ad: Dictionary = ad_item.ad if typeof(ad_item.ad) == TYPE_DICTIONARY else {}
	var partner := ""
	var tracking = ad.get("tracking")
	if typeof(tracking) == TYPE_DICTIONARY:
		partner = String(tracking.get("partner_ad_id", ""))
	var about = null
	var a = ad.get("about")
	if typeof(a) == TYPE_DICTIONARY and typeof(a.get("facts")) == TYPE_ARRAY:
		about = []
		for f in a.facts:
			var text := String(f.get("text", "")).strip_edges() if typeof(f) == TYPE_DICTIONARY else ""
			if not text.is_empty():
				about.append(text)
	var on_station: bool = ad_item.playlist_id.is_empty() and ad_item.show_id.is_empty()
	return {"slot_id": String(ad_item.ad_slot_id), "source": String(ad_item.ad_source), "ad_id": String(ad.get("ad_id", "")),
		"partner_ad_id": partner, "advertiser": String(ad.get("advertiser", "")),
		"station_id": String(ad_item.station_id) if on_station else "", "about": about}


## Reports an ad for a reason (an AD_REPORT_REASON code), on this session: done(ReportAnswer), once. It never
## touches the ad's audio, fires no tracking address and sends no event, and nothing about it is logged or kept.
func report_ad(ref: Dictionary, reason: String, done: Callable) -> void:
	if not ApiTypes.AD_REPORT_REASON.has(reason) or String(ref.get("slot_id", "")).is_empty():
		done.call(ReportAnswer.REFUSED)
		return
	if _token.is_empty() or phase != Phase.RUNNING or not network_up() or _closing:
		done.call(ReportAnswer.OFFLINE)
		return
	var fields := {"session_token": _token, "ad_slot_id": ref.get("slot_id", ""), "source": ref.get("source", ""), "reason": reason}
	for k in ["ad_id", "partner_ad_id", "advertiser", "station_id"]:
		if not String(ref.get(k, "")).is_empty():
			fields[k] = ref[k]
	var body := JSON.stringify(ApiTypes.write("AdReportRequest", fields))
	_http.post_json(_base_url + "/v1/ads/reports", body, REPORT_TIMEOUT_MS, func(r): done.call(report_answer(r)))


## A report's answer: taken, or that slot reported already, is sent; a 429 is too many; no answer is the
## connection; anything else is refused.
static func report_answer(r: Dictionary) -> int:
	if r.cancelled or r.network_error or r.no_first_byte or int(r.status) <= 0:
		return ReportAnswer.OFFLINE
	if Http.ok(r):
		return ReportAnswer.SENT
	if int(r.status) == 409 and _error_code(r) == "already_reported":
		return ReportAnswer.SENT
	if int(r.status) == 429:
		return ReportAnswer.TOO_MANY
	return ReportAnswer.REFUSED


## The ad's link was opened.
func ad_link_opened() -> void:
	_last_input = _host.now
	if current == null or current.kind != PlayItem.Kind.AD:
		return
	var e := _event("ad_clicked")
	current.describe(e)
	e.ad_slot_id = current.ad_slot_id
	e.ad_source = current.ad_source
	e.ad_id = current.ad.get("ad_id", "")
	event_log.add(e)
	track_ad(current, "click")


## Mute is remembered between runs.
func set_muted(muted: bool) -> void:
	if saved.state.muted == muted:
		return
	saved.state.muted = muted
	saved.save_state()
	if phase != Phase.STOPPED and clock.synced:
		var e := _event("mute" if muted else "unmute")
		e.station_id = station_id()
		event_log.add(e)


## The player did something.
func report_input() -> void:
	_last_input = _host.now


## The player picked a station, playlist or show: it starts at once. `landing` (the ring's): the new source is heard no
## sooner than this many seconds from now, and the song playing plays on until it is.
func tune(p: String, landing := -1.0) -> void:
	if phase != Phase.RUNNING or p.is_empty():
		return
	_land_at = _host.now + landing if landing >= 0.0 else -1.0
	_last_input = _host.now
	_due_sessions = 0 # the listener's tap is a new ask
	_due_held = false
	_shuffle_carried = null # a new choice: a tap cut off by a sleep is not carried onto it
	_cancel_waiting()
	if p == programme:
		# Back to what is playing before the change went ahead: the whole change is undone. The change
		# on its way is dropped; what plays (a song or an ad) plays on with its queue, and the shuffle choice is what it
		# was before the tap away: a Shuffle tapped while the other source waited belonged to it and goes with it.
		if not pending.is_empty():
			if _queue_call != null or _queue_busy():
				_cancel_queue_call()
			_queue_call = null
			_undo_change()
		return
	if not offers(p):
		return
	if p == pending and _held_change != null:
		return # its queue is here, held aside until the ad ends: nothing to ask again
	_held_change = null # another change: the one held aside is let go
	if pending.is_empty():
		_shuffle_before_away = saved.state.shuffle
		_away_recorded = false
	if p != pending and _station_tapped(p, programme if pending.is_empty() else pending):
		_away_recorded = true
	pending = p
	_pending_at = _host.now
	_request_queue(p, Mode.CHANGE)


## The change waiting is undone, by a tap back or because it was dropped (its source is no longer offered): what plays
## plays on with its queue, station_changed goes back to the station that plays on, as the events say what plays, and
## the shuffle choice is what it was before the tap away (a Shuffle tapped while the change waited goes with it).
## A dropped change records station_changed back only when a tap since the station was playing recorded one (A to
## station B to playlist P, P dropped, records A back): a playlist or show tapped alone, or the playlist or show a
## session start tunes in again, recorded nothing on the way out.
func _undo_change(dropped := false) -> void:
	if pending.is_empty():
		return
	if not dropped or _away_recorded:
		_station_tapped(programme, pending)
	pending = ""
	_away_recorded = false
	_held_change = null
	_shuffle_held = null # a Shuffle tapped while the change waited belonged to it
	_shuffle_held_before = null
	if _shuffle_before_away != null and saved.state.shuffle != bool(_shuffle_before_away):
		saved.state.shuffle = bool(_shuffle_before_away)
		saved.save_state()
	_shuffle_before_away = null
	_choice_follows_playing()


## A tap that changes the station asked for records station_changed at the tap, a tap back included, and says whether
## it did. station_changed names a station: a playlist or show is known from its songs' events.
func _station_tapped(to: String, from: String) -> bool:
	if Programme.kind_of(to) != Programme.STATION:
		return false
	var e := _event("station_changed")
	e.station_id = Programme.id_of(to)
	e.from_station_id = Programme.id_of(from) if Programme.kind_of(from) == Programme.STATION else ""
	event_log.add(e)
	return true


## Lines up a station, playlist or show to start when the current song ends.
func queue_next(p: String) -> void:
	if phase != Phase.RUNNING or p.is_empty() or not offers(p):
		return
	_last_input = _host.now
	if not pending.is_empty():
		return
	_due_sessions = 0 # the listener's tap is a new ask
	_due_held = false
	_cancel_waiting()
	if p == programme:
		return
	waiting = p
	# A tap's request for the playlist playing is on its way: it isn't replaced (its answer settles the tap); the row is
	# asked right after it lands.
	if _queue_busy() and _queue_mode == Mode.REFRESH and _shuffle_asked_for != null:
		_shuffle_row_owed = true
		return
	_request_queue(p, Mode.DEFERRED)


## Add to Queue tapped again before a row: nothing waits.
func cancel_queue_next() -> void:
	_last_input = _host.now
	_cancel_waiting()
	session_changed.emit()


func _cancel_waiting() -> void:
	if waiting.is_empty():
		return
	if _shuffle_carried_for == waiting:
		_shuffle_carried = null
	waiting = ""
	_waiting_queue = null
	_waiting_skips = -1
	_shuffle_row_owed = false
	if _queue_mode == Mode.DEFERRED and (_queue_call != null or _queue_busy()):
		_cancel_queue_call()
		_queue_call = null


## Like the song that is playing.
func like() -> bool:
	_last_input = _host.now
	# After a silent skip the heart likes the song drawn. A radio that starts quiet shows its first
	# song paused: the heart likes that song.
	var it = _song_shown()
	# With nothing playing, the song still shown (while the next loads, or drawn again after a kids cut). The player never asks under an ad's line or during an ident (like_tapped), and draws no
	# song from another programme (_after_kids_cut). Share keeps to _song_shown: it is dimmed between items.
	if it == null and current == null and _last_song != null and _last_song.song != null:
		it = _last_song
	if it == null:
		return false
	var song: Dictionary = it.song
	var e := _event("like")
	it.describe(e)
	it.describe_mix(e)
	e.track_id = song.track_id
	event_log.add(e)
	# A kids-mode game offers no streaming account, so no links are kept.
	var links = null if kids_mode() else _safe_links(song.get("links"))
	var cover: Variant = song.get("cover")
	var entry := {
		"track_id": song.track_id, "title": song.get("title", ""), "artist": song.get("artist", ""),
		"spotify": links.spotify if links != null else "", "apple_music": links.apple_music if links != null else "",
		"youtube": links.youtube if links != null else "",
		"cover_small": _first_https(cover.small) if typeof(cover) == TYPE_DICTIONARY else "",
		"cover_large": _first_https(cover.large) if typeof(cover) == TYPE_DICTIONARY else "",
		"liked_at": clock.now_iso(_host.now), "mix_entry": it.mix_entry(),
	}
	var added := saved.add_like(entry)
	liked.emit(entry)
	return added


func is_liked(item_key: String) -> bool:
	return not item_key.is_empty() and saved.has_like(item_key)


## The game is pausing or losing focus: send what we have.
func on_app_paused() -> void:
	_keep_rhythm(true)
	flush_events()
	# Saved now, before the open song below: the system may end the game at any moment from here,
	# and a recovered stop must never arrive without the start it ends.
	event_log.persist_now()
	_save_open_song()


## The game is back on screen: the song playing carries on, and will send its own end.
func on_app_resumed() -> void:
	if not saved.state.open_song.is_empty() or not saved.state.open_ad.is_empty():
		saved.state.open_song = {}
		saved.state.open_ad = {}
		saved.save_state()


## On a phone the system may end the game while it is in the background, and then nothing would
## ever say how much of the song playing was heard. So on going to the background the song's end is
## saved, as the song_stopped (reason background) that would end it, before this returns; the next
## start of this game sends it (_send_open_song). Coming back clears it, and any end the song does
## send clears it too. An ad playing is saved the same way, as the ad_failed that would end it if the
## system ends the game: its ad_started never stays without an end.
func _save_open_song() -> void:
	if not _host.mobile or phase != Phase.RUNNING or not clock.synced or _closing:
		return
	var item = current
	if item != null and item.kind == PlayItem.Kind.AD:
		saved.state.open_ad = EventLog.clean(_ad_event_of("ad_failed", item, "playback_failed"))
		saved.save_state(true)
		return
	if item == null or item.kind != PlayItem.Kind.SONG or item.playback == null:
		return
	var e := _event("song_stopped")
	item.describe(e)
	e.track_id = item.song.track_id
	item.describe_mix(e)
	e.played_ms = int(item.playback.position() * 1000)
	e.reason = "background"
	saved.state.open_song = EventLog.clean(e)
	saved.save_state(true)


## A song or an ad cut off when the system ended the game in the background: sent once, at this start.
func _send_open_song() -> void:
	var e: Dictionary = saved.state.open_song
	var ad: Dictionary = saved.state.open_ad
	if e.is_empty() and ad.is_empty():
		return
	# Cleared on the device first: a game ended again before the outbox is saved loses it rather
	# than sending it twice.
	saved.state.open_song = {}
	saved.state.open_ad = {}
	saved.save_state(true)
	for x in [e, ad]:
		if not x.is_empty():
			event_log.add(x.duplicate())
	event_log.persist_now()


## The game is closing: the last events go out, and what isn't sent is saved.
func on_quit() -> void:
	_closing = true
	_host.release_audio()
	if phase == Phase.STOPPED:
		return
	_keep_rhythm(true) # before an ad playing is cut off: it was its slot's ad, not owed
	_stop_current("exit")
	_release_outgoing()
	_release_next()
	_cancel_ad_run()
	_release_ident()
	flush_events(false, false)
	event_log.persist_now()


## The game erases what the radio keeps: it stops as on_quit does, but sends nothing more and saves nothing. The
## caller then lets go of the calls, the worker and the engine, and deletes the files.
func stop_for_erase() -> void:
	_closing = true
	_host.release_audio()
	if phase != Phase.STOPPED:
		_stop_current("exit")
		_release_outgoing()
		_release_next()
		_cancel_ad_run()
		_release_ident()
	if _session_call != null:
		_session_call.cancel()
	_session_call = null
	if _queue_call != null:
		_queue_call.cancel()
	_queue_call = null
	if _events_call != null:
		_events_call.cancel()
	_events_call = null
	phase = Phase.STOPPED


func save_unsent_now() -> void:
	event_log.persist_now()


## After on_quit and the last save: lets go of everything the engine holds (calls, items, the
## cache, the audio, callbacks), so no reference cycle through it outlives the game. The engine
## does nothing after this.
func dispose() -> void:
	phase = Phase.STOPPED
	_close_cache()
	for prop in get_property_list():
		if not (prop.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		var v = get(prop.name)
		match typeof(v):
			TYPE_OBJECT:
				set(prop.name, null)
			TYPE_ARRAY, TYPE_DICTIONARY:
				v.clear()
			TYPE_CALLABLE:
				set(prop.name, Callable())
	for sig in get_signal_list():
		for c in get_signal_connection_list(sig.name):
			disconnect(sig.name, c.callable)


# ---- the tick ----

func tick() -> void:
	var now: float = _host.now
	_host.focus_tick()
	if phase != Phase.RUNNING:
		_host.want_audio(false) # off, starting or retrying: the device's audio isn't the radio's
	if phase != Phase.RUNNING:
		_quiet_since = -1.0 # the grace starts again once it runs
	var dt := 0.0 if _last_tick < 0 else clampf(now - _last_tick, 0.0, 0.25)
	_last_tick = now
	_observe_clock(now)
	if clock.take_sleep() and phase == Phase.RUNNING:
		_resync_after_sleep()
	if _cache != null:
		_cache.now_ms = clock.now_ms(now) # age is checked on every read
	_network_tick(now)
	match phase:
		Phase.RETRYING:
			if now >= _retry_at:
				_start_session(not _token.is_empty())
		Phase.OFF:
			# A game switched off asks again later; a refused key doesn't.
			if _off_by_switch and now >= _retry_at:
				_start_session(false)
		Phase.RUNNING:
			_running_tick(now, dt)
			_keep_rhythm()
	# Fades hold while nobody can hear the radio, as the songs do.
	_update_volumes(dt if phase != Phase.RUNNING or audible else 0.0)
	_events_tick(now)
	_link_tick(now)
	_send_errors()
	_update_state()


## When the device says the network is back, every wait for a retry ends and the gaps
## start again from the shortest.
func _network_tick(now: float) -> void:
	var net: int = _host.network
	var back := _last_network == Host.NET_NONE and net != Host.NET_NONE
	_last_network = net
	if back:
		_network_back(now)


func _network_back(now: float) -> void:
	_session_backoff.reset()
	_queue_backoff.reset()
	_fetch_backoff.reset()
	_events_backoff.reset()
	if phase == Phase.RETRYING:
		_retry_at = now
	_queue_retry_at = minf(_queue_retry_at, now)
	_queue_failed_until = -INF
	_fetch_retry_at = minf(_fetch_retry_at, now)
	_next_events_at = minf(_next_events_at, now + 1)
	if _renewal_delayed and _session_call == null and phase == Phase.RUNNING:
		_renewal_delayed = false
		_session_expires_ms = clock.now_ms(now) + 60000


func _running_tick(now: float, dt: float) -> void:
	var server_now := clock.now_ms(now)
	if _uncounted != null and _uncounted == current and current.playback != null and current.playback.position() >= HEARD_SECONDS:
		_count_heard(current)
	# Renew the session a minute before its token runs out. Never while a queue call is on its way:
	# each counts the songs started from its own request, and one must not overwrite the other's.
	# Two due tokens in a row with no song started or tap since: no more is asked until one comes.
	if not _renewing and _session_expires_ms > 0 and server_now >= _session_expires_ms - 60000 and _session_call == null \
			and not _queue_busy() and _due_sessions < 2:
		_start_session(true)
	# After a sleep: the renewal is asked for (again, after a failure, with the usual gaps); once it
	# is applied, the programme's song list is asked for until a fresh one is taken.
	if _resync and not _resync_renewed and not _resync_asked and now >= _retry_at:
		_resync_renew()
	elif _resync and _resync_renewed and pending.is_empty() and not programme.is_empty() and not _queue_busy() \
			and not _session_busy() and now >= _queue_retry_at:
		_request_queue(programme, Mode.REFRESH)
	_update_audibility(now)

	# A Shuffle tapped while a playlist's request was on its way applies once that request has settled.
	if _shuffle_held != null and not _queue_busy() and not _session_busy():
		_apply_held_shuffle()
	# A change that failed is tried again; so is a row lined up.
	if not pending.is_empty() and _held_change == null and not _queue_busy() and now >= _queue_retry_at and not _session_busy():
		_request_queue(pending, Mode.CHANGE)
	elif not waiting.is_empty() and _waiting_queue == null and not _queue_busy() and (now >= _queue_retry_at or _shuffle_row_owed) \
			and not _session_busy():
		# A tap's playlist lined up, asked once the playlist playing has answered: marked as the tap's too.
		if _shuffle_row_owed and Programme.kind_of(waiting) == Programme.PLAYLIST:
			_ask_shuffle(waiting, Mode.DEFERRED, bool(saved.state.shuffle))
		else:
			_request_queue(waiting, Mode.DEFERRED)
		_shuffle_row_owed = false

	# A new queue when two songs are left, or when valid_until has passed; also once a minute
	# before it, and never while a session is
	# being started or renewed, whose token would be refused.
	if not _queue_busy() and now >= _queue_retry_at and queue != null and pending.is_empty() and waiting.is_empty() and not _session_busy() \
			and not _resync:
		var expired := server_now >= _valid_until_ms
		var soon := not expired and server_now >= _valid_until_ms - REFRESH_BEFORE_EXPIRY_MS and _early_refresh_for != _valid_until_ms
		var low := not _queue_refresh_done and _songs_ahead() <= READY_AHEAD_SONGS
		if expired or low or soon:
			if soon:
				_early_refresh_for = _valid_until_ms
			_queue_refresh_done = true
			_request_queue(programme, Mode.REFRESH)

	var quiet := _quiet_for_downloads()
	if not quiet:
		_quiet_since = -1.0
	elif _quiet_since < 0:
		_quiet_since = now
	var quiet_long := quiet and now - _quiet_since >= DOWNLOAD_GRACE_SECONDS
	if not audible:
		_set_paused(true)
		if current != null and current.kind == PlayItem.Kind.IDENT:
			current.cut_short = true
		# Nothing new is fetched while the radio is quiet, and every download under way stops
		# a second after it went quiet: the next song's and an ad's are dropped and fetched again
		# later; the song playing, which may still be arriving, waits and carries on from
		# where it reached. Silence never moves the queue on. An ad slot being filled keeps its
		# answer.
		if quiet_long:
			_cancel_fetches()
		if quiet_long and current != null and current.fetch != null:
			current.fetch.set_paused(true)
		# An ad slot being filled keeps its place: its ad's download waits like the song's.
		if quiet_long and _ad_run != null:
			_ad_run.set_downloads_paused(true)
		if _ad_run != null:
			_ad_run.delay(dt)
			_ad_run.quiet() # It keeps its answer, and plays it when sound comes back
		# A radio held before its first song still gets the next song ready; held is not silence.
		if (_held or _game_paused) and not quiet:
			_peek_queue()
			_prefetch(now)
		return
	_set_paused(false)
	if current != null and current.fetch != null:
		current.fetch.set_paused(false)
	if _ad_run != null:
		_ad_run.set_downloads_paused(false)

	if current != null and current.playback != null:
		if current.playback.failed():
			_finish_current(false)
		elif current.playback.ended():
			_finish_current(true)
		elif current.kind == PlayItem.Kind.AD and partner_ad_too_long(current, current.playback.position()):
			# A partner's ad whose length only showed while it played runs no further than it may: a failure.
			_finish_current(false)
		elif current.kind == PlayItem.Kind.AD:
			_track_quartiles(current, _heard_share(current))

	if _outgoing != null and (_outgoing_fade <= 0.0001 or _outgoing.playback == null or _outgoing.playback.ended() or _outgoing.playback.failed()):
		_release_outgoing()

	if _ad_run != null:
		_ad_run.tick(now)
		if _ad_run != null and _ad_run.done:
			_ad_run = null

	# A row lined up starts at the next song, never in place of an ad slot ahead.
	# A slot ahead in a song list that has expired can't play: the row is taken in its place.
	if _waiting_queue != null and _ad_run == null and (_next_slot() == null or _due_slot_expired()):
		var w = _waiting_queue
		_waiting_queue = null
		_adopt_queue(w, Mode.DEFERRED, true)
		_take_skips(_waiting_skips)
		_waiting_skips = -1

	# A change whose queue landed during the ad goes ahead once the ad has ended, before anything else starts.
	if _held_change != null and not ad_playing():
		var h: Dictionary = _held_change
		_held_change = null
		if pending == Programme.of_queue(h.queue) and not _slept_since(h.marks.get("ask", {})):
			_use_marks(h.marks)
			_adopt_queue(h.queue, Mode.CHANGE, true)
			_take_skips(int(h.get("skips", -1)))

	_peek_queue()
	_drop_undecodable()

	# Crossfade into the next item when it's ready. Mix parts join with their overlap.
	# An ident or an ad is never crossfaded. The song before it ends with its own
	# fade-out, the crossfade's length, down to silence at its end; the ident or ad starts when that
	# song has ended, alone and whole; the item after it starts when it has ended, at full volume.
	var change_holds := not pending.is_empty() and _queue_busy() and now - _pending_at < CHANGE_HOLD_SECONDS
	if current != null and current != _under and current.kind == PlayItem.Kind.SONG and current.playback != null and current.end_fade <= 0 \
			and _ad_run == null and _solo_next(clock.now_ms(now)):
		var out := float(settings.crossfade_ms) / 1000.0
		var dur: float = current.playback.duration() if current.playback.duration() > 0 else current.expected_seconds()
		var rem: float = dur - current.playback.position()
		# Set late (an ident ready, or a slot arriving, inside the fade's length), it ramps from now.
		if out > 0 and dur > 0 and rem > 0:
			current.end_fade = minf(out, rem)
	if _under != null and _under != current:
		_under = null # it ended, was skipped or was taken down
	if _under != null:
		if pending.is_empty() and now >= _land_at and _ad_run == null:
			_end_under(now)
	elif current != null and _outgoing == null and _ad_run == null and current.playback != null and not change_holds:
		var join := mix_join_seconds()
		var crossfade := join if join > 0 else float(settings.crossfade_ms) / 1000.0
		var duration: float = current.playback.duration() if current.playback.duration() > 0 else current.expected_seconds()
		var remaining: float = duration - current.playback.position()
		if duration > 0 and remaining <= crossfade and current.kind == PlayItem.Kind.SONG and not _solo_next(clock.now_ms(now)):
			_try_advance(now, crossfade)
	elif current == null and _ad_run == null and pending.is_empty() and now >= _land_at and not (_outgoing != null and _solo_next(clock.now_ms(now))):
		# After a skip, an ad or ident next waits for the skipped song's fade to end.
		_try_advance(now, 0.0)

	_prefetch(now)


## What is lined up starts now instead of after the song playing, which goes on until the new one can be heard.
func start_lined_up(landing: float) -> void:
	if phase != Phase.RUNNING or not pending.is_empty() or ad_playing() or current == null or current.kind != PlayItem.Kind.SONG \
			or current.playback == null or playing_from() == programme:
		return
	_last_input = _host.now
	_land_at = _host.now + maxf(landing, 0.0)
	_under = current


## The song tuned away from gives way: the new source's first song is ready and crosses with it, or an ad or an ident,
## which play alone, is ready and the song fades out before it. Until then it plays on, so there is no silence.
func _end_under(now: float) -> void:
	var server_now := clock.now_ms(now)
	if _resync or _closing or (queue != null and server_now >= _valid_until_ms):
		return
	if _hold_too_soon_slot():
		_peek_queue()
	if _solo_next(server_now):
		var slot = _next_slot()
		if slot != null:
			var first = slot.ad_slot.fill[0]
			# Our own ad is got ready while the song plays; a partner's is asked for once its slot is reached.
			if first != null and first.kind == "audio" and not (next_item != null and next_item.kind == PlayItem.Kind.AD and next_item.is_ready()):
				return
		_song_event("song_stopped", current, "station_changed")
		_fade_out_current(STATION_SWITCH_FADE_SECONDS)
		_under = null
		return
	if next_item == null or next_item.kind != PlayItem.Kind.SONG or not next_item.is_ready() or server_now >= next_item.valid_until_ms:
		return
	_song_event("song_stopped", current, "station_changed")
	_fade_out_current(CROSS_SECONDS)
	_under = null
	_try_advance(now, CROSS_SECONDS)


func _forget_ring_change() -> void:
	_under = null
	_land_at = -1.0
	_skips_from_start = -1
	_waiting_skips = -1
	dip(1.0, 0.0)


## A song tuned away from still plays, until the new source's first song can be heard.
func giving_way() -> bool:
	return _under != null and _under == current


## The ring's dip in the music (1: none), reached in `seconds`. It never carries into an ad or an ident.
func dip(to: float, seconds: float) -> void:
	_dip_to = clampf(to, 0.0, 1.0)
	_dip_rate = absf(_dip_to - _dip) / seconds if seconds > 0.0 else 0.0
	if seconds <= 0.0:
		_dip = _dip_to


## How far the music is dipped now: 1 not at all.
func dipped() -> float:
	return maxf(_dip, 0.001)


## Where the ring's own sounds sit: the radio's level without the dip; 0 while the game or the player has it silent.
func sounds_level() -> float:
	if phase != Phase.RUNNING or saved.state.muted or _host.game_muted or _host.device_volume_zero or not _host.foreground or _game_paused:
		return 0.0
	return _master_volume() / maxf(_dip, 0.001)


## What comes after the song playing is an ad slot that will play, or a sponsor's ident.
func _solo_next(server_now_ms: int) -> bool:
	var slot = _next_slot()
	if slot != null:
		return not (slot.ad_slot.fill as Array).is_empty()
	return _ident_next(server_now_ms)


## An ident plays before the next song (as _try_advance decides it): between two songs, right after
## an ad, or before the first song once that song is ready, as the web places it. Never two in a row,
## and never between two parts of a mix that join: the join wins.
func _ident_next(server_now_ms: int) -> bool:
	return not _next_joins() and next_item != null and next_item.kind == PlayItem.Kind.SONG and not _last_was_ident \
		and (not _nothing_started or next_item.is_ready()) \
		and _ident_due(server_now_ms) and _ident != null and _ident.is_ready()


## The next song joins the song before it: the part playing (mix_join_seconds), or the last song started when that
## has ended and the next part is still loading. An ident never goes between them, and isn't fetched in its place.
func _next_joins() -> bool:
	if mix_join_seconds() > 0:
		return true
	if current != null or _last_started_song == null or _next_slot() != null:
		return false
	return next_item != null and next_item.kind == PlayItem.Kind.SONG and _part_joins(_last_started_song, next_item.song)


## b is the next part of a's mix, of the same cut, and a overlaps into it.
static func _part_joins(a: Dictionary, b: Dictionary) -> bool:
	if typeof(a.get("mix_part")) != TYPE_DICTIONARY or typeof(b.get("mix_part")) != TYPE_DICTIONARY:
		return false
	if a.get("track_id") != b.get("track_id") or int(a.mix_part.get("cut", 0)) != int(b.mix_part.get("cut", 0)) \
			or int(b.mix_part.get("index", 0)) != int(a.mix_part.get("index", 0)) + 1:
		return false
	var overlap := int(a.mix_part.get("overlap_ms", 0))
	return overlap > 0 and overlap <= 10000


## The next item is the next part of the mix playing, straight after it.
func mix_join_seconds() -> float:
	if current == null or current.kind != PlayItem.Kind.SONG or typeof(current.song.get("mix_part")) != TYPE_DICTIONARY:
		return 0.0
	if next_item == null or next_item.kind != PlayItem.Kind.SONG or typeof(next_item.song.get("mix_part")) != TYPE_DICTIONARY:
		return 0.0
	if _next_slot() != null:
		return 0.0
	var a: Dictionary = current.song
	var b: Dictionary = next_item.song
	if a.track_id != b.track_id or int(a.mix_part.cut) != int(b.mix_part.cut) or int(b.mix_part.index) != int(a.mix_part.index) + 1:
		return 0.0
	var overlap := int(a.mix_part.overlap_ms)
	if overlap <= 0 or overlap > 10000:
		return 0.0
	return overlap / 1000.0


## Something is playing or ready to: the radio takes the device's audio only then, never while it
## waits with nothing it may play (offline with its list expired, say).
func _has_sound_to_play() -> bool:
	if current != null or _outgoing != null or _ad_run != null:
		return true
	return next_item != null and clock.now_ms(_host.now) < _valid_until_ms


## Who can hear the radio right now.
func _update_audibility(now: float) -> void:
	var reason := ""
	if saved.state.muted or _host.game_muted:
		reason = "muted"
	elif not _host.foreground:
		reason = "background"
	elif _host.device_volume_zero:
		reason = "silence"
	idle = int(settings.idle_seconds) > 0 and now - _last_input >= float(settings.idle_seconds)
	# The radio wants to sound: it asks for the device's audio (Android), so another app's music
	# stops as it starts. Without it (another app has it), the radio is quiet.
	_host.want_audio(phase == Phase.RUNNING and reason.is_empty() and not idle and not _game_paused and not _held \
		and _has_sound_to_play())
	if reason.is_empty() and _host.audio_focus != Host.FOCUS_OK:
		reason = "focus"
	if not reason.is_empty():
		if _silence_reason.is_empty():
			_silent_since = now
	else:
		_silent_since = -1.0
	_silence_reason = reason
	audible = reason.is_empty() and not idle and not _game_paused and not _held


func _set_paused(paused: bool) -> void:
	if current != null and current.playback != null:
		current.playback.set_paused(paused)
	if _outgoing != null and _outgoing.playback != null:
		_outgoing.playback.set_paused(paused)


func _songs_ahead() -> int:
	if queue == null:
		return 0
	var n := 0
	for i in range(next_index, queue.items.size()):
		if queue.items[i] != null and queue.items[i].type == "song":
			n += 1
	return n


# ---- choosing and starting items ----

func _peek_queue() -> void:
	# Closing (a quit, or an erase stopped it mid-tick): nothing new is lined up.
	if next_item != null or queue == null or _closing:
		return
	while next_index < queue.items.size():
		var item = queue.items[next_index]
		if item == null:
			next_index += 1
			continue
		if item.type == "song" and item.song != null and not String(item.song.track_id).is_empty():
			if _removed.has(item.song.track_id):
				_passed_over()
				next_index += 1
				continue
			next_item = _new_song_item(item.song, next_index)
			return
		if item.type == "ad_slot" and item.ad_slot != null:
			# Kids mode plays no ads and calls no adapter, even if a slot arrives.
			if kids_mode():
				next_index += 1
				continue
			# A slot with nothing to fill it is passed over, so the music carries on; it is
			# still reported as reached.
			if item.ad_slot.fill.is_empty():
				# Reported when the song before it ends, under the programme whose queue made it.
				# Its list's valid_until and the rhythm before it go with it: a slot dropped unreached
				# gives the rhythm back.
				_passed_slots.append({"slot": item.ad_slot, "from": String(item.get(SLOT_FROM, Programme.of_queue(queue))),
					"until": _valid_until_ms, "rhythm": songs_since_ad})
				songs_since_ad = 0
				# The song playing belongs before it: once heard, it counts into the rhythm it keeps.
				if _uncounted != null and _uncounted == current:
					_uncounted_before = _passed_slots[_passed_slots.size() - 1]
				next_index += 1
				continue
			# Never sooner than two songs after the last ad: held here, so the song it goes behind
			# is the one fetched and joins as any does.
			if _hold_too_soon_slot():
				continue
			return
		# A song entry that can't be read is passed over, and still counts in `played`, so a playlist or show carries on after it and never plays a song twice.
		if item.type == "song":
			_passed_over()
		next_index += 1


func _new_song_item(song: Dictionary, index: int):
	var item := PlayItem.new()
	item.kind = PlayItem.Kind.SONG
	item.song = song
	item.valid_until_ms = _valid_until_ms
	item.queue_index = index
	_describe_programme(item)
	return item


func _describe_programme(item) -> void:
	_describe_as(item, programme)


static func _describe_as(item, p: String) -> void:
	var k := Programme.kind_of(p)
	var id := Programme.id_of(p)
	item.station_id = id if k == Programme.STATION else ""
	item.playlist_id = id if k == Programme.PLAYLIST else ""
	item.show_id = id if k == Programme.SHOW else ""


## The key a carried ad slot keeps the programme whose queue made it under.
const SLOT_FROM := "_from_programme"


## An ad slot's programme: the one whose queue made it. A slot carried into another programme's
## queue (the listener changed station while it waited) keeps its own, for its events and its ask.
func _describe_slot(item, slot_item: Dictionary) -> void:
	_describe_as(item, String(slot_item.get(SLOT_FROM, programme)))


## What plays next, for the player to show while the radio waits for its first song.
func upcoming_song():
	if next_item != null and next_item.kind == PlayItem.Kind.SONG:
		return next_item.song
	if queue == null:
		return null
	for i in range(next_index, queue.items.size()):
		var it = queue.items[i]
		if it != null and it.type == "song" and it.song != null and not _removed.has(it.song.track_id):
			return it.song
	return null


func _drop_undecodable() -> void:
	if next_item != null and next_item.prepare_failed() and next_item.kind == PlayItem.Kind.SONG:
		_song_audio_failed(next_item, "playback_failed")
		_passed_over()
		next_index = next_item.queue_index + 1
		_release_next()
	if _ident != null and _ident.prepare_failed():
		_release_ident()
		_ident_broken() # the gap isn't used up: it starts only when an ident is heard


## An ident's file is missing or won't decode: it never sounded, so the sponsor's gap isn't used up. After a short
## wait the sponsor's next ident (or the same one, if it has only one) is fetched.
func _ident_broken() -> void:
	_ident_round += 1
	_ident_retry_at = _host.now + IDENT_RETRY_SECONDS


func _next_slot():
	if queue == null or next_index >= queue.items.size():
		return null
	var item = queue.items[next_index]
	return item if item != null and item.type == "ad_slot" and item.ad_slot != null and not kids_mode() else null


func _try_advance(now: float, crossfade: float) -> void:
	# After a sleep nothing new starts until the session and the queue are fresh again; closing, nothing at all.
	if _resync or _closing:
		return
	var server_now := clock.now_ms(now)
	# Nothing more from a queue whose valid_until has passed, ads included.
	if queue != null and server_now >= _valid_until_ms:
		return
	# An ad slot is reached when the song before it ends; never sooner than two songs after the
	# last (a slot a new list brought next, with no look ahead for it, is held here).
	if _hold_too_soon_slot():
		_peek_queue()
	var slot = _next_slot()
	if slot != null:
		if current != null:
			var fills: Array = slot.ad_slot.fill
			var first = fills[0] if not fills.is_empty() else null
			if not (first != null and first.kind == "audio" and next_item != null and next_item.kind == PlayItem.Kind.AD and next_item.is_ready()):
				return # let the song finish
		_ad_run_index = next_index
		next_index += 1
		songs_since_ad = 0
		_last_started_song = null # a slot came between: what follows doesn't join, whether or not its ad plays
		_uncounted = null # the song before the slot belongs before it
		_uncounted_before = null
		_slot_passed = true
		var prepared = next_item if next_item != null and next_item.kind == PlayItem.Kind.AD else null
		next_item = null
		var describe := PlayItem.new()
		_describe_slot(describe, slot)
		_ad_run = AdRun.new(self, slot.ad_slot, describe, prepared, 0.0) # Never crossfaded
		_ad_run.begin(now)
		if _ad_run != null and _ad_run.done:
			_ad_run = null
		return

	if next_item == null or next_item.kind != PlayItem.Kind.SONG:
		return
	# Never start a song after its queue's valid_until.
	if server_now >= next_item.valid_until_ms:
		return
	# A sponsor ident between songs, never over one, no more often than allowed.
	if _ident_next(server_now):
		if current != null:
			return
		var ident = _ident
		_ident = null
		_start_item(ident, 0.0)
		saved.set_ident_at(ident.sponsor_id, server_now) # this sponsor's gap, in this game
		saved.save_state()
		_ident_round += 1
		return
	if not next_item.is_ready():
		return
	var nxt = next_item
	next_item = null
	next_index = nxt.queue_index + 1
	_start_item(nxt, crossfade)


## Starts an item, fading the current one out when crossfading.
func _start_item(item, crossfade: float) -> void:
	if item.playback == null:
		return
	if current != null:
		if crossfade > 0:
			_release_outgoing()
			# A song that reached its crossfade has been heard to its end. It is
			# reported now, and nothing a skip, a station change or quitting
			# does during the fade changes that.
			_report_ended(current)
			_outgoing = current
			_outgoing_fade = _current_fade
			_outgoing_fade_rate = -1.0 / crossfade
			current = null
		else:
			_finish_current(true)
	current = item
	if item.kind == PlayItem.Kind.SONG:
		_apply_skips()
	if pending.is_empty():
		_land_at = -1.0 # else the old source went on to its next song, and the change is still to land
	if item.fetch != null:
		item.fetch.set_playing() # from now on a stall ends it where the audio stopped
	_current_fade = 0.0 if crossfade > 0 else 1.0
	_current_fade_rate = 1.0 / crossfade if crossfade > 0 else 0.0
	item.playback.set_volume(_master_volume() * _current_fade)
	item.playback.play()
	var server_now := clock.now_ms(_host.now)
	if _cache != null:
		_cache.touch(item.cache_id(), server_now)
		# The song's cover is heard with it.
		if item.kind == PlayItem.Kind.SONG:
			var cover_key := CoverLoader.song_key(PlayItem.key_of(item.song))
			if cover_key != item.cache_id():
				_cache.touch(cover_key, server_now)
	_last_was_ident = item.kind == PlayItem.Kind.IDENT
	_nothing_started = false
	if item.kind == PlayItem.Kind.SONG:
		_due_sessions = 0
		_due_held = false
	if item.kind == PlayItem.Kind.SONG:
		_last_song = item
	_last_started_song = item.song if item.kind == PlayItem.Kind.SONG else null
	var sponsor = sponsor_of_item(item.station_id, item.show_id)
	var np := {
		"is_ad": false, "is_ident": false, "track_id": "", "item_key": "", "title": "", "artist": "",
		"station_id": item.station_id, "show_id": item.show_id, "station_name": station_name(item.station_id),
		"sponsor_name": sponsor.name if sponsor != null else "", "advertiser": "", "ad_link": "",
		"links": null, "cover": null, "share_url": "", "duration_seconds": item.expected_seconds(),
		"started_at": _host.now, "ad_ref": null,
	}
	match item.kind:
		PlayItem.Kind.SONG:
			_report_passed_slots()
			_ever_started = true
			_slot_is_last = false
			# It counts once heard: 30 s, or to its end (_count_heard).
			_uncounted = item
			_uncounted_before = null
			_songs_started += 1
			# Counted against the last queue of its playlist, show or station.
			var from: String = _counted_in(item)
			# A session's own queue of a station with a kept value is of another run: its songs don't move the kept
			# count, so a refill after a refresh that failed sends the kept pair as it was.
			if not from.is_empty() and _held_queue_of(from):
				# What the session's own queue started, matched against the head of the refresh's answer.
				if not String(item.song.track_id).is_empty():
					_held_started.append(String(item.song.track_id))
			elif not from.is_empty():
				# Saved with the song's start below (add_played), except for a mix's later part.
				var saved_below: bool = item.mix_part_index() <= 1 and StateKeeper.is_uuid(item.song.track_id)
				_keep_played(from, _played_from(from) + 1, _resume_of_queue_for(from), not saved_below)
			np.track_id = item.song.track_id
			np.item_key = item.item_key()
			np.title = item.song.get("title", "")
			np.artist = item.song.get("artist", "")
			np.links = null if kids_mode() else _safe_links(item.song.get("links"))
			np.cover = item.song.get("cover")
			var share: String = item.song.get("share_url", "")
			np.share_url = share if not kids_mode() and UrlCheck.is_plain_https(share) else ""
			if item.mix_part_index() <= 1:
				saved.add_played(item.song.track_id, clock.age_now_ms(_host.now))
			var e := _event("song_started")
			item.describe(e)
			e.track_id = item.song.track_id
			item.describe_mix(e)
			e.quality = item.quality
			e.from_cache = 1 if item.from_cache else 0
			event_log.add(e)
		PlayItem.Kind.AD:
			np.is_ad = true
			np.advertiser = item.ad.get("advertiser", "")
			var link: String = item.ad.get("click_url", "")
			np.ad_link = link if UrlCheck.is_plain_https(link) else ""
			np.ad_ref = _ad_ref_of(item)
			# Counted towards the day's ads when it ends (ad_completed), not here.
			var e := _event("ad_started")
			item.describe(e)
			e.ad_slot_id = item.ad_slot_id
			e.ad_source = item.ad_source
			e.ad_id = item.ad.get("ad_id", "")
			event_log.add(e)
			# A partner ad's sound has started.
			track_ad(item, "impression")
			track_ad(item, "start")
		_:
			np.is_ident = true
	_drawn = null
	now_playing = np
	now_playing_changed.emit(np)


func _finish_current(ended: bool) -> void:
	var item = current
	current = null
	if item == null:
		return
	if ended:
		_report_ended(item)
	elif item.kind == PlayItem.Kind.SONG:
		_song_event("song_stopped", item, "error")
		_song_audio_failed(item, "playback_failed")
	elif item.kind == PlayItem.Kind.AD:
		_ad_event("ad_failed", item, "playback_failed")
		track_ad(item, "error", AdTracking.ERROR_WHILE_PLAYING)
	item.release()


## An item heard to its end, or to the start of its crossfade: song_completed, ad_completed, or
## the ident counted. It sends nothing more after this.
func _report_ended(item) -> void:
	if item.kind == PlayItem.Kind.SONG:
		# A song whose download stopped part-way ended early: stopped, reason error.
		if item.download_cut:
			_song_event("song_stopped", item, "error")
		else:
			_count_heard(item) # played to its end
			_song_event("song_completed", item, "")
	elif item.kind == PlayItem.Kind.AD:
		if item.download_cut:
			_ad_event("ad_failed", item, "playback_failed")
			track_ad(item, "error", AdTracking.ERROR_WHILE_PLAYING)
		else:
			_ad_event("ad_completed", item, "")
			# An ad counts towards the day's ads once heard to its end. One cut off by a quit, stop(), the
			# radio switching off or an error sends ad_failed and isn't counted.
			saved.count_ad_heard()
			# Heard to its end: every quartile has been heard too.
			_track_quartiles(item, 1.0)
			track_ad(item, "complete")
	elif item.kind == PlayItem.Kind.IDENT:
		_ident_played(item)


## A sponsor's ident heard to its end is counted for its sponsorship's report. One cut
## short (the radio went quiet while it played, or a station change stopped it), one with no
## sponsorship, and any in kids mode (which plays none) send nothing.
func _ident_played(item) -> void:
	if item.cut_short or item.sponsorship_id.is_empty() or item.sponsor_id.is_empty() or kids_mode():
		return
	# A show's sponsor works as a station's: its ident names the show's ID as station_id. A playlist has no sponsor.
	var where: String = item.station_id if not item.station_id.is_empty() else item.show_id
	if where.is_empty():
		return
	add_event("ident_played", {"sponsor_id": item.sponsor_id, "sponsorship_id": item.sponsorship_id, "station_id": where})


## Stops the item playing before its end and says why.
func _stop_current(reason: String) -> void:
	var item = current
	current = null
	if item == null:
		return
	if item.kind == PlayItem.Kind.SONG and clock.synced:
		_song_event("song_stopped", item, reason)
	elif item.kind == PlayItem.Kind.AD:
		# An ad cut off (the game quit, stopped the radio, or the radio went off) sends one
		# ad_failed, under its slot's programme: its ad_started never
		# stays without an end.
		_ad_event("ad_failed", item, "playback_failed")
	item.release()
	if now_playing != null:
		now_playing = null
		_drawn = null
		now_playing_changed.emit(null)


## The item fading out goes. It was reported when it began to fade, or it was
## stopped and reported then (_fade_out_current), so it sends nothing now.
func _release_outgoing() -> void:
	var item = _outgoing
	_outgoing = null
	if item == null:
		return
	item.release()


func _song_event(type: String, item, reason: String) -> void:
	# The song sends its own end: one saved for it on going to the background is no longer needed.
	if not saved.state.open_song.is_empty():
		saved.state.open_song = {}
		saved.save_state()
	var e := _event(type)
	item.describe(e)
	e.track_id = item.song.track_id
	item.describe_mix(e)
	e.played_ms = int(item.playback.position() * 1000) if item.playback != null else 0
	e.reason = reason
	event_log.add(e)


func _ad_event(type: String, item, reason: String) -> void:
	# The ad sends its own end: one saved for it on going to the background is no longer needed.
	if not saved.state.open_ad.is_empty():
		saved.state.open_ad = {}
		saved.save_state()
	event_log.add(_ad_event_of(type, item, reason))


func _ad_event_of(type: String, item, reason: String) -> Dictionary:
	var e := _event(type)
	item.describe(e)
	e.ad_slot_id = item.ad_slot_id
	e.ad_source = item.ad_source
	e.ad_id = item.ad.get("ad_id", "")
	e.ad_reason = reason
	return e


func _release_next() -> void:
	if next_item != null:
		next_item.release()
	next_item = null


func _release_ident() -> void:
	if _ident != null:
		_ident.release()
	_ident = null


## Kids mode arrives (a session or queue answer says it) and stays for the run. From then on no ad
## and no sponsor's ident plays: an ad playing is cut at once with ad_failed, never completed and not
## counted toward the day's ads; an ident playing is cut too (cut short, so it sends nothing), and one
## readied ahead goes; an ad readied ahead, or a slot under way, goes; the music carries on with the
## next song. (An ad or an ident is never crossfaded, so neither is ever the item fading out.)
func _latch_kids() -> void:
	_kids_latched = true
	if current != null and current.kind == PlayItem.Kind.AD:
		# An ad cut here was never counted: it counts only when it ends.
		_stop_current("playback_failed")
	elif current != null and current.kind == PlayItem.Kind.IDENT:
		current.cut_short = true
		_stop_current("")
	_release_ident()
	_cancel_ad_run()
	if next_item != null and next_item.kind == PlayItem.Kind.AD:
		_release_next()
	_peek_queue()


func _cancel_ad_run() -> void:
	if _ad_run != null:
		_ad_run.abandon()
	_ad_run = null


func _cancel_fetches() -> void:
	for it in [next_item, _ident]:
		if _ad_run != null and _ad_run.holds(it):
			continue # the slot's ad waits instead
		if it != null and (it.state == PlayItem.Fetch.FETCHING or it.state == PlayItem.Fetch.STREAMING):
			it.release()
			it.state = PlayItem.Fetch.NONE


# ---- downloads ----

func _prefetch(now: float) -> void:
	# Closing (a quit, or an erase stopped it mid-tick): no download starts.
	if _closing:
		return
	_start_streaming(next_item)
	_start_streaming(_ident)
	# A song not yet playing whose download breaks carries on only at the quality the network
	# would choose now; after a Wi-Fi to mobile handover (or back) it is got again instead. With no
	# network at all the quality isn't known: a Wi-Fi drop keeps what arrived, to carry on later.
	if next_item != null and next_item != current and next_item.kind == PlayItem.Kind.SONG and next_item.fetch != null \
			and _host.network != Host.NET_NONE:
		next_item.fetch.set_quality_ok(next_item.quality == next_item.file_quality(quality_now()))
	if _quiet_for_downloads() or now < _fetch_retry_at:
		return
	if _host.network == Host.NET_NONE:
		return
	if next_item == null:
		# The next item is an ad slot: get its first audio fill ready, unless it comes too soon
		# after the last ad (then the song it goes behind is got ready instead).
		if _hold_too_soon_slot():
			_peek_queue()
			return
		var slot = _next_slot()
		if slot != null and not slot.ad_slot.fill.is_empty():
			var first = slot.ad_slot.fill[0]
			if first != null and first.kind == "audio" and first.audio != null and not String(first.audio.ad_id).is_empty() \
					and not _ad_out_of_date(first.audio):
				next_item = PlayItem.new()
				next_item.kind = PlayItem.Kind.AD
				next_item.ad = first.audio
				next_item.ad_slot_id = slot.ad_slot.id
				next_item.ad_source = first.source
				next_item.valid_until_ms = _valid_until_ms
				_describe_slot(next_item, slot)
	# The sponsor ident due before the next song (after a song, after an ad, or before the first song)
	# is fetched ahead. Between two songs it is the next item, fetched in place of the next song.
	var before_ok: bool = current == null or current.kind == PlayItem.Kind.SONG or current.kind == PlayItem.Kind.AD
	# Never in place of the next part of a mix that joins (its download isn't held for an ident either).
	var ident_next: bool = before_ok and not _last_was_ident and not _next_joins() and queue != null \
		and _has_idents(queue.sponsor) and _ident_due(clock.now_ms(now))
	if ident_next and _ident == null and now >= _ident_retry_at:
		var idents: Array = queue.sponsor.idents
		var ident = idents[_ident_round % idents.size()]
		if ident != null and not String(ident.ident_id).is_empty():
			_ident = PlayItem.new()
			_ident.kind = PlayItem.Kind.IDENT
			_ident.ident = ident
			_ident.sponsor_id = queue.sponsor.sponsor_id
			_ident.sponsorship_id = String(queue.sponsor.get("sponsorship_id", ""))
			_ident.valid_until_ms = _valid_until_ms
			_describe_programme(_ident)
	if _ident != null and _ident.state == PlayItem.Fetch.NONE:
		_load_item(_ident, now)
	var hold_next: bool = ident_next and _ident != null and next_item != null and next_item.kind == PlayItem.Kind.SONG \
		and current != null and current.kind == PlayItem.Kind.SONG
	# While the cache is opening (off the main thread, at most a moment), the next song waits for
	# it, so a song cached in an earlier run isn't downloaded again.
	var cache_opening := _cache_opening_since >= 0.0 and now - _cache_opening_since < CACHE_OPEN_WAIT_SECONDS
	if next_item != null and next_item.state == PlayItem.Fetch.NONE and not hold_next and not cache_opening:
		_load_item(next_item, now)


## The sponsor's list still holds this ident (a refreshed list may have dropped it).
static func _lists_ident(sp: Dictionary, item) -> bool:
	var want := String(item.ident.get("ident_id", "")) if typeof(item.ident) == TYPE_DICTIONARY else ""
	for i in sp.get("idents", []):
		if typeof(i) == TYPE_DICTIONARY and String(i.get("ident_id", "")) == want:
			return true
	return false


## An ad whose signed addresses no longer work isn't readied.
func _ad_out_of_date(audio_ad: Dictionary) -> bool:
	var it := PlayItem.new()
	it.kind = PlayItem.Kind.AD
	it.ad = audio_ad
	return server_now_ms() >= AdHosts.file_signed_until_ms(it.file(quality_now()))


## The quality the settings name for Wi-Fi; on mobile data always the 32 kbps file.
func quality_now() -> String:
	return settings.quality_wifi if _host.network == Host.NET_WIFI else "mobile"


## Gets an item's audio from the cache or the network, then prepares it.
func _load_item(item, _now: float) -> void:
	var quality := quality_now()
	item.state = PlayItem.Fetch.FETCHING
	if _cache != null and _cache.has(item.cache_id()):
		_cache.load_audio(item.cache_id(), quality, func(bytes, cached_quality):
			if item.state != PlayItem.Fetch.FETCHING:
				return
			if bytes != null and bytes.size() > 4 and bytes[0] == 0x4F and bytes[1] == 0x67:
				item.quality = cached_quality
				item.from_cache = true
				_prepare_item(item, bytes)
			else:
				_download(item, quality))
		return
	_download(item, quality)


func _download(item, asked: String) -> void:
	var file: Dictionary = item.file(asked)
	# The file that plays, not the one asked for: with no address for the asked quality, the other's.
	var quality: String = item.file_quality(asked)
	item.quality = quality
	item.from_cache = false
	var tid: String = item.track_id()
	# The session's first-byte timeout. Past it only a stall ends the download, or, as a safety cap,
	# several times the file's own length: a link slow enough to take longer than the song still plays it.
	item.fetch = FileFetch.new(_http, file, first_byte_timeout_ms(), DownloadWatch.cap_ms(item.expected_seconds()),
		func(failed: int):
			# Say which address failed. Only songs have a track ID for the event.
			if not tid.is_empty():
				var e := _event("cdn_failover")
				e.track_id = tid
				e.failed_address = failed
				event_log.add(e),
		func(bytes, unavailable: bool): _download_done(item, quality, bytes, unavailable),
		# Ad audio only from a host whose every address is public.
		_host if item.kind == PlayItem.Kind.AD else null)
	item.fetch.start()


func _download_done(item, quality: String, bytes, unavailable: bool) -> void:
	item.fetch = null
	if item.state != PlayItem.Fetch.FETCHING and item.state != PlayItem.Fetch.STREAMING:
		return
	if bytes == null and unavailable:
		# Every address answered, and none had the audio: the item is passed over.
		item.state = PlayItem.Fetch.FAILED
		if item == current and item.playback != null:
			item.download_cut = true # What arrived plays, but it is never completed
		if item.kind == PlayItem.Kind.SONG:
			_song_audio_failed(item, "audio_unavailable")
		if item == next_item and item.kind == PlayItem.Kind.SONG:
			_passed_over()
			next_index = item.queue_index + 1
			next_item = null
		if item == _ident:
			_ident = null
			_ident_broken() # the gap isn't used up: it starts only when an ident is heard
		return
	if bytes == null:
		# No network: try again with growing gaps.
		_fetch_retry_at = _host.now + _fetch_backoff.fail()
		if item.playback != null and item == current:
			# The download was held for the network and resumed where it could be; it
			# couldn't, so the item ends where the audio stopped, and is never completed.
			item.state = PlayItem.Fetch.READY
			item.download_cut = true
			if item.kind == PlayItem.Kind.IDENT:
				item.cut_short = true # Not heard to its end
			return
		if item.playback != null:
			item.playback.stop()
			item.playback.dispose()
			item.playback = null
		item.state = PlayItem.Fetch.FAILED if item.kind == PlayItem.Kind.AD else PlayItem.Fetch.NONE
		return
	_fetch_backoff.reset()
	# Only songs are kept, and only as heard once they start; an ad's
	# or an ident's audio lives only for its own play.
	if _cache != null and item.kind == PlayItem.Kind.SONG and not _removed.has(item.song.track_id) and item.mix_part_index() <= 100:
		_cache.store(item.cache_id(), quality, bytes, clock.now_ms(_host.now), item == current or item == _outgoing)
	if item.playback != null:
		item.state = PlayItem.Fetch.READY
	else:
		_prepare_item(item, bytes)


## An item whose audio is arriving gets its playback as soon as the first bytes are audio.
func _start_streaming(item) -> void:
	if item == null or item.state != PlayItem.Fetch.FETCHING or item.playback != null or item.fetch == null:
		return
	var arriving = item.fetch.arriving()
	if arriving == null or not arriving.status_ok() or not arriving.starts_like_ogg():
		return
	item.fetch.commit()
	item.playback = _audio.prepare_stream(arriving, item.expected_seconds())
	item.state = PlayItem.Fetch.STREAMING
	item.ready_since = _host.now


func _prepare_item(item, bytes: PackedByteArray) -> void:
	item.state = PlayItem.Fetch.PREPARING
	item.playback = _audio.prepare(bytes, item.expected_seconds())
	item.state = PlayItem.Fetch.READY
	item.ready_since = _host.now


# ---- sponsor idents ----

func _ident_due(server_now_ms: int) -> bool:
	if queue == null or not _has_idents(queue.sponsor):
		return false
	var gap := maxi(1, int(queue.sponsor.ident_gap_minutes))
	# Measured from this sponsor's own last ident in this game.
	return server_now_ms - saved.ident_at(String(queue.sponsor.sponsor_id)) >= gap * 60000


static func _has_sponsor(s) -> bool:
	return s != null and not String(s.get("sponsor_id", "")).is_empty()


func _has_idents(s) -> bool:
	# A show's sponsor plays its idents as a station's does.
	var k := Programme.kind_of(programme)
	return not kids_mode() and (k == Programme.STATION or k == Programme.SHOW) and _has_sponsor(s) and not (s.idents as Array).is_empty()


static func _safe_links(l):
	if typeof(l) != TYPE_DICTIONARY:
		return null
	return {
		"spotify": l.spotify if UrlCheck.is_plain_https(l.get("spotify")) else "",
		"apple_music": l.apple_music if UrlCheck.is_plain_https(l.get("apple_music")) else "",
		"youtube": l.youtube if UrlCheck.is_plain_https(l.get("youtube")) else "",
	}


static func _first_https(f) -> String:
	if typeof(f) != TYPE_DICTIONARY:
		return ""
	for a in f.get("addresses", []):
		if UrlCheck.is_plain_https(a):
			return a
	return ""


# ---- volume ----

func _master_volume() -> float:
	var v := float(settings.radio_volume)
	if v <= 0 or v > 1:
		v = 0.6
	return v * duck * _dip * _idle_level() * _host.focus_duck


## Over the idle stop's last half second the level falls to 0, so the stop never
## cuts the sound at full level; lower() and restore() meanwhile don't bring it back. Input does.
func _idle_level() -> float:
	var secs := float(settings.idle_seconds)
	if secs <= 0:
		return 1.0
	var left: float = secs - (_host.now - _last_input)
	return clampf(left / IDLE_FADE_SECONDS, 0.0, 1.0)


## A song before an ad or an ident fades out to silence at its own end.
static func _end_level(item) -> float:
	if item == null or item.end_fade <= 0 or item.playback == null:
		return 1.0
	var duration: float = item.playback.duration() if item.playback.duration() > 0 else item.expected_seconds()
	if duration <= 0:
		return 1.0
	var left: float = duration - item.playback.position()
	return clampf(left / item.end_fade, 0.0, 1.0)


func _update_volumes(dt: float) -> void:
	var target := LOWERED_VOLUME if _lowered else 1.0
	if duck != target:
		var step := dt / DUCK_SECONDS
		duck = minf(target, duck + step) if duck < target else maxf(target, duck - step)
	if current != null and current.kind != PlayItem.Kind.SONG and _dip < 1.0:
		dip(1.0, 0.0)
	if _dip != _dip_to:
		_dip = move_toward(_dip, _dip_to, _dip_rate * dt)
	if current != null:
		if _current_fade_rate != 0:
			_current_fade = minf(1.0, _current_fade + _current_fade_rate * dt)
			if _current_fade >= 1:
				_current_fade_rate = 0.0
		if current.playback != null:
			current.playback.set_volume(_master_volume() * minf(_current_fade, _end_level(current)))
	if _outgoing != null:
		_outgoing_fade = maxf(0.0, _outgoing_fade + _outgoing_fade_rate * dt)
		if _outgoing.playback != null:
			_outgoing.playback.set_volume(_master_volume() * minf(_outgoing_fade, _end_level(_outgoing)))


## What the radio's volume is now, against the game's (for tests and the mix check).
func master_volume() -> float:
	return _master_volume()


# ---- a link code for the Hub ----

## Asks for a link code with the session's token only, when the player taps; a token near its end is
## renewed first. done.call(answer) runs once on the main thread with {ok: false}, or {ok: true,
## code, link, left_ms}. A new ask replaces one still waiting, which is answered {ok: false}. The code,
## its link and the tap are never stored, logged or sent in an event; the answer says nothing about
## any account.
func link_code(done: Callable) -> void:
	_drop_link()
	_link_done = done
	_link_asked_at = _host.now
	_link_renewed = false
	_link_tick(_host.now)


func _drop_link() -> void:
	if _link_call != null:
		_link_call.cancel()
	_link_call = null
	if _link_done.is_valid():
		_link_answer({"ok": false})


func _link_answer(a: Dictionary) -> void:
	var done := _link_done
	_link_done = Callable()
	_link_call = null
	if done.is_valid():
		done.call(a)


func _link_tick(now: float) -> void:
	if not _link_done.is_valid() or _link_call != null:
		return
	# Never in kids mode; nothing while the radio is stopped or off.
	if kids_mode() or phase == Phase.STOPPED or phase == Phase.OFF or _closing:
		_link_answer({"ok": false})
		return
	if now - _link_asked_at > (SESSION_TIMEOUT_MS + LINK_TIMEOUT_MS) / 1000.0:
		_link_answer({"ok": false})
		return
	if _session_busy():
		return # a session or its renewal is on its way: the ask waits for its token
	# After a failed renewal the token's end is put off (_delay_renewal), not really later: it is
	# renewed again before the ask.
	var fresh := not _token.is_empty() and phase == Phase.RUNNING and not _renewal_delayed \
		and (_session_expires_ms <= 0 or clock.now_ms(now) < _session_expires_ms - 60000)
	if not fresh:
		if _link_renewed or phase != Phase.RUNNING or _token.is_empty():
			_link_answer({"ok": false})
			return
		# A token near its end is renewed before the ask, so the ask isn't refused for it.
		_link_renewed = true
		_start_session(true)
		return
	var body := JSON.stringify(ApiTypes.write("LinkCodeRequest", {"session_token": _token}))
	var holder := [null]
	holder[0] = _http.post_json(_base_url + "/v1/link-codes", body, LINK_TIMEOUT_MS, func(r): _on_link_result(holder[0], r))
	_link_call = holder[0]


func _on_link_result(call, r: Dictionary) -> void:
	if call != _link_call:
		return
	_link_call = null
	# A refusal (403 kids_mode or link_unavailable), a fault or no network: the screen says it
	# couldn't, and nothing else happens.
	if not Http.ok(r) or kids_mode() or phase != Phase.RUNNING:
		_link_answer({"ok": false})
		return
	var body: PackedByteArray = r.body
	var c = ApiTypes.read("LinkCode", JsonUtil.parse(body.get_string_from_utf8()))
	if c == null:
		_link_answer({"ok": false})
		return
	var code := String(c.code)
	var link := String(c.link)
	var ends := ServerClock.parse_ms(String(c.expires_at))
	if not RegEx.create_from_string(LINK_CODE_PATTERN).search(code) or not UrlCheck.is_plain_https(link) or ends <= 0:
		_link_answer({"ok": false})
		return
	# Only the Hub's own host.
	if not Release.is_hub_link(link):
		_link_answer({"ok": false})
		return
	# The server's clock: the device's own may be wrong. A code is never good for more than 10 minutes.
	var left := clampi(ends - clock.now_ms(_host.now), 0, LINK_CODE_MS)
	_link_answer({"ok": true, "code": code, "link": link, "left_ms": left})


# ---- linked to the Hub ----

## This install is linked to a Hub account in this game, as the session or the last return ask said.
## Never in kids mode.
func hub_linked() -> bool:
	return _hub_linked and not kids_mode()


## The Hub's home, as the linked screen's "Open Synxed Hub" opens it.
func hub_open_url() -> String:
	return "https://" + Release.HUB_HOST + "/open"


## The one ask after the game comes back from the Hub: with the session's token only. A 200 sets what
## the row shows; a 429, a 503, a fault or no network keeps what it last knew. done.call() runs once on
## the main thread when the answer is in (or at once when nothing is asked). Nothing is stored, logged
## or sent in an event.
func hub_link_check(done: Callable = Callable()) -> void:
	_drop_hub_ask()
	if kids_mode() or phase != Phase.RUNNING or _closing or _token.is_empty():
		if done.is_valid():
			done.call()
		return
	var body := JSON.stringify(ApiTypes.write("SessionHubLinkRequest", {"session_token": _token}))
	var holder := [null]
	holder[0] = _http.post_json(_base_url + "/v1/sessions/hub-link", body, LINK_TIMEOUT_MS, func(r): _on_hub_ask(holder[0], r, done))
	_hub_ask_call = holder[0]


func _drop_hub_ask() -> void:
	if _hub_ask_call != null:
		_hub_ask_call.cancel()
	_hub_ask_call = null


func _on_hub_ask(call, r: Dictionary, done: Callable) -> void:
	if call != _hub_ask_call:
		return
	_hub_ask_call = null
	if Http.ok(r) and not kids_mode() and phase == Phase.RUNNING:
		var body: PackedByteArray = r.body
		var parsed = JsonUtil.parse(body.get_string_from_utf8())
		# Only an answer that holds the boolean changes anything.
		if typeof(parsed) == TYPE_DICTIONARY and typeof(parsed.get("linked")) == TYPE_BOOL:
			var a = ApiTypes.read("SessionHubLink", parsed)
			if bool(a.linked) != _hub_linked:
				_hub_linked = bool(a.linked)
				session_changed.emit()
	if done.is_valid():
		done.call()


# ---- sessions and queues ----

func _start_session(renew: bool) -> void:
	# What waits goes first, under the session it was made in, still valid: the renewal may say the
	# radio is off, and nothing can be sent under that one.
	if renew and not _token.is_empty() and not _token_refused:
		flush_events()
	_renewing = renew
	_session_asked_for = programme
	_session_parsing_at = _host.now
	if not renew:
		phase = Phase.STARTING
	var body := ApiTypes.write("StartSessionRequest", {
		"game_key": _key, "install_id": saved.install_id(), "platform": PLATFORM, "sdk_version": _sdk_version,
		"station_id": _uuid_or_empty(saved.state.last_station),
		"recently_played": saved.recently_played(clock.age_now_ms(_host.now)),
		"ads_heard_today": ads_counted(),
		# The local day ads_heard_today counts by, sent every time (time zones and summer time change).
		"utc_offset_minutes": _utc_offset(),
		# A renewal keeps the ads' rhythm, as a queue request does. A
		# new session after start() has no rhythm to keep: left out (null), as before.
		"songs_since_ad": _songs_since_ad_for_session(renew),
	})
	# A session starting on a station with a kept resume value and count carries them, so its own queue
	# carries on from the kept place: nothing heard is played again and no Refresh follows. A playlist or show starts
	# as before.
	var sid := String(body.get("station_id", ""))
	var last_kind := String(saved.state.last_kind)
	var pair := {} if sid.is_empty() or last_kind == Programme.PLAYLIST or last_kind == Programme.SHOW else _station_pair(sid)
	if not pair.is_empty():
		body.resume = pair.resume
		if pair.has("played"):
			body.played = pair.played
		body = ApiTypes.write("StartSessionRequest", body) # the contract's own types and fields
		if renew:
			# A renewal's queue carries on by the count, as a queue answer asked with the pair does.
			_session_marks.resumed = true
			_session_marks.played = _played_from(sid)
	var holder := [null]
	var ask := _ask_mark()
	# Whether this call renews goes with its answer: a flag shared by every call could be cleared by
	# another call's answer before this one is applied.
	ask.renew = renew
	# The station whose kept pair this call carried ("" for none).
	ask.resumed_for = sid if not pair.is_empty() else ""
	holder[0] = _http.post_json(_base_url + "/v1/sessions", JSON.stringify(body), SESSION_TIMEOUT_MS, func(r): _on_session_result(holder[0], r, ask))
	_session_call = holder[0]


## A station's resume value and count for a session start: the value of the queue playing when it is this station's,
## else the kept one; with the count this run (or the kept one) has for it. {} when there is none.
func _station_pair(id: String) -> Dictionary:
	var resume := ""
	if queue != null and Programme.of_queue(queue) == Programme.make(Programme.STATION, id):
		resume = String(queue.get("resume", ""))
	if resume.is_empty():
		resume = saved.resume_for(id)
	if resume.is_empty() or resume.length() > 1024 or resume.to_utf8_buffer().size() > 1024:
		return {}
	var out := {"resume": resume}
	var played := _try_played(id, resume)
	if played >= 0:
		out.played = clampi(played, 0, MAX_PLAYED)
	return out


## The device's offset from UTC now, in minutes: on every session start and queue request, never in
## an event (the server writes it on events itself).
func _utc_offset() -> int:
	return clampi(_host.utc_offset_minutes, -840, 840)


static func _uuid_or_empty(s: String) -> String:
	return s if StateKeeper.is_uuid(s) else ""


func _on_session_result(call, r: Dictionary, ask := {}) -> void:
	if call != _session_call:
		return
	_session_call = null
	if r.cancelled or phase == Phase.STOPPED or _closing:
		return
	if not Http.ok(r):
		var code := _session_failure_code(r)
		# The server refused the key or the request: silent and hidden. The game hears the
		# server's own code first.
		# A player the radio refuses as too old (426) can't become newer in this run: off as for a refused key, and
		# nothing more is asked until the game's own stop() and start(). A renewal refused this way stops the music.
		if not r.network_error and not r.no_first_byte and int(r.status) == PLAYER_TOO_OLD_STATUS:
			code = PLAYER_TOO_OLD
		var resumed_for := String(ask.get("resumed_for", ""))
		if not r.network_error and not r.no_first_byte and r.status == 400 and not resumed_for.is_empty() \
				and _error_code(r) == "invalid_resume":
			# The radio refused the station's kept pair: it is forgotten with its count, and the session is started
			# once more without it, on the same station. The next start carries no value, so this can't repeat.
			_forget_resume(resumed_for)
			_start_session(bool(ask.get("renew", false)))
			return
		if not r.network_error and not r.no_first_byte and (r.status == 400 or r.status == 401 or r.status == 403 \
				or int(r.status) == PLAYER_TOO_OLD_STATUS):
			# What waits still goes under the last session that was on (the drain a relaunch brought
			# back, or the session being renewed), as for an off: the radio's answer to that send
			# decides, and a refusal there ends it.
			if not _drain_token.is_empty():
				_go_off(code, false, _drain_token)
			elif not _token.is_empty() and not _token_refused:
				_go_off(code, false, _token, _token_until_wall())
			else:
				_go_off(code)
			return
		# No network or the service is busy: try again with growing gaps. The game hears it
		# once until a session starts, a renewal's failure too.
		_session_error_once(code)
		phase = Phase.RUNNING if _renewing else Phase.RETRYING
		var gap := _session_backoff.fail()
		_retry_at = _host.now + gap
		if _renewing:
			_delay_renewal(gap)
		_renewing = false
		_resync_asked = false
		return
	var body: PackedByteArray = r.body
	var host = _host
	var gen := _generation
	_session_parsing_at = host.now
	host.run_in_background(func():
		var s = ApiTypes.read("Session", JsonUtil.parse(body.get_string_from_utf8()))
		host.post_to_main(func(): _apply_session(s, gen, ask)))


func _apply_session(s, gen := -1, ask := {}) -> void:
	if phase == Phase.STOPPED or _closing or (gen >= 0 and gen != _generation):
		return
	var renew: bool = ask.get("renew", _renewing)
	# A new session may have skips the old one's refusal didn't. A tap's request still on its way (a renewal leaves the
	# queue call running) keeps its mark: its answer or failure settles the tap.
	_shuffle_rested_at = -1
	if not _queue_busy():
		_shuffle_asked_for = null
		_shuffle_row_owed = false
	# A renewal read after the radio went off is never applied to it (_go_off cancelled its call).
	if renew and phase == Phase.OFF:
		return
	_renewing = false
	# Asked before a sleep: its server time and song list are as old as the sleep is long.
	if _slept_since(ask):
		if s != null:
			_apply_removed(s.removed_track_ids) # a takedown is never too old to act on
		# A renewal is asked again by the resync that has just begun; a first start is simply
		# asked again, now.
		if not renew:
			phase = Phase.RETRYING
			_retry_at = _host.now
		return
	if s == null or String(s.session_token).is_empty() or s.queue == null or s.settings == null:
		_session_error_once("bad_response")
		phase = Phase.RUNNING if renew else Phase.RETRYING
		var gap := _session_backoff.fail()
		_retry_at = _host.now + gap
		if renew:
			_delay_renewal(gap)
			_resync_asked = false
		return
	_session_backoff.reset()
	_session_error_sent = false
	_renewal_delayed = false
	_sync_clock(s.server_time)
	var prev_token := "" if _token_refused else _token
	var prev_until := _token_until_wall()
	_token = s.session_token
	_token_refused = false
	# The token's life is measured from its own answer: its end is as far from the clock now as the answer put it from
	# its own server_time, whether or not the clock kept its estimate over that answer.
	_session_expires_ms = ServerClock.parse_ms(s.session_expires_at)
	var answered := ServerClock.valid_ms(String(s.server_time))
	if _session_expires_ms > 0 and answered > 0:
		var life := _session_expires_ms - answered
		_session_expires_ms = clock.now_ms(_host.now) + (maxi(MIN_TOKEN_LIFE_MS, life) if renew else life)
	_token_expires_ms = _session_expires_ms
	# A token already due as it is given: the next queue request may be refused with it.
	var ends := ServerClock.parse_ms(s.session_expires_at)
	if answered > 0 and ends > 0 and ends <= answered:
		_due_sessions += 1
	is_test = s.test
	settings = settings_defaults(s.settings)
	_skips_from_start = -1
	if settings.kids_mode:
		_latch_kids()
	# Each session says it anew: absent (an old radio, no answer in time) is not linked.
	_hub_linked = bool(s.hub_linked) and not kids_mode()
	# The session says the radio is off for this game.
	if not settings.radio_on:
		# A renewal that says off: what waits goes under the session it was made in, still valid. A
		# start that says off (the off retry, a relaunch) keeps the drain it had: only a session that
		# is on replaces it.
		var reason: String = settings.radio_off_reason if not String(settings.radio_off_reason).is_empty() else "radio_off"
		if renew and not prev_token.is_empty():
			_go_off(reason, true, prev_token, prev_until)
		else:
			_go_off(reason, true, _drain_token)
		return
	# This session is the one that is on now: what waits goes under it, and it is saved with the
	# events, so a game ended now and switched off before it opens again still sends them.
	_drain_token = ""
	event_log.set_drain(_token, _token_until_wall())
	_off_by_switch = false
	stations = s.stations
	playlists = s.playlists
	shows = s.shows
	if _cache_door != null:
		# The cache is read only with this session's key. It is opened off the main thread, with
		# this session's settings; until it is, nothing is read from it.
		_cache_opening_since = _host.now
		_cache_door.open_async(String(s.cache_key), event_log.key_tag, _on_cache_open)
	_apply_removed(s.removed_track_ids)
	if _cache != null:
		_prepare_cache()
	var first := phase != Phase.RUNNING
	phase = Phase.RUNNING
	if first:
		_next_events_at = _host.now + maxf(10.0, float(settings.events_interval_seconds))
		var e := _event("session_started")
		e.station_id = s.queue.station_id
		event_log.add(e)
	# Start playing, or start quiet until the game or the player starts it.
	if not _start_decided:
		_start_decided = true
		if not settings.starts_on:
			_held = true
			_held_at_start = true
	# A switch the session's own queue says it charged is one of the hour's skips, used or not.
	if s.queue != null and Programme.kind_of(Programme.of_queue(s.queue)) == Programme.PLAYLIST \
			and bool(s.queue.get("switch_charged", false)):
		_count_charge(s.server_time)
		saved.save_state()
	# A playlist or show playing keeps its own queue on a renewal. So does anything the player
	# tuned (or a row lined up that started) while the renewal was on its way: its queue was asked
	# for the programme playing when it went out, and must never take the player's choice back.
	var keep_own := renew and queue != null and not programme.is_empty() \
		and (Programme.kind_of(programme) != Programme.STATION or programme != _session_asked_for)
	# A session's own queue of a station with a kept resume value is taken, but not its resume value: a session can't
	# send the kept one, so one refresh below sends it, with its count.
	var own := Programme.of_queue(s.queue)
	# A session that carried the station's kept pair answered from the kept place: its queue and its value are taken as
	# any station answer's, and no Refresh follows.
	var carried: bool = not String(ask.get("resumed_for", "")).is_empty() and String(ask.resumed_for) == Programme.id_of(own)
	var held := Programme.kind_of(own) == Programme.STATION and not carried and not saved.resume_for(Programme.id_of(own)).is_empty()
	var taken := false
	if not keep_own and ((pending.is_empty() and waiting.is_empty()) or queue == null or programme.is_empty()):
		var mode := Mode.REFRESH if renew and Programme.of_queue(s.queue) == programme else Mode.CHANGE
		# A renewal's queue is taken as a queue call's is (the slot waiting is kept, and
		# songs started meanwhile are passed), since it was asked for with the same rhythm.
		# The session's own queue is an answer: a failed request's wait ends, as when a queue call's answer lands.
		_queue_failed_until = -INF
		var queue_marks := _request_marks()
		_use_marks(_session_marks)
		# A renewal that brings another station (the one asked for is no longer offered) is the
		# server's change, not the player's: no station_changed, and the song playing finishes.
		_held_resume_for = Programme.id_of(own) if held else ""
		_adopt_queue(s.queue, mode, renew, renew and mode == Mode.CHANGE)
		_held_resume_for = ""
		taken = true
		if _queue_busy():
			_use_marks(queue_marks) # the queue request on its way keeps its own
	# After a sleep, a renewal whose own queue wasn't taken (a playlist or show keeps its own, or a
	# change or a row is on its way): the session is fresh; the song list is asked for next.
	if _resync and renew:
		_resync_asked = false
		_resync_renewed = true
	# A playlist or show chosen in an earlier run is tuned in again.
	if first and pending.is_empty():
		var last := Programme.make(saved.state.last_kind, saved.state.last_id)
		if not last.is_empty() and Programme.kind_of(last) != Programme.STATION and last != programme and offers(last):
			pending = last
			_shuffle_before_away = null # not the listener's tap away: nothing to put back
			_away_recorded = false
			_request_queue(last, Mode.CHANGE)
	# A new session (and so a relaunch, or the game's stop() and start()) on a station with a kept resume value is
	# followed by one refresh for the station with that value and its count, carried over the session's queue as a
	# refill is. The session's queue plays meanwhile.
	# Once per kept value in a run: a radio that takes sessions but refuses the queue (401, so a renewal) never sets
	# off session after session; the station's own refills still send the value.
	var kept := saved.resume_for(Programme.id_of(own))
	if taken and held and programme == own and pending.is_empty() and waiting.is_empty() and not _queue_busy() \
			and _followed_up.get(own, "") != kept:
		_followed_up[own] = kept
		_queue_refresh_done = true
		_request_queue(own, Mode.REFRESH)
	session_changed.emit()
	if first:
		ready.emit()


## What a request counts its answer against: the songs and slots started when it was asked, how far
## the programme had played, and whether it asked for the due slot first. Each request keeps its own,
## so a renewal and a queue request on their way together never take each other's.
func _request_marks() -> Dictionary:
	return {"songs": _songs_started_at_request, "slots": _slots_reached_at_request, "played": _played_at_request, "drop": _drop_due_slot,
		"resumed": _resumed_at_request}


func _use_marks(m: Dictionary) -> void:
	if m.is_empty():
		return
	_songs_started_at_request = m.songs
	_slots_reached_at_request = m.slots
	_played_at_request = m.played
	_drop_due_slot = m.drop
	_resumed_at_request = bool(m.get("resumed", false))


## A renewal's songs_since_ad, with its own marks kept for its answer (the queue's are left as
## they are). A first start sends none.
func _songs_since_ad_for_session(renew: bool):
	_session_marks = {}
	if not renew:
		# A first start sends the rhythm a relaunch brought back; none otherwise.
		return mini(2, songs_since_ad) if _rhythm_restored else null
	var queue_marks := _request_marks()
	var n := _songs_since_ad_to_send()
	# What starts while the renewal is on its way is counted against its answer, as for a queue.
	_session_marks = {"songs": _songs_started, "slots": _slots_reached, "played": _played_at_request, "drop": _drop_due_slot, "resumed": false}
	_use_marks(queue_marks)
	return n


## The device slept: the queue may be hours old. What plays now carries on; nothing new starts
## until a renewed session and a fresh queue are applied.
func _resync_after_sleep() -> void:
	_resync = true
	_held_change = null # asked before the sleep: the change is asked for again once the session is fresh
	_sleeps += 1
	_resync_renewed = false
	_resync_asked = false
	_session_backoff.reset()
	_queue_backoff.reset()
	_queue_retry_at = minf(_queue_retry_at, _host.now)
	_queue_failed_until = -INF
	# A call on its way across the sleep may hold a connection the sleep broke, timed on the clock
	# that stopped: it is cancelled, so the renewal goes now (its answer would be dropped anyway).
	# A first session on its way is left to answer: nothing plays before it, and a stale one is asked
	# again (_slept_since).
	if _session_call != null and _renewing:
		_session_call.cancel()
		_session_call = null
		_renewing = false
	if _queue_call != null or _queue_busy():
		# A tap's request cut off by the sleep may have reached the radio, whose record then holds the tapped order: its
		# mark is carried onto the resync's playlist request, which asks in that order (nothing charged back) and settles
		# the tap as its own answer would.
		_shuffle_carried = _shuffle_asked_for
		_shuffle_carried_for = _queue_call_programme
		_cancel_queue_call()
		_queue_call = null
	_resync_renew()


## Both clocks and the sleeps seen, for a request going out now.
func _ask_mark() -> Dictionary:
	var m := ServerClock.mark(_host.now, _host.wall_ms)
	m.sleeps = _sleeps
	return m


## Before an answer is applied: the clocks are read first, since on waking the answer can arrive
## before the next tick has seen the sleep, and applying it would put the server's time back by the
## length of the sleep. True when the answer was asked for before a sleep and must be dropped.
func _slept_since(ask: Dictionary) -> bool:
	if ask.is_empty():
		return false
	_observe_clock(_host.now)
	var jumped := clock.take_sleep()
	var slept := int(ask.sleeps) == _sleeps and ServerClock.slept_since(ask, _host.now, _host.wall_ms)
	if phase != Phase.RUNNING:
		return slept
	if jumped or slept:
		_resync_after_sleep()
	return int(ask.sleeps) != _sleeps


func _resync_renew() -> void:
	# A renewal on its way, or one whose answer is being read (it may have come in the frame the
	# device woke), is answered first: never a second renewal beside it. The next tick asks.
	if _session_busy() or _queue_busy():
		return
	_start_session(true)
	_resync_asked = true


## The songs started since the last ad slot, 0 or 1, as a request sends it; a slot reached or
## waiting counts as the last.
##
## A slot that was due in a queue that has expired can't be carried (its fill is as old as its
## queue): the request sends 2, so the new queue's first slot comes first, and the
## old slot is left out when the answer is applied. Called once per request, which it marks.
func _songs_since_ad_to_send() -> int:
	_drop_due_slot = false
	if _ad_run != null:
		return 0
	if _next_slot() != null:
		if _due_slot_expired():
			_drop_due_slot = true
			return 2
		return 0
	# The song playing counts: the new list starts after it. Skipped before it is heard, the slot that
	# list puts next is held at the real advance (_hold_too_soon_slot).
	return mini(1, _songs_since_ad_with_current())


## The slot next waits in a queue whose valid_until has passed.
func _due_slot_expired() -> bool:
	return _ad_run == null and _next_slot() != null and queue != null and clock.synced \
		and clock.now_ms(_host.now) >= _valid_until_ms


func _delay_renewal(gap_seconds: float) -> void:
	_renewal_delayed = true
	_session_expires_ms = clock.now_ms(_host.now) + 60000 + int(gap_seconds * 1000)


## A song of a playlist, show or station passed over still counts as played.
func _passed_over() -> void:
	if not programme.is_empty():
		var id := Programme.id_of(programme)
		if not _held_queue_of(id):
			_keep_played(id, _played_from(id) + 1, _resume_of_queue_for(id))


## The track of the first song in a list of queue items, or "".
static func _head_track(items: Array) -> String:
	for it in items:
		if it != null and it.get("type") == "song" and it.get("song") is Dictionary:
			return String(it.song.get("track_id", ""))
	return ""


## The queue playing is a session's own queue of this station, taken while the station had a kept resume value.
func _held_queue_of(id: String) -> bool:
	return queue != null and bool(queue.get(HELD_SESSION_QUEUE, false)) and Programme.id_of(Programme.of_queue(queue)) == id


## The programme whose last queue a song started counts in: its playlist, show or station.
static func _counted_in(item) -> String:
	if not item.playlist_id.is_empty():
		return item.playlist_id
	if not item.show_id.is_empty():
		return item.show_id
	return item.station_id


## What the player counted from the last queue of a playlist or show: this run's count, or, after a
## relaunch (or the game's stop() and start()), the count kept with that queue's resume value.
func _played_from(id: String) -> int:
	return maxi(0, _try_played(id, saved.resume_for(id)))


## This run's count, else the one kept with this resume value; -1 when there is none.
func _try_played(id: String, resume: String) -> int:
	if id.is_empty():
		return -1
	if _played.has(id):
		return _played[id]
	return saved.played_for(id, resume)


## Counts a playlist's or show's songs from its last queue, and keeps the count on the device with that
## queue's resume value, so a relaunch sends it and the radio carries on where the player was.
func _keep_played(id: String, played: int, resume: String, save := true) -> void:
	_played[id] = played
	saved.set_played(id, resume, played, save)


## The resume value of the queue playing, when it is this playlist's, show's or station's.
func _resume_of_queue_for(id: String) -> String:
	if queue != null and Programme.id_of(Programme.of_queue(queue)) == id:
		return String(queue.get("resume", ""))
	return ""


## A queue call cancelled or replaced: a refresh it carried is asked for again, and an answer
## already being parsed for it is dropped.
## A queue call is out, or its answer is still being read. A read that never comes back (a
## worker that failed) stops counting after the call's own timeout, so nothing waits on it for good.
func _queue_busy() -> bool:
	if _queue_call != null:
		return true
	return _queue_parsing_gen >= 0 and _queue_parsing_gen == _queue_generation \
		and _host.now - _queue_parsing_at < QUEUE_TIMEOUT_MS / 1000.0


## A renewal's token said to live less than this is taken to live this long (a later 401 renews it), so a broken
## answer can't have the radio renew again and again.
const MIN_TOKEN_LIFE_MS := 90000
## Clock moves made while the cache wasn't open yet, for its play times once it is.
var _cache_shift_pending := 0


## How far the clock reads ahead by its answers since the run's first (negative: behind), wall steps the radio confirmed
## left out; while that (with the steps not yet confirmed) is ahead, the last stamp before it read ahead, after which
## waiting events may be up to that far ahead (0: it reads true); and whether the run's first answer, far ahead of the
## device's own date, opened it.
var _run_off_ms := 0
var _ahead_from_ms := 0
var _ahead_first := false
## The window was opened by a wall step alone, which the next answer settles: should that answer move the clock on far
## ahead, the window starts again from there, so the events stamped at the true time since a sleep never move.
var _ahead_step := false
## How far ahead of the device's own date the run's first answer must be to be taken as one that reads ahead.
const AHEAD_SLACK_MS := 300000


## The clocks read each tick (ServerClock.observe). A wall step that moves the clock on by more than a minute, while it
## doesn't read ahead already, marks where it began: should the next answer take it back (a device clock set forward),
## the events stamped since move back with it; a sleep the answer confirms closes it again.
func _observe_clock(now: float) -> void:
	var before := clock.now_ms(now)
	clock.observe(now, _host.wall_ms)
	if before > 0 and _ahead_from_ms == 0 and clock.now_ms(now) - before > ServerClock.JUMP_MS:
		_ahead_from_ms = maxi(_last_stamp_ms, before)
		_ahead_step = true


## Syncs the clock to an answer's server_time (ServerClock.sync). When it moves, everything stamped with it moves too:
## the stored skips (so no skip limit is lifted, and Shuffle's rest, which waits on them, keeps its own hour), the songs
## played, the idents' times, the cache's play times, and the token's end.
func _sync_clock(server_time) -> void:
	var before := clock.now_ms(_host.now)
	var unconfirmed := clock.unconfirmed_ms()
	var shift: int = clock.sync(String(server_time) if server_time != null else "", _host.now)
	# The events' stamp floor never stays ahead of the clock: once a far-ahead answer (or a wall step taken back) is
	# put right, the next events are stamped at the clock again, not at the floor it left.
	# Whatever the shift, as a step taken back moves no stamp (shift 0) yet the clock came down. A
	# floor under a second ahead is this frame's own order (each event 1 ms after the last): it stays, so an answer
	# landing mid-frame never lets the next event share a millisecond with, or sort before, one already stamped.
	var stamp_now := clock.now_ms(_host.now)
	if stamp_now > 0 and _last_stamp_ms > stamp_now + 1000:
		_last_stamp_ms = stamp_now
	var moved := stamp_now - before if before > 0 and stamp_now > 0 else 0
	if before <= 0 and stamp_now > 0:
		_first_answer(stamp_now)
	elif moved > ServerClock.JUMP_MS:
		_ahead_on(moved, before)
	elif moved < -ServerClock.JUMP_MS:
		_put_back(moved, unconfirmed, stamp_now)
	if stamp_now > 0 and ServerClock.valid_ms(String(server_time) if server_time != null else "") > 0:
		_ahead_step = false # the answer settled the wall steps (one the clock refused settles nothing)
	# Wall steps the answer didn't take back were a sleep, true time: the clock reads ahead only by its answers now.
	if _run_off_ms <= 0 and not _ahead_first:
		_ahead_from_ms = 0
	# Under a second is the answers' own noise: nothing is moved (or saved) for it.
	if absi(shift) < 1000:
		return
	saved.shift_clock(shift, clock.now_ms(_host.now))
	if _cache != null:
		_cache.shift_clock(shift)
	else:
		_cache_shift_pending += shift # applied when the cache opens, before it is pruned
	if _session_expires_ms > 0:
		_session_expires_ms += shift
	if _token_expires_ms > 0:
		_token_expires_ms += shift


## The run's first answer: the clock is taken as true, unless it is far ahead of the device's own date, which opens the
## window as a jump ahead would, mended only by an answer that agrees with that date.
func _first_answer(now_ms: int) -> void:
	_run_off_ms = 0
	_ahead_from_ms = 0
	_ahead_first = false
	_ahead_step = false
	var device := int(_host.wall_ms)
	if device > 0 and now_ms > device + AHEAD_SLACK_MS:
		_run_off_ms = now_ms - device
		_ahead_from_ms = maxi(_last_stamp_ms, device)
		_ahead_first = true


## An answer moved the clock on by more than a minute. It reads ahead from here when it didn't before (a move on that only
## brings a clock that read behind back to the true time isn't one ahead); a window the first answer opened gives way to
## this one when the clock also reads ahead of the device's own date (that answer was true after all).
func _ahead_on(moved: int, before: int) -> void:
	var from := maxi(_last_stamp_ms, before)
	if _ahead_first:
		if clock.now_ms(_host.now) > int(_host.wall_ms) + AHEAD_SLACK_MS:
			_ahead_first = false
			_run_off_ms = moved
			_ahead_from_ms = from
		else:
			_run_off_ms += moved
		return
	var off_before := _run_off_ms
	_run_off_ms += moved
	if _run_off_ms > ServerClock.JUMP_MS and off_before <= ServerClock.JUMP_MS and (_ahead_from_ms == 0 or _ahead_step):
		_ahead_from_ms = from


## Put back by more than a minute: the events still waiting that were stamped since the clock first read ahead move back
## by as much, but never by more than it read ahead (its answers' lead and the wall steps not yet confirmed), so no event
## stamped at the true time is moved into the past by an answer far behind; in their order, and the next stamp comes
## after them, the end of the song that was playing among them. A
## device clock set forward and taken back is included (events were stamped with it, unlike the skips). A batch already
## in flight keeps its stamps. One answer may take back only part: the window stays until it is all taken back.
func _put_back(moved: int, unconfirmed: int, now_ms: int) -> void:
	var lead := maxi(0, _run_off_ms) + unconfirmed
	var by := maxi(moved, -lead)
	var agrees := not _ahead_first or absi(now_ms - int(_host.wall_ms)) <= AHEAD_SLACK_MS
	if _ahead_from_ms > 0 and by < 0 and agrees:
		var last := event_log.move_back(by, _ahead_from_ms)
		if last > 0:
			_last_stamp_ms = maxi(_last_stamp_ms, last)
	if _ahead_first:
		_ahead_first = false
		_run_off_ms = 0
	else:
		# What the answer took back beyond the wall steps comes off the answers' lead.
		_run_off_ms += mini(0, moved + unconfirmed)


## A session call is out, or a renewal's answer is still being read (_renewing lasts until it is
## applied or refused): nothing is asked with the old token meanwhile.
func _session_busy() -> bool:
	if _session_call != null:
		return true
	if not _renewing:
		return false
	if _host.now - _session_parsing_at < SESSION_TIMEOUT_MS / 1000.0:
		return true
	# The renewal's read never came back: it no longer blocks, and the session is renewed again.
	_renewing = false
	return false


## The ads heard today, and those that will be heard before a new queue's own: the ad playing now (it's
## counted on the device only when it ends), an ad slot being filled, and the old queue's slot waiting in
## front with a fill. None waiting in kids mode.
func ads_counted() -> int:
	var n: int = saved.ads_heard_today()
	if current != null and current.kind == PlayItem.Kind.AD:
		n += 1
	if not kids_mode():
		if _ad_run != null and not _ad_run.done:
			n += 1
		var slot = _next_slot()
		if slot != null and not (slot.ad_slot.fill as Array).is_empty():
			n += 1
	return mini(1000, n)


func _cancel_queue_call(count_charge := true) -> void:
	# A playlist call the radio may have served and charged lands in the background, and only its switch_charged is
	# counted (never applied): a playlist answer's charge is always counted.
	var fresh := []
	for e in _draining_gens:
		if _host.now - float(e[1]) < QUEUE_TIMEOUT_MS / 1000.0:
			fresh.append(e)
	_draining_gens = fresh
	var drain := count_charge and _queue_call_playlist
	if _queue_call != null:
		if drain:
			_draining.append([_queue_call, saved.key_tag])
		else:
			_queue_call.cancel()
	elif drain and _queue_busy():
		_draining_gens.append([_queue_generation, _host.now, saved.key_tag])
	_shuffle_asked_for = null
	_shuffle_row_owed = false
	_queue_generation += 1
	_queue_refresh_done = false


func _request_queue(p: String, mode: Mode) -> void:
	if _token.is_empty() or p.is_empty():
		return
	if _queue_busy():
		if mode == Mode.REFRESH:
			return
		_cancel_queue_call()
		_queue_call = null
	_queue_mode = mode
	_queue_generation += 1
	var id := Programme.id_of(p)
	var kind := Programme.kind_of(p)
	var req := {
		"session_token": _token,
		"recently_played": saved.recently_played(clock.age_now_ms(_host.now)),
		"ads_heard_today": ads_counted(),
		"utc_offset_minutes": _utc_offset(),
	}
	# A playlist or show is asked for by ID, with Shuffle and the resume value its last queue gave.
	match kind:
		Programme.STATION:
			req.station_id = id
		Programme.PLAYLIST:
			req.playlist_id = id
			req.shuffle = saved.state.shuffle
		_:
			req.show_id = id
	# A station sends its resume value and count as a playlist or show does.
	var resume := ""
	if mode == Mode.REFRESH and queue != null and Programme.of_queue(queue) == p and not String(queue.get("resume", "")).is_empty():
		resume = String(queue.resume)
	else:
		resume = saved.resume_for(id)
	if not resume.is_empty() and resume.length() <= 1024 and resume.to_utf8_buffer().size() <= 1024:
		req.resume = resume
		# How far the player got in the last queue for it, only with its resume value.
		# After a relaunch, the count kept with that resume value.
		var played := _try_played(id, resume)
		if played >= 0:
			req.played = clampi(played, 0, MAX_PLAYED)
	_resumed_at_request = req.has("resume")
	_played_at_request = _played_from(id)
	_songs_started_at_request = _songs_started
	_slots_reached_at_request = _slots_reached
	req.songs_since_ad = _songs_since_ad_to_send()
	var marks := _request_marks()
	marks.ask = _ask_mark()
	# The shuffle this request carries, so its answer (or failure) settles a tap's switch.
	if kind == Programme.PLAYLIST:
		marks.shuffle = bool(req.shuffle)
	var body := ApiTypes.write("QueueRequest", req)
	var holder := [null]
	holder[0] = _http.post_json(_base_url + "/v1/sessions/queue", JSON.stringify(body), QUEUE_TIMEOUT_MS,
		func(r): _on_queue_result(holder[0], r, mode, p, marks))
	_queue_call = holder[0]
	_queue_call_playlist = kind == Programme.PLAYLIST
	# After a sleep, the first playlist request carries the mark of the tap the sleep cut off.
	_queue_call_programme = p
	if _shuffle_carried != null and p == _shuffle_carried_for:
		if bool(req.shuffle) == bool(_shuffle_carried):
			_shuffle_asked_for = _shuffle_carried
		_shuffle_carried = null


## A playlist call given up while on its way has landed: a switch its answer says was charged is counted.
func _count_drained(r: Dictionary, tag: String, ask := {}) -> void:
	if r.cancelled or not Http.ok(r) or _closing:
		return
	var body: PackedByteArray = r.body
	var host = _host
	host.run_in_background(func():
		var q = ApiTypes.read("QueueResponse", JsonUtil.parse(body.get_string_from_utf8()))
		host.post_to_main(func(): _count_drained_answer(q, tag, ask)))


## A given-up playlist call's answer: a switch it says was charged is one of its own game key's skips, whatever happened
## since (a tune, a sleep, the radio going off, the game's stop() and start()). Dropped only when another game key has
## started since, whose skips are its own.
func _count_drained_answer(q, tag: String, ask := {}) -> void:
	if tag != saved.key_tag or _closing:
		return
	if q == null or q.queue == null or Programme.kind_of(Programme.of_queue(q.queue)) != Programme.PLAYLIST:
		return
	if bool(q.queue.get("switch_charged", false)):
		_count_charge(q.server_time, ask)
		saved.save_state()


## A switch the radio charged counts as one of the hour's skips, stamped when the radio charged it (the answer's own
## server_time, never later than the clock): a device clock set forward while it was out moves no charge. Given the
## request's ask mark, the stamp is never earlier than when it was asked, on the clock as it reads now: at most its
## timeout before now, and further back only by a sleep (or a wall step) since. So a charge landing while another answer
## has the clock far ahead counts in the hour, and moves with the clock when it is put right; one asked before a sleep
## keeps its own time. Stamps are pruned against the clock the radio has confirmed.
func _count_charge(answered_at, ask := {}) -> void:
	var now := clock.now_ms(_host.now)
	var at := ServerClock.valid_ms(String(answered_at)) if answered_at != null else 0
	if at > 0 and now > 0:
		at = mini(at, now)
		if ask.has("m") and ask.has("w"):
			var since_ms := maxi(0, int((_host.now - float(ask.m)) * 1000.0))
			var stepped_ms := maxi(0, int(_host.wall_ms) - int(ask.w) - since_ms)
			at = maxi(at, now - mini(since_ms, QUEUE_TIMEOUT_MS) - stepped_ms)
	else:
		at = clock.age_now_ms(_host.now)
	saved.add_skip(at, clock.age_now_ms(_host.now))


func _on_queue_result(call, r: Dictionary, mode: Mode, asked: String, marks := {}) -> void:
	if call != _queue_call:
		# Ignored, but for the charge of a playlist call let land for it.
		for i in _draining.size():
			if call != null and _draining[i][0] == call:
				var tag: String = _draining[i][1]
				_draining.remove_at(i)
				_count_drained(r, tag, marks.get("ask", {}))
				break
		return
	_queue_call = null
	if r.cancelled or phase == Phase.STOPPED or _closing:
		return
	if not Http.ok(r):
		if r.status == 400 and bool(marks.get("resumed", false)) and _error_code(r) == "invalid_resume":
			# The radio refused the resume value of a station, playlist or show. It is forgotten with its count (from
			# the queue playing too), and the source is asked for once more without them; it stays the one playing.
			# The second request carries no value, so the refused one is never sent twice.
			_forget_resume(Programme.id_of(asked))
			# Only while it is still wanted: a change or a row replaced meanwhile isn't asked for again.
			if (mode == Mode.CHANGE and pending == asked) or (mode == Mode.DEFERRED and waiting == asked) \
					or (mode == Mode.REFRESH and programme == asked):
				# A Shuffle tap this request carried isn't lost: the retry asks in the choice as it is now (the tap's,
				# or a tap's held behind it) and is marked as the tap's, so its answer or failure settles the tap.
				var sent = marks.get("shuffle")
				var tap = _shuffle_asked_for if _shuffle_asked_for != null and sent != null and sent == _shuffle_asked_for else null
				_request_queue(asked, mode)
				if tap != null and _queue_call != null and _shuffle_held != null:
					# A tap held behind this one already set the choice the retry carries, so nothing more waits. In
					# the tap's order it is still the tap's. Back in the order before the tap, it asks no switch: it
					# isn't marked, so its failure puts nothing back to the order no request reached the radio with.
					_shuffle_asked_for = tap if bool(saved.state.shuffle) == bool(tap) else null
					_shuffle_held = null
					_shuffle_held_before = null
				elif tap != null and _queue_call != null:
					_shuffle_asked_for = tap
				elif tap != null:
					_shuffle_ask_lost(tap)
			else:
				_shuffle_ask_lost(marks.get("shuffle"))
			return
		_shuffle_ask_lost(marks.get("shuffle"))
		if r.status == 401:
			# Asked again with the renewed token.
			_token_refused = true
			_queue_refresh_done = false
			_early_refresh_for = 0
			# A station, playlist or show renews at most once before a song starts (or the listener taps): a second
			# refusal waits. Once nothing is left to start, the next refill after that wait may renew once more. So
			# the radio is asked at the queue's growing gaps, never session after session, and nothing is left silent
			# for good.
			if _due_sessions >= 1 and not (_due_held and mode == Mode.REFRESH and _songs_ahead() == 0):
				_due_held = true
				_queue_failed()
				return
			_due_held = false
			_due_sessions = 1
			if not _session_busy():
				_start_session(true)
			return
		if (r.status == 404 or (r.status == 400 and Programme.kind_of(asked) != Programme.STATION)) \
				and mode == Mode.REFRESH and asked == programme:
			# The game no longer offers what plays (404), or the radio no longer takes its resume
			# value (400): asking again would leave the radio silent for good. It is dropped, and a
			# renewal brings the session's station next.
			_drop_programme()
			return
		if r.status == 404 and mode != Mode.REFRESH:
			if mode == Mode.CHANGE and pending == asked:
				# The change is dropped and what plays plays on, as after a tap back.
				_undo_change(true)
			if mode == Mode.DEFERRED and waiting == asked:
				waiting = ""
			_queue_refresh_done = false
			# Nothing plays any more (what played was dropped meanwhile): a renewal brings the station.
			if programme.is_empty() and not _session_busy():
				_start_session(true)
			return
		if r.status == 400 and mode != Mode.REFRESH and Programme.kind_of(asked) != Programme.STATION:
			saved.set_resume(Programme.id_of(asked), "")
		_queue_failed()
		_queue_refresh_done = false
		return
	var body: PackedByteArray = r.body
	var host = _host
	var gen := _queue_generation
	_queue_parsing_gen = gen
	_queue_parsing_at = _host.now
	host.run_in_background(func():
		var raw: Variant = JsonUtil.parse(body.get_string_from_utf8())
		var q = ApiTypes.read("QueueResponse", raw)
		# Settings are taken only when the answer really carries them (typed defaults read radio_on
		# as false, which would switch the radio off).
		var has_settings: bool = typeof(raw) == TYPE_DICTIONARY and typeof(raw.get("settings")) == TYPE_DICTIONARY and typeof(raw.settings.get("radio_on")) == TYPE_BOOL
		host.post_to_main(func(): _apply_queue_response(q, mode, asked, gen, has_settings, marks)))


func _apply_queue_response(q, mode: Mode, asked: String, gen := -1, has_settings := true, marks := {}) -> void:
	if gen >= 0 and gen == _queue_parsing_gen:
		_queue_parsing_gen = -1
	# An answer given up while it was being read: only the switch it says was charged is counted.
	var drained := -1
	for i in _draining_gens.size():
		if int(_draining_gens[i][0]) == gen:
			drained = i
	if gen >= 0 and drained >= 0:
		var tag: String = _draining_gens[drained][2]
		_draining_gens.remove_at(drained)
		_count_drained_answer(q, tag, marks.get("ask", {}))
		return
	if phase != Phase.RUNNING or _closing or (gen >= 0 and gen != _queue_generation):
		return
	# Asked before a sleep: dropped. What was asked for (a change, a row) stays waiting and is
	# asked again once the session is fresh.
	if _slept_since(marks.get("ask", {})):
		var slept_got := Programme.of_queue(q.queue) if q != null and q.queue != null else ""
		if slept_got == asked and Programme.kind_of(slept_got) == Programme.PLAYLIST:
			# The radio served it all the same: its order is what its record now holds, so it is
			# recorded (a switch counted) and the request asked again carries it.
			var plays := bool(q.queue.get("shuffle", false))
			_take_shuffle_answer(plays, bool(q.queue.get("switch_charged", false)), marks.get("shuffle"), q.server_time,
				marks.get("ask", {}))
			saved.state.shuffle = plays
			saved.save_state()
		else:
			_shuffle_ask_lost(marks.get("shuffle"))
		_queue_refresh_done = false
		if q != null:
			_apply_removed(q.removed_track_ids) # a takedown is never too old to act on
		return
	if q == null or q.queue == null:
		_shuffle_ask_lost(marks.get("shuffle"))
		_queue_failed()
		_queue_refresh_done = false
		return
	# A queue answered: the wait after a failure is over.
	_queue_failed_until = -INF
	_sync_clock(q.server_time)
	# The answer's takedowns and settings hold whatever it was asked
	# for, so a late answer for a programme left meanwhile still carries them.
	var skips := -1
	if q.settings != null and has_settings:
		var skips_now := int(settings.skips_per_hour)
		settings = settings_defaults(q.settings)
		# The limit follows the songs of the queue it came with: what is only lined up, or waits for its first song,
		# brings it when that starts, not while the song before it plays.
		skips = int(settings.skips_per_hour)
		if (mode != Mode.REFRESH and Programme.of_queue(q.queue) == asked) or _skips_from_start >= 0:
			settings.skips_per_hour = skips_now
			if mode == Mode.REFRESH:
				_skips_from_start = skips
		if _cache != null:
			_cache.days = int(settings.cache_days)
		if settings.kids_mode:
			_latch_kids()
		if not settings.radio_on:
			# A queue answer that says off leaves the session on: what waits goes under it.
			_go_off(settings.radio_off_reason if not String(settings.radio_off_reason).is_empty() else "radio_off", true, _token,
				_token_until_wall())
			return
	_apply_removed(q.removed_track_ids)
	var got := Programme.of_queue(q.queue)
	if got != asked:
		_shuffle_ask_lost(marks.get("shuffle"))
		return
	# Every playlist answer the radio gave was served, used here or not (held for Add to Queue, replaced
	# by a tap): a switch it says it charged is counted, and only that.
	if Programme.kind_of(got) == Programme.PLAYLIST:
		_take_shuffle_answer(bool(q.queue.get("shuffle", false)), bool(q.queue.get("switch_charged", false)), marks.get("shuffle"),
			q.server_time, marks.get("ask", {}))
	if mode == Mode.CHANGE and pending != asked:
		return
	if mode == Mode.DEFERRED and waiting != asked:
		return
	if mode == Mode.REFRESH and programme != asked:
		return
	if not q.queue.items.is_empty():
		_queue_backoff.reset()
	if mode == Mode.DEFERRED:
		_waiting_queue = q.queue
		_waiting_skips = skips
		session_changed.emit()
		return
	if mode == Mode.CHANGE and ad_playing() and not _resync:
		# A change goes ahead when the sound changes: during an ad (or a slot being filled) that is the ad's end. Its
		# queue is held aside and the queue playing kept, so a tap back before then undoes the whole change.
		_held_change = {"queue": q.queue, "marks": marks, "skips": skips}
		session_changed.emit()
		return
	_use_marks(marks)
	_adopt_queue(q.queue, mode, true)
	if mode == Mode.CHANGE:
		_take_skips(skips)


## The skip limit of a queue just taken up: at once with nothing playing, else as its first song starts.
func _take_skips(skips: int) -> void:
	if skips < 0:
		return
	_skips_from_start = skips
	if current == null:
		_apply_skips()


func _apply_skips() -> void:
	if _skips_from_start >= 0:
		settings.skips_per_hour = _skips_from_start
		_skips_from_start = -1


## A resume value the radio refused, forgotten with its count, from the device and from the queue playing.
func _forget_resume(id: String) -> void:
	saved.set_resume(id, "")
	_played.erase(id)
	if queue != null and Programme.id_of(Programme.of_queue(queue)) == id:
		queue["resume"] = ""


## What plays is no longer offered: forgotten (its resume value and the saved choice), what is left
## of its list is dropped but for an ad slot under way or waiting next, and a renewal brings the
## session's station, as the server's change (the song playing finishes; no station_changed).
func _drop_programme() -> void:
	var p := programme
	var id := Programme.id_of(p)
	# A station's resume value goes with it as a playlist's does.
	saved.set_resume(id, "")
	_played.erase(id)
	var st: Dictionary = saved.state
	if st.last_id == id:
		st.last_kind = ""
		st.last_id = ""
	if st.last_station == id:
		st.last_station = ""
	saved.save_state()
	if queue != null:
		var keep := []
		var ad_at := -1
		if _ad_run != null and _ad_run_index >= 0 and _ad_run_index < queue.items.size():
			keep.append(queue.items[_ad_run_index])
			ad_at = 0
		var slot = _next_slot()
		if slot != null:
			keep.append(slot)
		# A kept slot still names the programme whose list made it.
		for i in keep.size():
			if not keep[i].has(SLOT_FROM):
				keep[i] = keep[i].duplicate()
				keep[i][SLOT_FROM] = p
		queue.items = keep
		next_index = keep.size() - (1 if slot != null else 0)
		_ad_run_index = ad_at
	if _next_slot() == null or next_item == null or next_item.kind != PlayItem.Kind.AD:
		_release_next()
	programme = ""
	_queue_refresh_done = false
	session_changed.emit()
	if not _session_busy():
		_start_session(true)


## Change: tuned in, the old programme stops now. Deferred: Add to Queue, the song playing
## finishes first. Refresh: more of the same. from_queue_call is false for the session's own queue.
func _adopt_queue(q: Dictionary, mode: Mode, from_queue_call: bool, server_change := false) -> void:
	_resync = false
	_resync_renewed = false
	# The expired slot is left out only of the answer to the request that asked for the slot first.
	if not from_queue_call:
		_drop_due_slot = false
	var from := programme
	var from_sponsor = queue.get("sponsor") if queue != null else null
	var got := Programme.of_queue(q)
	var old_valid_until := _valid_until_ms
	_valid_until_ms = ServerClock.parse_ms(q.valid_until)

	if mode == Mode.REFRESH and queue != null and Programme.of_queue(queue) == got and not _has_songs(q):
		# Nothing new: what is left of this queue plays out, within its own valid_until.
		_valid_until_ms = old_valid_until
		_queue_retry_at = _host.now + (maxf(10.0, _queue_backoff.fail()) if _songs_ahead() == 0 else 10.0)
		_queue_refresh_done = false
		return
	# A station's resume value is kept as a playlist's is, but for a session's own queue of a station that already has
	# one: the kept value and count stay, for the refresh that follows the session. The session queue's own value is
	# never sent, so a refresh that fails leaves the kept pair for the next refill, with the songs started since.
	var held: bool = not _held_resume_for.is_empty() and Programme.id_of(got) == _held_resume_for
	if held:
		q["resume"] = ""
		q[HELD_SESSION_QUEUE] = true
		_held_started.clear()
	if not held and not String(q.get("resume", "")).is_empty():
		saved.set_resume(Programme.id_of(got), String(q.resume))
	if Programme.kind_of(got) == Programme.PLAYLIST:
		# The queue's shuffle is what plays, and the choice from now on. A switch it charged was counted when the
		# answer (or the session) landed.
		saved.state.shuffle = bool(q.get("shuffle", false))
		saved.save_state()
	if mode == Mode.REFRESH and queue != null and Programme.of_queue(queue) == got:
		_carry_on(q, got, from_queue_call)
	else:
		# A switch made when an ad slot was next plays that slot first, then the new queue.
		var slot = _next_slot() if from_queue_call and mode == Mode.CHANGE and not _drop_due_slot else null
		# A slot with nothing to fill it, passed over while the song before it plays, is reached as a
		# filled one would be: when that song plays out to its end (a row lined up), or when the
		# listener switches where a filled slot would have played first (at the new queue's first song). Otherwise the new queue drops it.
		if mode != Mode.DEFERRED and not (from_queue_call and mode == Mode.CHANGE and not _drop_due_slot):
			_drop_passed_slots()
		var keep_ad: bool = slot != null and next_item != null and next_item.kind == PlayItem.Kind.AD
		if slot != null:
			# It keeps the programme whose queue made it (already stamped if carried before).
			slot = slot.duplicate()
			if not slot.has(SLOT_FROM):
				slot[SLOT_FROM] = from
			q.items.insert(0, slot)
		# A new queue may lead with a slot of its own even when one is in hand. Behind the slot
		# carried in (a switch, a renewal to another station), or straight after an ad (a tune during
		# it, a row lined up after it), that lead slot is the same ad: it is left out, never reached,
		# so nothing is reported for it. At least two songs come between two ads.
		if slot != null:
			_drop_lead_slot(q.items, 1)
		elif _slot_is_last:
			_drop_lead_slot(q.items, 0)
		queue = q
		next_index = 0
		_ad_run_index = -1
		_last_started_song = null # another programme: nothing in it joins what played before
		if not keep_ad:
			_release_next()
		if not held:
			_keep_played(Programme.id_of(got), 0, String(q.get("resume", "")))
	_queue_refresh_done = false
	_queue_retry_at = _host.now + (maxf(10.0, _queue_backoff.fail()) if _songs_ahead() == 0 else 10.0)
	# A ready ident survives a new list of the same programme and sponsor (a refresh), so the ident due right after
	# an ad still plays there; it takes the new list's valid_until.
	# Another programme, another sponsor or kids mode lets it go, as before.
	var sp = q.get("sponsor")
	if _ident != null and got == programme and not kids_mode() and sp is Dictionary and _has_sponsor(sp) \
			and String(sp.get("sponsor_id", "")) == _ident.sponsor_id \
			and String(sp.get("sponsorship_id", "")) == _ident.sponsorship_id and _lists_ident(sp, _ident):
		_ident.valid_until_ms = _valid_until_ms
	else:
		_release_ident()
		# Another programme or sponsor: its due ident is fetched at once. A routine refresh of the
		# same programme, sponsor and sponsorship keeps a broken ident's 30 s wait.
		if got != from or not _same_sponsorship(from_sponsor, sp):
			_ident_retry_at = -INF
	programme = got
	if pending == got:
		pending = ""
	if waiting == got:
		waiting = ""
	var chosen := from_queue_call and mode != Mode.REFRESH and not server_change
	var st: Dictionary = saved.state
	if chosen or String(st.last_kind).is_empty():
		# The choice is remembered between runs.
		st.last_kind = Programme.kind_of(got)
		st.last_id = Programme.id_of(got)
		if Programme.kind_of(got) == Programme.STATION:
			st.last_station = Programme.id_of(got)
		saved.save_state()
	elif not server_change and Programme.kind_of(got) == Programme.STATION and st.last_station != Programme.id_of(got) and st.last_kind == Programme.STATION:
		# A station the server put on in place of the one asked for (on a renewal) is never
		# kept as the player's: the next start and renewal ask for the player's own again.
		st.last_station = Programme.id_of(got)
		st.last_id = Programme.id_of(got)
		saved.save_state()
	if chosen and mode == Mode.CHANGE:
		# Skipping never avoids an ad: an ad playing or being filled finishes first.
		var ad: bool = _ad_run != null or (current != null and current.kind == PlayItem.Kind.AD)
		if not ad and current != null:
			if _land_at >= 0.0 and audible and current.kind == PlayItem.Kind.SONG and current.playback != null:
				_under = current # the ring's change: it plays on until the new one can be heard
			else:
				_stop_current_quietly("station_changed")
	# A tune records station_changed at its tap; a row lined up records it when it starts.
	if chosen and mode == Mode.DEFERRED and Programme.kind_of(got) == Programme.STATION and from != got:
		var e := _event("station_changed")
		e.station_id = Programme.id_of(got)
		e.from_station_id = Programme.id_of(from) if Programme.kind_of(from) == Programme.STATION else ""
		event_log.add(e)
	session_changed.emit()


## More of what plays. The new queue replaces the old one; items the player started
## since asking are left out of its start; ad slots are never left out.
func _carry_on(q: Dictionary, got: String, from_queue_call: bool) -> void:
	var items := []
	var kept_slot := -1
	if _ad_run != null and _ad_run_index >= 0 and _ad_run_index < queue.items.size():
		kept_slot = _ad_run_index
	elif _next_slot() != null and not (_drop_due_slot and from_queue_call):
		kept_slot = next_index
	if kept_slot >= 0:
		items.append(queue.items[kept_slot])
		# The slot under way is now on the newer list: it plays within that list's validity.
		if kept_slot == _ad_run_index and _ad_run != null:
			_ad_run.take_list_until(_valid_until_ms, clock.now_ms(_host.now))
	var new_next := 0 if kept_slot >= 0 and kept_slot == next_index else items.size()
	var skip := 0
	var id := Programme.id_of(got)
	# A station asked without a value leaves out by how many songs started meanwhile.
	if Programme.kind_of(got) == Programme.STATION and from_queue_call and _resumed_at_request and _held_queue_of(id):
		# The refresh after a session, over that session's own queue: the two queues may start at different places, so
		# at most one song is left out of the answer's head, and only when it is a track the session queue started.
		# Nothing unheard is dropped; nothing plays twice when the two agree.
		var head := _head_track(q.items)
		skip = 1 if not head.is_empty() and head in _held_started else 0
		_held_started.clear()
	elif Programme.kind_of(got) != Programme.STATION or (from_queue_call and _resumed_at_request):
		# A station asked for with its resume value and count carries on by that count, as a playlist does.
		skip = maxi(0, _played_from(id) - _played_at_request)
	else:
		skip = maxi(0, _songs_started - _songs_started_at_request) if from_queue_call else 0
	# The new queue's own count: what of it already started while it was asked for. A session's queue of a station with
	# a kept value leaves the kept count as it is.
	if id != _held_resume_for:
		_keep_played(id, skip, String(q.get("resume", "")))
	var left := skip
	var dropping := skip > 0
	for it in q.items:
		var is_song: bool = it != null and it.type == "song"
		if dropping:
			if not is_song:
				continue
			if left > 0:
				left -= 1
				continue
			dropping = false
		items.append(it)
	# The new list's leading slot (taken-down songs don't count) is left out whenever a slot is
	# carried in front of it, or an ad has just played (one under way, one reached while this answer
	# was on its way with no song since, or the last thing reached): it is the same ad.
	# A carried slot plays. Between two ads there are always at least two songs (one ad
	# after every two songs); _try_advance holds any slot that comes sooner. Nothing plays twice.
	var reached_meanwhile := from_queue_call and _slots_reached != _slots_reached_at_request and _songs_since_ad_with_current() == 0
	var waiting_kept := kept_slot >= 0 and kept_slot == next_index and not (_ad_run != null and kept_slot == _ad_run_index)
	if waiting_kept:
		_drop_lead_slot(items, 1)
	elif reached_meanwhile or kept_slot >= 0 or _slot_is_last:
		_drop_lead_slot(items, 1 if kept_slot >= 0 else 0)
	q.items = items
	var keep := false
	if next_item != null:
		if next_item.kind == PlayItem.Kind.AD:
			keep = kept_slot >= 0 and kept_slot == next_index
		elif next_item.kind == PlayItem.Kind.SONG:
			var found := _first_song_from(q, new_next)
			if not found.is_empty() and PlayItem.mix_cache_id(found.song) == PlayItem.mix_cache_id(next_item.song) and found.at == new_next:
				keep = true
				next_item.queue_index = found.at
				next_item.song = found.song
	if not keep:
		_release_next()
	else:
		next_item.valid_until_ms = _valid_until_ms
	_ad_run_index = 0 if _ad_run != null and kept_slot >= 0 else -1
	queue = q
	next_index = new_next


## When the first item still to play from `from` is an ad slot, it moves behind the first song still
## to play after it (a taken-down song doesn't count as that song; a DJ mix's track that spans parts
## is one song, so the slot goes behind its last part, never inside it). Nothing is left out.
func _slot_behind_first_song(items: Array, from: int) -> void:
	var lead := _first_playable(items, from)
	if lead < 0 or items[lead].type != "ad_slot":
		return
	var end := -1
	for i in range(lead + 1, items.size()):
		var it = items[i]
		if it != null and it.type == "song" and _playable_entry(it):
			end = i
			break
	if end < 0:
		return
	while end + 1 < items.size() and _same_mix_track(items[end], items[end + 1]):
		end += 1
	var slot = items[lead]
	items.remove_at(lead)
	items.insert(end, slot) # end - 1 is the song's last part now: the slot goes right after it


## At least two songs between two ads. A filled slot next that would come sooner (songs between
## taken down or unplayable, or the radio counting more than was heard) goes behind the next song,
## and again until two have played. With no song behind it in this list it is left out: never
## reached, so nothing is reported, and the next list places its own, so nothing waits on it.
## A run's first slot too: the songs count from the run's start (or from the rhythm a relaunch
## kept), so a skip or a station change before it never brings the first ad closer. True when it
## moved one.
func _hold_too_soon_slot() -> bool:
	var slot = _next_slot()
	if slot == null or (slot.ad_slot.fill as Array).is_empty() or _songs_since_ad_with_current() >= 2:
		return false
	if not _slot_behind_first_song_at(next_index):
		queue.items.remove_at(next_index)
	if next_item != null and next_item.kind == PlayItem.Kind.AD:
		_release_next()
	return true


## What a song that starts counts for toward the two songs between ads. A
## part of a DJ mix with no track list counts as two. A song, or a part of a mix with a
## track list, counts as one.
static func _songs_in(song) -> int:
	if song == null:
		return 1
	var part = song.get("mix_part")
	# A mix with no track list has no entry (read as 0); a listed track counts from 1.
	return 2 if typeof(part) == TYPE_DICTIONARY and int(part.get("entry", 0)) <= 0 else 1


## The ad rhythm a relaunch keeps. How long it is kept: as the radio keeps its own count.
const RHYTHM_KEPT_MS := 86400000


## What the last run of this game knew of the ad rhythm, if it is recent: the songs since the last
## slot, whether a slot was the last thing reached, and whether one had been reached at all.
func _restore_rhythm() -> void:
	var r: Dictionary = saved.state.get("rhythm", {})
	if r.is_empty() or absi(int(_host.wall_ms) - int(r.at)) > RHYTHM_KEPT_MS:
		return
	songs_since_ad = int(r.since)
	_slot_passed = bool(r.slot)
	_slot_is_last = bool(r.after) and songs_since_ad == 0
	_last_mix_track = String(r.track)
	_rhythm_restored = true


## The rhythm now, as a relaunch should find it. A slot's run still filling (its ad not started) is
## owed: two songs since the last ad. An ad that has started is its slot's ad, even if the game ends
## now and cuts it off (its ad_failed is sent at the next start), so it isn't owed. A slot
## next is owed only once two songs have been heard since the last ad; the song before it, heard less
## than 30 s, doesn't count, so a relaunch then sends the songs heard and the slot comes after the
## rest, held if it comes too soon.
func _rhythm_now() -> Dictionary:
	var ad_playing: bool = current != null and current.kind == PlayItem.Kind.AD
	var owed: bool = (_ad_run != null and not ad_playing) or (_next_slot() != null and songs_since_ad >= 2)
	if owed:
		return {"since": 2, "after": false, "slot": _slot_passed, "track": _last_mix_track}
	# An empty slot passed over isn't reached until the next song starts: until then the rhythm before
	# it holds, as it would be given back if it were never reached.
	if not _passed_slots.is_empty():
		return {"since": mini(2, int(_passed_slots[0].rhythm)), "after": false, "slot": _slot_passed, "track": _last_mix_track}
	return {"since": mini(2, songs_since_ad), "after": _slot_is_last, "slot": _slot_passed, "track": _last_mix_track}


## The radio is going off: the rhythm now (a slot still filling is owed, an ad that started isn't,
## empty slots passed over give theirs back) is what the next session that is on sends, in this run
## and after a relaunch, as after stop() and start().
func _keep_rhythm_through_off() -> void:
	if kids_mode() or not (_ever_started or _slots_reached > 0 or _rhythm_restored):
		return
	var r := _rhythm_now()
	songs_since_ad = int(r.since)
	_rhythm_restored = true
	_keep_rhythm(true)


## Keeps the rhythm with the game's state whenever it changes, and once a minute so its age is
## right; `now` writes it at once (the game going to the background or closing). Nothing heard yet:
## what the last run kept stays.
func _keep_rhythm(now := false) -> void:
	if kids_mode() or not (_ever_started or _slots_reached > 0 or _rhythm_restored):
		return
	var r := _rhythm_now()
	var json := JSON.stringify(r)
	if not now and json == _kept_rhythm and _host.now - _kept_rhythm_at < 60.0:
		return
	_kept_rhythm = json
	_kept_rhythm_at = _host.now
	r.at = int(_host.wall_ms)
	saved.state.rhythm = r
	saved.save_state(now)


## A song counts toward the two songs between ads once it has played this long, or to its end; a
## song skipped, passed over or failed before that doesn't count, so a skip never brings an ad closer.
const HEARD_SECONDS := 30.0


## The song is heard: it counts toward the two songs between ads. A part that
## carries on the track the part before it counted (a track that spans parts, as `_same_mix_track`
## decides) is the same song: it counts nothing.
func _count_heard(item) -> void:
	if item == null or item != _uncounted:
		return
	_uncounted = null
	var n := _songs_counted(item.song)
	var before = _uncounted_before
	_uncounted_before = null
	if before != null and _passed_slots.has(before):
		before.rhythm = int(before.rhythm) + n # heard before the empty slot passed over after it
	else:
		songs_since_ad += n


func _songs_counted(song) -> int:
	var key := _mix_track_of(song)
	var carries_on := not key.is_empty() and key == _last_mix_track
	_last_mix_track = key
	return 0 if carries_on else _songs_in(song)


## The songs since the last ad, counting the song playing as heard: what the slot after it will find
## if it plays on (a look ahead). A skip before it counts lets it go, and the slot is held then.
func _songs_since_ad_with_current() -> int:
	if _uncounted == null or _uncounted != current or _uncounted_before != null:
		return songs_since_ad
	if giving_way():
		return songs_since_ad # it won't play on: it ends as a skip does
	var key := _mix_track_of(current.song)
	return songs_since_ad + (0 if not key.is_empty() and key == _last_mix_track else _songs_in(current.song))


## A listed DJ mix track's identity (track ID and its entry in the track list), or "" for a song or a
## part of a mix with no track list.
static func _mix_track_of(song) -> String:
	if song == null:
		return ""
	var part = song.get("mix_part")
	if typeof(part) != TYPE_DICTIONARY or int(part.get("entry", 0)) <= 0:
		return ""
	return "%s#%d" % [String(song.get("track_id", "")), int(part.get("entry", 0))]


## Moves the slot at `at` in the list playing behind the next song still to play
## (never inside a DJ mix track); false when no song follows it yet.
func _slot_behind_first_song_at(at: int) -> bool:
	var items: Array = queue.items
	var before = items[at]
	_slot_behind_first_song(items, at)
	return items[at] != before


## When the first item still to play from `from` is an ad slot, it is left out: it is the same ad as
## the slot carried in front of it. It was never reached, so nothing is reported for it.
func _drop_lead_slot(items: Array, from: int) -> void:
	var lead := _first_playable(items, from)
	if lead >= 0 and items[lead].type == "ad_slot":
		items.remove_at(lead)


func _first_playable(items: Array, from: int) -> int:
	for i in range(from, items.size()):
		if _playable_entry(items[i]):
			return i
	return -1


## Two entries that are parts of one track of a DJ mix.
static func _same_mix_track(a, b) -> bool:
	if a == null or b == null or a.type != "song" or b.type != "song" or a.song == null or b.song == null:
		return false
	var ma: Variant = a.song.get("mix_part")
	var mb: Variant = b.song.get("mix_part")
	if typeof(ma) != TYPE_DICTIONARY or typeof(mb) != TYPE_DICTIONARY:
		return false
	return String(a.song.track_id) == String(b.song.track_id) and int(ma.get("entry", 0)) > 0 \
		and int(ma.get("entry", 0)) == int(mb.get("entry", 0))


## An item the radio would play: an ad slot, or a song that isn't taken down.
func _playable_entry(it) -> bool:
	if it == null:
		return false
	if it.type == "ad_slot":
		return it.ad_slot != null
	return it.type == "song" and it.song != null and not String(it.song.track_id).is_empty() and not _removed.has(it.song.track_id)


static func _has_songs(q: Dictionary) -> bool:
	for it in q.items:
		if it != null and it.type == "song" and it.song != null:
			return true
	return false


static func _first_song_from(q: Dictionary, from: int) -> Dictionary:
	for at in range(from, q.items.size()):
		var it = q.items[at]
		if it != null and it.type == "song" and it.song != null:
			return {"song": it.song, "at": at}
		if it != null and it.type == "ad_slot":
			break
	return {}


func _stop_current_quietly(reason: String) -> void:
	var item = current
	if item == null:
		return
	if item.kind == PlayItem.Kind.SONG:
		_song_event("song_stopped", item, reason)
	_fade_out_current(STATION_SWITCH_FADE_SECONDS)
	now_playing = null
	_drawn = null
	now_playing_changed.emit(null)


## The item playing fades out quickly and sends no further events; the next starts after it.
func _fade_out_current(seconds: float) -> void:
	var item = current
	current = null
	if item == null:
		return
	_release_outgoing()
	# The heart's song stays a song: the item faded out is relabelled below so it sends no song events, but the song
	# still drawn while what comes next loads is liked as its track (a DJ mix's part and entry included).
	if item == _last_song:
		_last_song = item.as_song_copy()
	item.kind = PlayItem.Kind.IDENT
	_outgoing = item
	_outgoing_fade = _current_fade
	_outgoing_fade_rate = -1.0 / seconds


## Taken-down tracks are deleted from the cache at once and never played.
func _apply_removed(ids: Array) -> void:
	var fresh := []
	for id in ids:
		if typeof(id) == TYPE_STRING and not id.is_empty() and not _removed.has(id):
			_removed[id] = true
			fresh.append(id)
	if not fresh.is_empty() and _cache != null:
		_cache.remove(fresh)
	if current != null and current.kind == PlayItem.Kind.SONG and _removed.has(current.song.track_id):
		_stop_current("taken_down")
	if next_item != null and next_item.kind == PlayItem.Kind.SONG and _removed.has(next_item.song.track_id):
		_release_next()


func _is_removed(track_id: String) -> bool:
	return _removed.has(track_id)


func offers(p: String) -> bool:
	if p.is_empty():
		return false
	var id := Programme.id_of(p)
	var list: Array = stations if Programme.kind_of(p) == Programme.STATION else (playlists if Programme.kind_of(p) == Programme.PLAYLIST else shows)
	for x in list:
		if x.id == id:
			return true
	return false


## Silent and hidden. A game switched off asks again later; a refused key doesn't. The game
## hears why as an error before the state turns OFF.
## `drain`: the session that was on until now, still valid, under which what waits is sent (an off
## answer to a queue request or a renewal), until `drain_until` (the device's wall clock, ms); or the
## drain already kept. Without one, what waits is held for the next session that is on.
func _go_off(code: String, switched_off := false, drain := "", drain_until := -1) -> void:
	# A renewal on its way is not applied to a radio that is off: it could set it running with no
	# session, or clear the drain.
	if _session_call != null:
		_session_call.cancel()
	_session_call = null
	_renewing = false
	# Going off keeps the ads' rhythm as stop() and a relaunch do: a slot whose ad hadn't
	# started stays owed, and the next session that is on sends it. Taken before anything is cut.
	_keep_rhythm_through_off()
	_stop_current("exit" if clock.synced else "error")
	_release_outgoing()
	_release_next()
	_cancel_ad_run()
	_release_ident()
	if _queue_call != null or _queue_busy():
		_cancel_queue_call()
	_queue_call = null
	_resync = false
	_resync_asked = false
	_resync_renewed = false
	pending = ""
	_held_change = null
	waiting = ""
	_waiting_queue = null
	_forget_ring_change()
	_shuffle_row_owed = false
	_passed_slots.clear()
	_slot_is_last = false
	phase = Phase.OFF
	_off_by_switch = switched_off
	if switched_off:
		_retry_at = _host.now + OFF_RETRY_SECONDS
	_token = ""
	if drain.is_empty():
		_drain_token = ""
		event_log.clear_drain() # nothing to send under: what waits is held for the next session that is on
	elif drain != _drain_token or drain_until >= 0:
		_drain_token = drain
		event_log.set_drain(drain, drain_until)
	# Plays waiting are never lost: sent now under the session they were made in, the end just
	# written included, and saved at once in case that send fails.
	event_log.persist_now()
	flush_events(false, false)
	_close_cache()
	queue = null
	now_playing = null
	_drawn = null
	_last_song = null
	_last_started_song = null
	_ident_retry_at = -INF # a stopped or switched-off radio starts its idents fresh
	now_playing_changed.emit(null)
	session_changed.emit()
	var safe := code if code.length() <= 40 and RegEx.create_from_string("^[a-z0-9_]+$").search(code) != null else "off"
	_host.log_line("radio off: " + safe)
	_raise_error(safe)


# ---- events ----

## The last event's time, in the server's milliseconds.
var _last_stamp_ms := 0


## A new event, stamped with the server's time. Godot gives one time per frame, so events made in the
## same frame (a song's end and the next start) would share a millisecond: each is stamped at least
## 1 ms after the one before, so an end always sorts before the start that follows it, even when the
## same track follows itself.
func _event(type: String) -> Dictionary:
	var ms := clock.now_ms(_host.now)
	if ms > 0:
		ms = maxi(ms, _last_stamp_ms + 1)
		_last_stamp_ms = ms
	return {"event_id": StateKeeper.new_uuid(), "type": type, "occurred_at": ServerClock.format_iso(ms)}


## The song playing at this moment as a `song_progress`, for a batch that goes anyway, or {}.
## None when nothing plays, an ad or an ident plays, the song has ended, or the radio is paused,
## muted, silent, in the background or idle. played_ms is what a song_stopped would carry now.
func _progress_event() -> Dictionary:
	if phase != Phase.RUNNING or not clock.synced or _ad_run != null or not audible or idle:
		return {}
	var item = current
	if item == null or item.kind != PlayItem.Kind.SONG or item.playback == null or item.playback.ended():
		return {}
	var e := _event("song_progress")
	item.describe(e)
	e.track_id = item.song.track_id
	item.describe_mix(e)
	e.played_ms = int(item.playback.position() * 1000)
	return e


## Whether a cover's key is that of the song playing now: heard, so kept for the cache period.
func cover_heard(key: String) -> bool:
	return current != null and current.kind == PlayItem.Kind.SONG and CoverLoader.song_key(PlayItem.key_of(current.song)) == key


func add_event(type: String, fields: Dictionary) -> void:
	var e := _event(type)
	e.merge(fields, true)
	event_log.add(e)


## A song whose audio can't be fetched or played. The game hears audio_unavailable; the
## next batch says which, with the song and what it played from.
func _song_audio_failed(item, event_code: String) -> void:
	var e := {"error_code": event_code, "track_id": item.track_id()}
	item.describe(e)
	add_event("error", e)
	_raise_error("audio_unavailable")


## A fault inside the add-on (a script error in one of its own scripts) is told to the
## game as internal, once, and reaches the radio as one error event with that code. The event
## carries nothing from the fault itself: its message could hold a title or an address.
func report_fault() -> void:
	if _internal_error_sent:
		return
	_internal_error_sent = true
	# The game hears it first: if adding the event failed, the game would still know.
	_raise_error("internal")
	add_event("error", {"error_code": "internal"})


func _session_error_once(code: String) -> void:
	if _session_error_sent:
		return
	_session_error_sent = true
	_raise_error(code)


## The code a failed session start is told as: network when nothing answered,
## the API's own code when it gave one, else http_<status>.
static func _session_failure_code(r: Dictionary) -> String:
	if r.network_error or r.no_first_byte or int(r.status) == 0:
		return "network"
	if int(r.status) >= 200 and int(r.status) < 300:
		return "bad_response"
	var code := _error_code(r)
	return code if not code.is_empty() else "http_%d" % int(r.status)


func _events_tick(now: float) -> void:
	if phase == Phase.STOPPED:
		return
	if now >= _next_events_at:
		_next_events_at = now + maxf(10.0, float(settings.events_interval_seconds))
		# The timed send: with a song playing it carries a song_progress, alone if nothing else
		# waits. A send that only carries on with what is left of the last one doesn't.
		var timed := not _events_more
		_events_more = false
		flush_events(timed)
	if event_log.dirty and now >= _next_persist_at:
		_next_persist_at = now + PERSIST_EVERY_SECONDS
		event_log.persist()


## Sends the next batch of waiting events. Song progress rides a batch that goes anyway (none
## with `progress` false, as when the radio stops or the game closes, whose song has ended); with
## `timed` it goes alone when nothing else waits.
func flush_events(timed := false, progress := true) -> void:
	var token := _events_token()
	if _events_call != null or token.is_empty():
		return
	var body := event_log.begin_batch(token, _progress_event if progress else Callable(), timed)
	if body.is_empty():
		return
	_events_sent_token = token
	# A song's progress alone: if it fails it isn't tried again before the next timed send.
	_events_alone = event_log.sending and event_log._in_flight == 0
	_events_call = _http.post_json(_base_url + "/v1/events", body, EVENTS_TIMEOUT_MS, _on_events_result)


## The session events go under: the current one, or, with none (off, or starting again after an off
## or a relaunch), the last one that was on (never one that says off).
func _events_token() -> String:
	if not _token.is_empty():
		return _token
	return _drain_token if phase != Phase.STOPPED else ""


## When the current session ends, on the device's wall clock (ms), for a drain kept past a relaunch.
## Not yet known (no server time): an hour, and the radio refusing it ends it sooner.
func _token_until_wall() -> int:
	if _token.is_empty():
		return -1
	if clock.synced and _token_expires_ms > 0:
		return int(_host.wall_ms) + maxi(0, _token_expires_ms - clock.now_ms(_host.now))
	return int(_host.wall_ms) + 3600000


func events_in_flight() -> bool:
	return _events_call != null


func _on_events_result(r: Dictionary) -> void:
	_events_call = null
	var alone := _events_alone
	_events_alone = false
	var sent_token := _events_sent_token
	_events_sent_token = ""
	var drained := sent_token == _drain_token and sent_token != _token and not sent_token.is_empty()
	if r.cancelled:
		event_log.batch_failed()
		return
	# Too large: never thrown away. It is sent again at once, in halves, until each part is taken.
	if r.status == 413:
		event_log.batch_too_large()
		_next_events_at = minf(_next_events_at, _host.now + 1)
		_events_more = true
		return
	# A batch is done when it is taken, or refused as malformed (400); otherwise it waits.
	if Http.ok(r) or r.status == 400:
		event_log.batch_sent()
		_events_backoff.reset()
		if drained and event_log.count() == 0:
			_drain_token = ""
			event_log.clear_drain() # used up: never kept longer than it is needed
		event_log.persist()
		if event_log.count() > 0:
			_next_events_at = minf(_next_events_at, _host.now + 1)
			_events_more = true
		return
	event_log.batch_failed()
	if r.status == 401 and sent_token == _token and not _token.is_empty():
		_token_refused = true
	if drained:
		if r.status == 401 or r.status == 403:
			# The old session can't take them any more: they wait, saved, for the next session that is on.
			_drain_token = ""
			event_log.clear_drain()
		event_log.persist_now()
		# Otherwise (no network, a busy service) they are tried again under it, with growing gaps.
	if r.status == 401 and phase == Phase.RUNNING and not _closing and not _session_busy() and not _queue_busy():
		_start_session(true)
	# A song's progress alone that failed waits for the next timed send, never a retry of its own.
	_next_events_at = _host.now + (maxf(10.0, float(settings.events_interval_seconds)) if alone else _events_backoff.fail())


# ---- state for the game ----

func _update_state() -> void:
	var s: State
	match phase:
		Phase.STOPPED:
			s = State.STOPPED
		Phase.OFF:
			s = State.OFF
		Phase.STARTING:
			s = State.STARTING
		Phase.RETRYING:
			s = State.STARTING if _token.is_empty() else State.WAITING
		_:
			if saved.state.muted or _host.game_muted:
				s = State.MUTED
			elif not audible:
				s = State.PAUSED
			elif current != null or _ad_run != null:
				s = State.PLAYING
			else:
				s = State.WAITING
	_set_state(s)


func _set_state(s: State) -> void:
	if state == s:
		return
	state = s
	state_changed.emit(s)


func _raise_error(code: String) -> void:
	_errors_due.append(code)


func _send_errors() -> void:
	while not _errors_due.is_empty():
		var code := _errors_due[0]
		_errors_due.remove_at(0)
		error.emit(code)


static func _error_code(r: Dictionary) -> String:
	var body: PackedByteArray = r.get("body", PackedByteArray())
	if body.is_empty():
		return ""
	var e = ApiTypes.read("Error", JsonUtil.parse(body.get_string_from_utf8()))
	if e == null or e.error == null:
		return ""
	var code: String = e.error.code
	# A short code of letters, digits and underscores only.
	return code if code.length() <= 40 and RegEx.create_from_string("^[a-z0-9_]+$").search(code) != null else ""


# ---- ad slots ----

func ad_slot_reached(slot: Dictionary, playing) -> void:
	_slots_reached += 1
	_slot_is_last = true
	var e := _event("ad_slot_reached")
	playing.describe(e)
	e.ad_slot_id = slot.get("id", "")
	event_log.add(e)


## The slots with nothing to fill them, passed over before the song starting now, are reached. As a
## filled slot, one is never reached in kids mode or from a song list past its valid_until.
func _report_passed_slots() -> void:
	var now := clock.now_ms(_host.now)
	var reached := 0
	for p in _passed_slots:
		if kids_mode() or (int(p.until) > 0 and now >= int(p.until)):
			continue
		_passed_slot_reached(p)
		reached += 1
	_drop_passed_slots(reached == 0)


## Forgets the slots passed over. Not one of them reached: the ads' rhythm is as it was before them.
func _drop_passed_slots(none_reached := true) -> void:
	if none_reached and not _passed_slots.is_empty():
		songs_since_ad = int(_passed_slots[0].rhythm)
	_passed_slots.clear()


## A slot with nothing to fill it, passed over and now reached: named by its own programme, never
## by the song that follows it.
func _passed_slot_reached(p: Dictionary) -> void:
	_slots_reached += 1
	var e := _event("ad_slot_reached")
	_describe_as(e, p.from)
	e.ad_slot_id = p.slot.get("id", "")
	event_log.add(e)


func ad_failed(slot: Dictionary, fill: Dictionary, ad_id: String, reason: String, playing = null) -> void:
	var f := {"ad_slot_id": slot.get("id", ""), "ad_source": fill.get("source", ""), "ad_id": ad_id, "ad_reason": reason}
	if playing != null:
		playing.describe(f)
	add_event("ad_failed", f)


func ad_client_done(slot: Dictionary, fill: Dictionary, played: bool, playing = null) -> void:
	if played:
		saved.count_ad_heard()
		for type in ["ad_started", "ad_completed"]:
			var f := {"ad_slot_id": slot.get("id", ""), "ad_source": fill.get("source", "")}
			if playing != null:
				playing.describe(f)
			add_event(type, f)


## An ad ask: the slot, the device's user agent and language, and the game's privacy signals (never
## in kids mode). With none from the game, it says tracking is limited.
func ask_body(slot: Dictionary, sid: String) -> String:
	var body := {"session_token": _token, "ad_slot_id": slot.get("id", ""), "station_id": sid,
		"user_agent": user_agent(), "language": AdPrivacy.language(String(_host.locale))}
	if not kids_mode():
		body.privacy = AdPrivacy.clean(_privacy, bool(settings.get("gdpr_by_country", false))) if _privacy != null else AdPrivacy.none()
	return JSON.stringify(ApiTypes.write("AdAskRequest", body))


## The game's privacy signals for the ad ask (a Dictionary, or null to clear them). Only what the game
## gives is sent: the add-on reads no consent storage and no ad ID of the device.
func set_privacy(signals: Variant) -> void:
	_privacy = AdPrivacy.clean(signals)


func user_agent() -> String:
	return AdPrivacy.user_agent(_sdk_version, String(_host.os_name))


# ---- a partner ad's tracking ----

## Calls an ad's tracking addresses for an event, once per ad: nothing for an ad without tracking
## (our own), and never an event already called. Each address's host is looked up first and called
## only when every address it gives is public, at the checked address, like ad audio.
func track_ad(ad_item, event: String, error_code := 0) -> void:
	if ad_item == null or ad_item.kind != PlayItem.Kind.AD:
		return
	var tracking = AdTracking.of(ad_item.ad)
	if tracking == null or ad_item.tracked.has(event):
		return
	ad_item.tracked[event] = true
	var now_ms := server_now_ms() if clock.synced else int(_host.wall_ms)
	var ua := user_agent()
	var http = _http
	for url in AdTracking.addresses(tracking, event, now_ms, error_code):
		_host.resolve(AdTracking.host_of(url), func(addresses):
			if addresses == null or not AdHosts.all_public(addresses) or http == null:
				return
			http.beacon(url, ua, FileFetch._ordered(addresses)[0]))


## A partner's ad (from any source but our own, house and test, or one with tracking) may run at most its
## stated length and 5 s, or 120 s when it states none: one longer would hold the music back. Our own ads are
## ours and aren't held to it.
func partner_ad_too_long(ad_item, seconds: float) -> bool:
	if ad_item == null or ad_item.kind != PlayItem.Kind.AD:
		return false
	if OWN_AD_SOURCES.has(String(ad_item.ad_source)) and AdTracking.of(ad_item.ad) == null:
		return false
	var stated := int(ad_item.ad.get("duration_ms", 0))
	var most := stated / 1000.0 + PARTNER_AD_SLACK_SECONDS if stated > 0 else PARTNER_AD_MAX_SECONDS
	return seconds > most


## The ad playing has been heard this far: each quartile it has reached is called.
func _track_quartiles(item, heard: float) -> void:
	for q in AdTracking.QUARTILES:
		if heard >= float(q[1]):
			track_ad(item, q[0])


## How much of the ad playing has been heard, 0 to 1.
static func _heard_share(item) -> float:
	if item.playback == null:
		return 0.0
	var dur: float = item.playback.duration() if item.playback.duration() > 0 else item.expected_seconds()
	return clampf(item.playback.position() / dur, 0.0, 1.0) if dur > 0 else 0.0


func audio_ad_usable(a) -> bool:
	return typeof(a) == TYPE_DICTIONARY and not String(a.get("ad_id", "")).is_empty() and typeof(a.get("files")) == TYPE_DICTIONARY


## The server's settings, with safe values where one is missing.
static func settings_defaults(s) -> Dictionary:
	var d: Dictionary = s.duplicate() if typeof(s) == TYPE_DICTIONARY else ApiTypes.read("Settings", {})
	if int(d.crossfade_ms) < 0 or int(d.crossfade_ms) > 10000:
		d.crossfade_ms = 3000
	if float(d.radio_volume) <= 0 or float(d.radio_volume) > 1:
		d.radio_volume = 0.6
	if int(d.mini_player_seconds) <= 0:
		d.mini_player_seconds = 5
	if String(d.tab_edge).is_empty():
		d.tab_edge = "right"
	if int(d.silence_seconds) <= 0:
		d.silence_seconds = 30
	if int(d.idle_seconds) < 0:
		d.idle_seconds = 0
	if int(d.events_interval_seconds) <= 0:
		d.events_interval_seconds = 600
	if int(d.cache_days) <= 0:
		d.cache_days = 7
	# Songs are kept for up to 7 days, whatever the server sends.
	d.cache_days = clampi(int(d.cache_days), 1, 7)
	if d.quality_mobile_data != "wifi":
		d.quality_mobile_data = "mobile"
	if d.quality_wifi != "mobile":
		d.quality_wifi = "wifi"
	if int(d.first_byte_timeout_ms) <= 0:
		d.first_byte_timeout_ms = DEFAULT_FIRST_BYTE_TIMEOUT_MS
	d.first_byte_timeout_ms = clampi(int(d.first_byte_timeout_ms), 1000, 30000)
	if int(d.ad_fill_timeout_ms) <= 0:
		d.ad_fill_timeout_ms = DEFAULT_AD_FILL_TIMEOUT_MS
	d.ad_fill_timeout_ms = clampi(int(d.ad_fill_timeout_ms), 1000, 30000)
	d.skips_per_hour = clampi(int(d.skips_per_hour), 0, 60)
	if String(d.brand_label).length() > 40:
		d.brand_label = String(d.brand_label).substr(0, 40)
	return d
