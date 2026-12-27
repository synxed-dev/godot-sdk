## The Synxed radio, as the autoload singleton `Synxed`.
##
## A game calls Synxed.start(key) with its game key and has the radio. The server decides what
## plays; the game has no way to skip, go back, seek or choose a song. The player's own skip
## button goes forward only, within the session's hourly limit.
##
## The public API is exactly: start(), stop(), lower(), restore(), pause(), resume(), muted,
## report_input(), set_privacy(), erase_local_data(), is_player_open, the signals ready, song_changed, state_changed and error, the
## RadioState enum, and the player scene (addons/synxed/player.tscn) with its placement.
## Everything starting with an underscore is the add-on's own.
extends Node

const _RadioEngine = preload("core/radio_engine.gd")
const _CacheDoor = preload("core/cache_door.gd")
const _StateKeeper = preload("core/state_keeper.gd")
const _GodotHost = preload("platform/godot_host.gd")
const _GodotHttp = preload("platform/godot_http.gd")
const _FileStore = preload("platform/file_store.gd")
const _AudioOut = preload("audio/audio_out.gd")
const _Player = preload("ui/player.gd")
const _BackKey = preload("back_key.gd")
const _FaultWatch = preload("platform/fault_watch.gd")

## A new song started: {title, artist, station, sponsor}. (`ready`, Node's own signal, is also
## emitted again when the radio has connected and knows its stations.)
signal song_changed(song: Dictionary)
## The radio's state changed (a RadioState).
signal state_changed(state: int)
## Something went wrong, as a short code. The radio handles it; this is for logging.
signal error(code: String)

## What the radio is doing.
enum RadioState { STOPPED, STARTING, PLAYING, PAUSED, MUTED, WAITING, OFF }

const _SDK_VERSION := "0.5.2"
const _Release = preload("core/release.gd")
const _STATE_DIR := "user://synxed/state"
const _CACHE_DIR := "user://synxed/cache"
## Where the radio keeps its files (the tests give their own folders).
var _state_dir := _STATE_DIR
var _cache_dir := _CACHE_DIR
## One of the radio's signals is being told to the game, or its frame runs: an erase asked for then waits for it.
var _event_depth := 0
var _in_step := false
var _erase_wanted := false
## The key of a start() asked for while an erase waited.
var _start_after_erase := ""

## True when the player or the game has muted the radio. Remembered between runs.
var muted: bool:
	get:
		return _get_muted()
	set(v):
		_set_muted(v)

## True while the radio ring, "About this ad" or the Hub code screen is open over the game.
## While it is true the player takes Escape, a controller's B and Android's Back to close it. The open ring also takes
## the arrow keys, Enter, Space, the d-pad, A and the left stick. A game that polls Input still sees them: ignore them.
var is_player_open: bool:
	get:
		return _player != null and is_instance_valid(_player) and _player.is_open()
	set(_v):
		push_warning("Synxed.is_player_open is read-only")

var _engine
var _host
var _http
var _audio: Node
var _player
var _default_player
var _back_key
## The radio this project talks to: production's, in every build. Read when the radio is made.
var _radio_url: String:
	get:
		return _Release.radio_url()
var _quit_done := false
var _last_mouse := Vector2.INF
var _fault_watch
## What the game gave set_privacy(), kept in memory for a radio made later.
var _privacy = null


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


## Starts the radio with the game key from the Synxed portal (test keys start with synx_test_).
func start(key: String) -> void:
	# Asked for while an erase waits (both from one handler): it starts once the erase is done, as a first run.
	if _erase_wanted:
		_start_after_erase = key
		return
	_ensure_engine()
	_engine.start(key)


## Stops the radio and hides the player.
func stop() -> void:
	if _engine != null:
		_engine.stop()


## Lowers the radio under the game, for dialogue and a pause screen. The music carries on quietly.
func lower() -> void:
	if _engine != null:
		_engine.lower()


## Brings the radio back to its normal volume after lower().
func restore() -> void:
	if _engine != null:
		_engine.restore()


## Pauses the radio, for a cutscene or anything with sound of its own.
func pause() -> void:
	if _engine != null:
		_engine.pause()


## Carries on after pause(). Also starts a radio set to start quiet.
func resume() -> void:
	if _engine != null:
		_engine.resume()


## Tells the radio the player did something, so it doesn't pause as idle.
func report_input() -> void:
	if _engine != null:
		_engine.report_input()


## Gives the radio the player's privacy choices for its ad requests, as the game's consent tool and
## the platform give them: a Dictionary with any of `gdpr_applies` (0 or 1), `tc_string`,
## `gpp_string`, `gpp_sid`, `us_privacy`, `ad_id`, `ad_id_kind` ("idfa" or "gaid") and
## `limit_ad_tracking` (bool). Leave out what you don't have. `null` clears them. The radio reads no
## consent tool and reads no ad ID of the device itself: it sends only what is given here, only with an ad
## request, and never in a kids-mode game. Nothing given is logged, saved or sent anywhere else. Whenever no
## ad ID goes, the ad request says `limit_ad_tracking: true`; when the game's ID goes, `false`.
func set_privacy(signals: Variant) -> void:
	_privacy = signals.duplicate(true) if signals is Dictionary else null
	if _engine != null:
		_engine.set_privacy(_privacy)


## Erases everything the radio keeps on this device, for a "reset" or "delete my data" in your game: the
## install ID, likes and likes waiting to be saved, where each station had got to, unsent events, the mute
## choice, and the songs and covers kept to play offline with their key. The radio stops and sends nothing
## more. The next start() is a first run, with a new install ID. It's done when this returns; called from one of the
## radio's own signals (song_changed …), it runs as soon as that signal is done. What Synxed
## already received under the old install ID stays.
func erase_local_data() -> void:
	# Asked for from one of the radio's own signals (or during its frame): its code is still running under the call, so
	# it stops now (nothing more sent or saved), and letting go and deleting run once that code is done.
	if _event_depth > 0 or _in_step:
		if not _erase_wanted and _engine != null:
			_engine.stop_for_erase()
		_erase_wanted = true
		return
	_erase_wanted = false
	if _engine != null:
		# Nothing is sent or saved on the way out, and no worker or call outlives the files.
		_quit_done = true
		_engine.stop_for_erase()
		if _http != null and _http.has_method("drain"):
			_http.drain(0.0)
		if _audio != null and _audio.has_method("shutdown"):
			_audio.shutdown()
		if _host != null and _host.has_method("shutdown"):
			_host.shutdown() # the file work waiting is finished, then the worker stops
		if _player != null and is_instance_valid(_player):
			_player.detach()
		_engine.dispose()
		_engine = null
		if _audio is Node and is_instance_valid(_audio):
			_audio.queue_free()
		_host = null
		_http = null
		_audio = null
		_quit_done = false
	_erase_dir(_state_dir)
	_erase_dir(_cache_dir)
	# The add-on's own folder goes too once nothing else is in it.
	var parent := _state_dir.get_base_dir()
	if parent == _cache_dir.get_base_dir() and DirAccess.dir_exists_absolute(parent) \
			and DirAccess.get_files_at(parent).is_empty() and DirAccess.get_directories_at(parent).is_empty():
		DirAccess.remove_absolute(parent)
	# A start the game asked for while the erase waited: now, on the fresh files.
	if not _start_after_erase.is_empty():
		var key := _start_after_erase
		_start_after_erase = ""
		start(key)


## A folder and everything in it.
static func _erase_dir(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for d in DirAccess.get_directories_at(dir):
		_erase_dir(dir.path_join(d))
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)


# ---- the add-on's own ----

func _get_muted() -> bool:
	if _engine != null:
		return _engine.is_muted()
	# Nothing kept (a first run, or after erase_local_data): not muted, and no folder made by asking.
	if not DirAccess.dir_exists_absolute(_state_dir):
		return false
	return _StateKeeper.load_state(_FileStore.new(_state_dir)).muted


func _set_muted(v: bool) -> void:
	_ensure_engine()
	_engine.set_muted(v)


func _ensure_engine() -> void:
	if _engine != null:
		return
	# A radio built after the game began closing (a call from the game's own close handler, or a
	# close the game cancelled) is shut down by the next quit like the first one.
	_quit_done = false
	_host = _GodotHost.new(_radio_url)
	_http = _GodotHttp.new(_host)
	_audio = _AudioOut.new()
	_audio.name = "SynxedAudio"
	add_child(_audio)
	# The cache opens only with a session's cache key.
	_make_engine(_http, _audio, _host, _FileStore.new(_state_dir), _CacheDoor.new(_cache_dir, _state_dir, _host))


## Builds the engine and the player around the given parts (the tests pass their own).
func _make_engine(http, audio, host, store, cache) -> void:
	_http = http
	_host = host
	_engine = _RadioEngine.new(http, audio, host, store, cache, _radio_url, _SDK_VERSION)
	_engine.set_privacy(_privacy)
	_engine.ready.connect(func(): _tell(func(): ready.emit()))
	_engine.state_changed.connect(func(s): _tell(func(): state_changed.emit(s)))
	_engine.error.connect(func(c): _tell(func(): error.emit(c)))
	_engine.now_playing_changed.connect(_on_now_playing)
	if _fault_watch == null:
		_fault_watch = _FaultWatch.new()
		OS.add_logger(_fault_watch)
	_fault_watch.take()
	if _back_key == null:
		_back_key = _BackKey.new()
		_back_key.player_ref = func(): return _player
		_back_key.input_seen.connect(_on_input_seen)
		get_tree().root.add_child.call_deferred(_back_key)
	if _player == null:
		_make_default_player()
	else:
		_player.attach(_engine)


func _make_default_player() -> void:
	_default_player = _Player.new()
	_default_player.set_meta("synxed_default", true)
	add_child(_default_player)


## A player scene placed by the game registers itself here, in place of the default one.
func _register_player(p) -> void:
	if p == _player:
		return
	if _player != null and is_instance_valid(_player) and _player != p:
		_player.detach()
	_player = p
	if _engine != null:
		p.attach(_engine)
	if p != _default_player and _default_player != null and is_instance_valid(_default_player):
		var d = _default_player
		_default_player = null
		if d.get_parent() != null:
			d.get_parent().remove_child(d)
		d.queue_free()


func _unregister_player(p) -> void:
	if p != _player:
		return
	_player = null
	if _engine != null and not _quit_done and is_inside_tree():
		_make_default_player.call_deferred()


## A pointer press hit the player (README: presses on the player belong to the player).
func _player_node() -> CanvasLayer:
	return _player


func _on_now_playing(np) -> void:
	# A song drawn after a silent skip isn't a song change yet; it is told when it starts.
	if np == null or np.is_ad or np.is_ident or np.get("drawn", false):
		return
	_tell(func(): song_changed.emit({"title": np.title, "artist": np.artist, "station": np.station_name, "sponsor": np.sponsor_name}))


## Tells the game one of the radio's signals; while its handlers run, an erase they ask for waits until they're done.
func _tell(emit: Callable) -> void:
	_event_depth += 1
	emit.call()
	_event_depth -= 1


## The player touched, clicked, pressed or moved something.
func _on_input_seen(event: InputEvent) -> void:
	if _engine == null:
		return
	if event is InputEventMouseMotion:
		if _last_mouse != Vector2.INF and event.position.distance_to(_last_mouse) < 2:
			return
		_last_mouse = event.position
	_engine.report_input()


func _process(_delta: float) -> void:
	if _erase_wanted:
		erase_local_data()
	if _engine == null:
		return
	_in_step = true
	if _host is _GodotHost:
		_host.update()
		_host.pump()
		_http.pump()
	if _fault_watch != null and _fault_watch.take():
		_engine.report_fault()
	_engine.tick()
	_in_step = false
	# An erase asked for during the frame: now, with nothing of the radio running under it.
	if _erase_wanted:
		erase_local_data()


func _notification(what: int) -> void:
	if _engine == null or not (_host is _GodotHost):
		return
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			_host.set_app_paused(true)
			_engine.on_app_paused()
		NOTIFICATION_APPLICATION_RESUMED:
			_host.set_app_paused(false)
			_engine.on_app_resumed()
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_host.set_focused(false)
			if OS.has_feature("mobile"):
				_engine.on_app_paused()
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_host.set_focused(true)
			if OS.has_feature("mobile"):
				_engine.on_app_resumed()
		NOTIFICATION_WM_CLOSE_REQUEST:
			_quit()


func _exit_tree() -> void:
	_quit()


## The game is closing: the last events go out, and what isn't sent is saved.
func _quit() -> void:
	# An erase still waiting when the game closes runs in place of the quit: it isn't lost, and no last send or save
	# brings anything back.
	if _erase_wanted:
		# Closing from inside the radio's own code: the erase runs at the next quit (the tree's exit) instead.
		if _event_depth > 0 or _in_step:
			return
		_start_after_erase = "" # the game is closing: nothing starts again
		erase_local_data()
		if _fault_watch != null:
			OS.remove_logger(_fault_watch)
			_fault_watch = null
		return
	if _quit_done or _engine == null:
		return
	_quit_done = true
	_engine.on_quit()
	if _http is _GodotHttp:
		_http.drain(1.5)
		_host.pump()
	_engine.save_unsent_now()
	if _audio != null and _audio.has_method("shutdown"):
		_audio.shutdown()
	if _host is _GodotHost:
		_host.shutdown()
	# Nothing of the radio outlives the game: the player lets go of the engine, and the engine of
	# everything it holds.
	if _player != null and is_instance_valid(_player):
		_player.detach()
	_engine.dispose()
	_engine = null
	if _fault_watch != null:
		OS.remove_logger(_fault_watch)
		_fault_watch = null
	_host = null
	_http = null
	_audio = null

