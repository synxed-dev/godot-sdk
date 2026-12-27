## The host for a real game: the clock, the device's state as far as Godot can tell it, one
## background worker that runs file work in order, and the main-thread queue.
extends "../core/host.gd"

const GodotHttp = preload("godot_http.gd")
const AndroidAudioFocus = preload("android_audio_focus.gd")

const PROBE_FIRST := 2.0
const PROBE_MAX := 60.0

var _worker: Thread
var _work: Array[Callable] = []
var _work_lock := Mutex.new()
var _work_signal := Semaphore.new()
var _quit := false
var _main_lock := Mutex.new()
var _main_queue: Array[Callable] = []

var _net_lock := Mutex.new()
var _offline := false
var _probe_url := ""
var _probe_thread: Thread
var _probe_at := 0.0
var _probe_gap := PROBE_FIRST
var _app_paused := false
## Name lookups under way, each [IP queue id, lookup, done].
var _lookups: Array = []
var _focused := true


func _init(probe_url: String) -> void:
	_probe_url = probe_url
	mobile = OS.has_feature("mobile")
	os_name = OS.get_name()
	locale = OS.get_locale()
	# Android: the radio takes the device's audio as it starts, so another app's music stops. iOS
	# does the same through the audio session's category (Playback), which the add-on's editor
	# plugin sets; desktops have no way for one app to stop another's music.
	var focus := AndroidAudioFocus.new()
	if focus.available():
		focus_platform = focus
	_worker = Thread.new()
	_worker.start(_worker_loop)
	update()


## Main thread, every frame: reads the clock and the device's state.
func update() -> void:
	now = Time.get_ticks_usec() / 1000000.0
	var d := Time.get_datetime_dict_from_system()
	local_today = "%04d-%02d-%02d" % [d.year, d.month, d.day]
	var utc_s := Time.get_unix_time_from_system()
	wall_ms = int(utc_s * 1000.0)
	# The local clock's lead over UTC, from the same reading as local_today: a time zone's offset
	# is whole minutes (most are whole quarter hours), so the second between the two reads rounds away.
	utc_offset_minutes = offset_minutes(Time.get_unix_time_from_datetime_dict(d), utc_s)
	# Muted when the game's master bus, or the radio's own bus, is muted or silent.
	game_muted = _bus_silent(0) or _bus_silent(AudioServer.get_bus_index("Synxed"))
	foreground = _foreground()
	# Godot can't tell Wi-Fi from mobile data. On a phone or tablet the radio takes
	# mobile data's 32 kbps file; elsewhere Wi-Fi's. With the network down, none.
	_net_lock.lock()
	var off := _offline
	_net_lock.unlock()
	if off:
		network = NET_NONE
	else:
		network = NET_MOBILE if OS.has_feature("mobile") else NET_WIFI
	_probe_tick()
	_lookup_tick()


static func _bus_silent(i: int) -> bool:
	if i < 0:
		return false
	return AudioServer.is_bus_mute(i) or AudioServer.get_bus_volume_db(i) <= -79.0


func _foreground() -> bool:
	if _app_paused:
		return false
	if OS.has_feature("mobile"):
		return _focused
	if DisplayServer.get_name() == "headless":
		return true
	return DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_MINIMIZED


func set_app_paused(paused: bool) -> void:
	_app_paused = paused


func set_focused(focused: bool) -> void:
	_focused = focused


## Any thread: a call failed to reach any server.
func network_failed() -> void:
	_net_lock.lock()
	_offline = true
	_net_lock.unlock()


## Any thread: a server answered.
func network_ok() -> void:
	_net_lock.lock()
	_offline = false
	_probe_gap = PROBE_FIRST
	_net_lock.unlock()


## Godot doesn't say when the network returns, so while it seems down the host tries to
## connect to the radio's server now and then (growing gaps); a connection means it is back.
func _probe_tick() -> void:
	if _probe_thread != null and not _probe_thread.is_alive():
		_probe_thread.wait_to_finish()
		_probe_thread = null
	if network != NET_NONE or _probe_thread != null or now < _probe_at or _probe_url.is_empty():
		return
	_net_lock.lock()
	_probe_at = now + _probe_gap
	_probe_gap = minf(PROBE_MAX, _probe_gap * 2.0)
	_net_lock.unlock()
	var url := _probe_url
	_probe_thread = Thread.new()
	_probe_thread.start(func(): _probe(url))


func _probe(url: String) -> void:
	var u: Dictionary = GodotHttp.split_url(url)
	if u.is_empty():
		return
	var client := HTTPClient.new()
	if client.connect_to_host(u.host, u.port, TLSOptions.client() if u.https else null) != OK:
		return
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until:
		client.poll()
		var st := client.get_status()
		if st == HTTPClient.STATUS_CONNECTED:
			network_ok()
			break
		if st != HTTPClient.STATUS_RESOLVING and st != HTTPClient.STATUS_CONNECTING:
			break
		OS.delay_msec(20)
	client.close()


func run_in_background(work: Callable) -> void:
	_work_lock.lock()
	_work.append(work)
	_work_lock.unlock()
	_work_signal.post()


func post_to_main(action: Callable) -> void:
	_main_lock.lock()
	_main_queue.append(action)
	_main_lock.unlock()


## Looks the name up on Godot's resolver thread, never on the main thread. The answer
## is read each frame in update() and handed over on the main thread.
func resolve(host_name: String, done: Callable) -> Lookup:
	var lookup := Lookup.new()
	var id := IP.resolve_hostname_queue_item(host_name, IP.TYPE_ANY)
	if id == IP.RESOLVER_INVALID_ID:
		post_to_main(func():
			if not lookup.cancelled:
				done.call(null))
	else:
		_lookups.append([id, lookup, done])
	return lookup


func _lookup_tick() -> void:
	if _lookups.is_empty():
		return
	var left: Array = []
	for l in _lookups:
		var id: int = l[0]
		var lookup: Lookup = l[1]
		var status := IP.get_resolve_item_status(id)
		if not lookup.cancelled and status == IP.RESOLVER_STATUS_WAITING:
			left.append(l)
			continue
		var addresses = null
		if status == IP.RESOLVER_STATUS_DONE:
			addresses = IP.get_resolve_item_addresses(id)
		IP.erase_resolve_item(id)
		if not lookup.cancelled:
			var done: Callable = l[2]
			post_to_main(func(): done.call(addresses))
	_lookups = left


func log_line(message: String) -> void:
	print_verbose("[Synxed] " + message)


## Main thread, every frame: runs what other threads handed back.
func pump() -> void:
	_main_lock.lock()
	var actions := _main_queue
	_main_queue = []
	_main_lock.unlock()
	for a in actions:
		a.call()


func _worker_loop() -> void:
	while true:
		_work_signal.wait()
		_work_lock.lock()
		var quit := _quit
		var batch := _work
		_work = []
		_work_lock.unlock()
		for w in batch:
			w.call()
		if quit:
			return


## Finishes the file work waiting (the game is closing), then stops the worker.
func shutdown() -> void:
	release_audio() # the device's audio is never left with a closed game
	_work_lock.lock()
	_quit = true
	_work_lock.unlock()
	_work_signal.post()
	if _worker != null:
		_worker.wait_to_finish()
		_worker = null
	if _probe_thread != null:
		_probe_thread.wait_to_finish()
		_probe_thread = null
	for l in _lookups:
		IP.erase_resolve_item(l[0])
	_lookups.clear()
	pump()
	# Work handed over after the worker stopped will never run; let it (and what it holds) go.
	_work_lock.lock()
	_work.clear()
	_work_lock.unlock()
	_main_lock.lock()
	_main_queue.clear()
	_main_lock.unlock()
