## How the player moves between states, without any drawing: B when a
## song starts, A after the session's mini-player seconds, B again on a tap on A; the menu
## opens D (or C), close and a tap outside the wheel go back to B. A double-tap likes the song.
extends RefCounted

## R: the radio ring.
enum View { HIDDEN, A, B, C, D, G, R }
enum Tap { NONE, LIKE, EXPAND }

const DOUBLE_TAP_SECONDS := 0.35

var state: View = View.HIDDEN
var _shrink_at := 0.0
var _last_tap_at := -100.0
var _pending := false
var _pending_on: View = View.HIDDEN


## A song (or the first song of a quiet start) is ready: B, unless C, D, G or the ring is open.
func song_started(now: float, seconds: float) -> void:
	if state == View.C or state == View.D or state == View.G or state == View.R:
		return
	state = View.B
	_shrink_at = now + seconds


func hide() -> void:
	state = View.HIDDEN
	_pending = false


## A tap on A or B. The second tap of a double-tap likes the song.
func tap(now: float, on: View) -> Tap:
	if _pending and now - _last_tap_at <= DOUBLE_TAP_SECONDS:
		_pending = false
		_last_tap_at = -100.0
		return Tap.LIKE
	_pending = true
	_pending_on = on
	_last_tap_at = now
	return Tap.NONE


## Moves time on. A single tap on A opens B once the double-tap window has passed.
func tick(now: float, seconds: float) -> Tap:
	var action := Tap.NONE
	if _pending and now - _last_tap_at > DOUBLE_TAP_SECONDS:
		_pending = false
		if _pending_on == View.A and state == View.A:
			state = View.B
			_shrink_at = now + seconds
			action = Tap.EXPAND
		elif _pending_on == View.B and state == View.B:
			_shrink_at = now + seconds
	if state == View.B and now >= _shrink_at:
		state = View.A
	return action


## The menu button opens the dashboard, or the wheel.
func open_menu(wheel: bool) -> void:
	state = View.C if wheel else View.D


## The menu button opens the ring.
func open_ring() -> void:
	state = View.R


## Close, or a tap outside the wheel, goes back to B.
func close(now: float, seconds: float) -> void:
	state = View.B
	_shrink_at = now + seconds


## Where state G closes back to: the dashboard for the Hub's screens, where it opened for "About this ad".
var g_return: View = View.D


## "Link to Synxed Hub" in the dashboard, or "Link account" in the ring, opens state G's code screen.
func open_link() -> void:
	if state == View.D or state == View.R:
		g_return = state
		state = View.G


## "About this ad" opens state G's sheet from B, C, D or the ring (and from A, by a screen reader, as B), and closes back to it.
func open_about() -> void:
	if state == View.HIDDEN or state == View.G:
		return
	g_return = View.B if state == View.A else state
	state = View.G


## State G closes back to where it opened; to B, the capsule counts its seconds again.
func close_link(now := 0.0, seconds := 0.0) -> void:
	if state == View.G:
		state = g_return
		if state == View.B:
			_shrink_at = now + seconds
