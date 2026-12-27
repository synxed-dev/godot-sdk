## The server's time, tracked from the last answer and a monotonic clock. The device's
## wall clock is never used for a radio rule.
extends RefCounted

## The monotonic clock stops on many systems while the device sleeps (macOS, Linux, Android), so
## it alone would leave the server's time hours behind after a sleep, and an old queue would look
## valid. observe() is called every tick with both clocks: when the wall clock has moved ahead of
## the monotonic one by more than JUMP_MS, the server's time moves on by the wall clock's step,
## and take_sleep() says so once. Smaller differences are the two clocks' own noise and are
## ignored; the next answer's server time puts the clock right.
const JUMP_MS := 60000

var _server_ms_at_sync := 0
var _mono_at_sync := 0.0
var synced := false
var _last_mono := -1.0
var _last_wall := 0
var _jumped := false
## The wall clock's steps taken since the last answer. A step is a sleep or the device's clock set
## forward while awake, and only the server's next answer tells which: until it comes, the
## played-songs list is aged without them (age_now_ms), so a clock set forward never wipes it.
var _jumped_ms := 0


## How far behind the running estimate an answer may be and still be a slow answer (a request gives up after 30 s).
const MAX_LAG_MS := 60000
## A server time outside these (2020 to 2100) is broken and never taken.
const EARLIEST_MS := 1577836800000
const LATEST_MS := 4102444800000


## Takes an answer's server time. An answer up to MAX_LAG_MS behind the running estimate is a slow answer: the clock
## keeps its estimate and never moves back. One further behind, or any ahead, is followed, so one bad answer far ahead
## is put right by the next. Either way the answer confirms the clock: wall-clock steps seen since stop being held back.
## Returns how far the things stamped with the clock must move: the clock's move, less the part of a move back that
## only takes back a wall-clock step the radio never confirmed (a device clock set forward: nothing was stamped with
## it). 0 when kept, and on the first answer.
func sync(server_time_iso: String, monotonic_now: float) -> int:
	var ms := parse_ms(server_time_iso)
	if ms < EARLIEST_MS or ms > LATEST_MS:
		return 0
	if not synced:
		_server_ms_at_sync = ms
		_mono_at_sync = monotonic_now
		synced = true
		_jumped = false
		_jumped_ms = 0
		return 0
	var estimate := now_ms(monotonic_now)
	var unconfirmed := _jumped_ms
	_jumped = false
	_jumped_ms = 0
	if estimate >= ms and estimate - ms <= MAX_LAG_MS:
		return 0
	_server_ms_at_sync = ms
	_mono_at_sync = monotonic_now
	var moved := ms - estimate
	if moved < 0:
		return mini(0, moved + unconfirmed)
	return moved


## An answer's time in Unix ms when it is one the clock would take (2020 to 2100); 0 otherwise.
static func valid_ms(iso: String) -> int:
	var ms := parse_ms(iso)
	return ms if ms >= EARLIEST_MS and ms <= LATEST_MS else 0


## Every tick: both clocks as they are now. A wall clock ahead of the monotonic one by more than
## JUMP_MS since the last look (a sleep, or the device's clock set forward) moves the server's time
## on by the difference.
func observe(monotonic_now: float, wall_ms: int) -> void:
	if _last_mono >= 0.0 and synced:
		var dm := int(maxf(0.0, monotonic_now - _last_mono) * 1000.0)
		var dw := wall_ms - _last_wall
		if dw - dm > JUMP_MS:
			_server_ms_at_sync += dw - dm
			_jumped_ms += dw - dm
			_jumped = true
	_last_mono = monotonic_now
	_last_wall = wall_ms


## Both clocks now, kept with a request so that slept_since() can tell, when its answer comes,
## whether the device slept while it was out.
static func mark(monotonic_now: float, wall_ms: int) -> Dictionary:
	return {"m": monotonic_now, "w": wall_ms}


## Whether the wall clock moved ahead of the monotonic one by more than JUMP_MS since `k` (a
## mark()): a sleep while a request was out. Needs no answer first, so a first session's is checked too.
static func slept_since(k: Dictionary, monotonic_now: float, wall_ms: int) -> bool:
	if not k.has("m") or not k.has("w"):
		return false
	var dm := int(maxf(0.0, monotonic_now - float(k.m)) * 1000.0)
	return wall_ms - int(k.w) - dm > JUMP_MS


## The wall clock's steps the radio hasn't confirmed yet (a sleep or a device clock set forward): how far the clock may
## read ahead by them until the next answer tells which.
func unconfirmed_ms() -> int:
	return _jumped_ms


## Whether a sleep was seen since the last call; true once per sleep.
func take_sleep() -> bool:
	var j := _jumped
	_jumped = false
	return j


## Milliseconds since the Unix epoch on the server's clock, or 0 before the first answer.
func now_ms(monotonic_now: float) -> int:
	if not synced:
		return 0
	return _server_ms_at_sync + int((monotonic_now - _mono_at_sync) * 1000.0)


## The server's time for ageing the songs played in the last hour: now_ms() without the wall
## clock's steps the server hasn't confirmed yet. After a real sleep it is behind, so the list keeps
## a few songs too many until the next answer; after a clock set forward it is right.
func age_now_ms(monotonic_now: float) -> int:
	var ms := now_ms(monotonic_now)
	return ms - _jumped_ms if ms > 0 else 0


func now_iso(monotonic_now: float) -> String:
	return format_iso(now_ms(monotonic_now))


## An RFC 3339 time ("2026-11-18T10:00:00.123Z", or with an offset) in Unix milliseconds; 0 if unreadable.
static func parse_ms(iso: String) -> int:
	if iso.length() < 19 or iso.length() > 40:
		return 0
	var re := RegEx.create_from_string("^(\\d{4})-(\\d{2})-(\\d{2})[Tt ](\\d{2}):(\\d{2}):(\\d{2})(\\.\\d+)?([Zz]|[+-]\\d{2}:?\\d{2})?$")
	var m := re.search(iso)
	if m == null:
		return 0
	var dt := {
		"year": int(m.get_string(1)), "month": int(m.get_string(2)), "day": int(m.get_string(3)),
		"hour": int(m.get_string(4)), "minute": int(m.get_string(5)), "second": int(m.get_string(6)),
	}
	if dt.month < 1 or dt.month > 12 or dt.day < 1 or dt.day > 31 or dt.hour > 23 or dt.minute > 59 or dt.second > 60:
		return 0
	var secs := Time.get_unix_time_from_datetime_dict(dt)
	var ms := secs * 1000
	var frac := m.get_string(7)
	if frac != "":
		ms += int((frac.substr(1) + "000").substr(0, 3))
	var zone := m.get_string(8)
	if zone != "" and zone != "Z" and zone != "z":
		var sign := 1 if zone[0] == "+" else -1
		var digits := zone.substr(1).replace(":", "")
		var offset_min := int(digits.substr(0, 2)) * 60 + int(digits.substr(2, 2))
		ms -= sign * offset_min * 60000
	return ms


static func format_iso(ms: int) -> String:
	var d := Time.get_datetime_dict_from_unix_time(ms / 1000)
	return "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ" % [d.year, d.month, d.day, d.hour, d.minute, d.second, posmod(ms, 1000)]
