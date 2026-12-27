## What the radio needs from the engine and the device. This base class is also what the tests
## use: its values can be set, and background work waits for pump(). The game's real host is
## platform/godot_host.gd.
extends RefCounted

const NET_NONE := 0
const NET_MOBILE := 1
const NET_WIFI := 2

## Seconds on a monotonic clock. Never the wall clock.
var now := 0.0
## The device's local date, "yyyy-mm-dd", used only for "ads heard today".
var local_today := "2026-11-18"
## The device's offset from UTC now, in minutes (UTC+2 is 120), on the same clock as local_today:
## sent on every session start and queue request, so the server caps ads by the same local day.
var utc_offset_minutes := 0
## The device's wall clock in Unix ms: only to age the saved "played in the last hour" list
## before the server's time is known; never for a radio rule.
var wall_ms := 0
var network := NET_WIFI
## The game has muted its audio.
var game_muted := false
## The device volume is at zero, where the platform can tell.
var device_volume_zero := false
## The app is in the foreground.
var foreground := true
## A phone or tablet build, where the system may end the game while it is in the background.
var mobile := false
## The operating system's name (OS.get_name()) and the device's locale (OS.get_locale()), for the
## user agent and language an ad ask carries.
var os_name := "macOS"
var locale := "en_GB"

## The device's audio focus (Android), as the radio sees it.
const FOCUS_OK := 0
## Another app has the sound for a while (a call): the radio waits, and plays on when it ends.
const FOCUS_PAUSED := 1
## Another app took the sound for good: the radio stays paused until the player presses play or the
## game calls resume().
const FOCUS_LOST := 2
const FOCUS_RETRY_SECONDS := 2.0
## The level while another app asks the radio to duck under it.
const FOCUS_DUCK := 0.2

var audio_focus := FOCUS_OK
## 1, or FOCUS_DUCK while another app asks the radio to duck.
var focus_duck := 1.0
## The platform's focus: request() -> bool, abandon(), take_changes() -> Array of AudioManager's
## focus changes. Null where there is none (desktops; iOS, where the session's category does it).
var focus_platform = null
var _focus_wanted := false
var _focus_held := false
var _focus_retry_at := -1.0

## What each host name gives when looked up, in the tests; a name not listed gives a
## public address, and a name given null can't be looked up.
var resolves := {}

var _background: Array[Callable] = []
var _main: Array[Callable] = []
var logs: PackedStringArray = []


## The offset of a local reading (`local_s`, the local wall clock read as if it were UTC) from the
## UTC time read with it, in whole minutes, kept to the contract's -840 to 840.
static func offset_minutes(local_s: float, utc_s: float) -> int:
	return clampi(roundi((local_s - utc_s) / 60.0), -840, 840)


## Runs work off the main thread, in order.
func run_in_background(work: Callable) -> void:
	_background.append(work)


## Runs a callable on the main thread at the next tick.
func post_to_main(action: Callable) -> void:
	_main.append(action)


class Lookup extends RefCounted:
	var cancelled := false

	func cancel() -> void:
		cancelled = true


## Looks up a host name's addresses. done(addresses: Array of strings, or null when the
## name couldn't be looked up) runs once, on the main thread, unless the lookup is cancelled.
func resolve(host_name: String, done: Callable) -> Lookup:
	var lookup := Lookup.new()
	var answer = resolves.get(host_name, ["93.184.216.34"])
	post_to_main(func():
		if not lookup.cancelled:
			done.call(answer))
	return lookup


func log_line(message: String) -> void:
	logs.append(message)


# ---- audio focus ----

## The radio wants to sound now (it is running and nothing of its own or the game's keeps it quiet).
## On the first want it asks for the device's audio, which stops another app's music. A call alone
## doesn't change the want, so the ask is kept through it and the radio plays on after. Whenever the
## radio stops wanting to sound (paused, stopped, off, muted, in the background), it lets the audio
## go, during a call too: the radio never keeps it for good.
func want_audio(wanted: bool) -> void:
	if wanted == _focus_wanted:
		if not wanted and _focus_held:
			_abandon_focus()
		return
	_focus_wanted = wanted
	if wanted:
		_request_focus()
	else:
		_abandon_focus()


## The radio is stopping or the game is closing: the device's audio goes, whatever the focus state.
func release_audio() -> void:
	_focus_wanted = false
	_abandon_focus()


## The player pressed play, or the game called resume(): after another app took the sound for good,
## the radio asks for it again.
func reclaim_audio() -> void:
	if audio_focus != FOCUS_LOST:
		return
	audio_focus = FOCUS_OK
	if _focus_wanted:
		_request_focus()


## Every tick: the focus changes the platform told, and a refused ask tried again.
func focus_tick() -> void:
	if focus_platform == null:
		return
	for change in focus_platform.take_changes():
		match change:
			1: # gained
				audio_focus = FOCUS_OK
				focus_duck = 1.0
			-2: # lost for a while
				audio_focus = FOCUS_PAUSED
			-3: # duck under the other app
				focus_duck = FOCUS_DUCK
			-1: # lost for good
				audio_focus = FOCUS_LOST
				focus_duck = 1.0
				_abandon_focus()
	if _focus_wanted and not _focus_held and audio_focus == FOCUS_PAUSED and now >= _focus_retry_at:
		_request_focus()
	# Focus given back to a radio that no longer wants to sound is let go at once.
	if _focus_held and not _focus_wanted:
		_abandon_focus()


func _request_focus() -> void:
	if focus_platform == null or _focus_held or audio_focus == FOCUS_LOST:
		return
	if focus_platform.request():
		_focus_held = true
		audio_focus = FOCUS_OK
		focus_duck = 1.0
	else:
		# A call is on: wait, and ask again while the radio still wants to play.
		audio_focus = FOCUS_PAUSED
		_focus_retry_at = now + FOCUS_RETRY_SECONDS


func _abandon_focus() -> void:
	_focus_retry_at = -1.0
	# Nothing is held any more, so there is no call to wait out; the next want asks afresh.
	if audio_focus == FOCUS_PAUSED:
		audio_focus = FOCUS_OK
	if not _focus_held:
		return
	_focus_held = false
	if focus_platform != null:
		focus_platform.abandon()


## Tests: runs what is waiting, background then main, until nothing is left.
func pump() -> void:
	var guard := 0
	while (not _background.is_empty() or not _main.is_empty()) and guard < 1000:
		guard += 1
		while not _background.is_empty():
			_background.pop_front().call()
		while not _main.is_empty():
			_main.pop_front().call()
