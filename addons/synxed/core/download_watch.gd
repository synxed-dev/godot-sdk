## When a download is given up. A file that keeps arriving is never cut off by a clock: it is
## given up when no first byte comes in time, when no byte has come for the stall limit, or, as a
## safety cap only, when it has been under way longer than its total (the engine scales that with
## the file's own length, cap_ms()). Time nobody watched (the download waited while the radio was
## quiet, the app was suspended, the game hitched for more than UNWATCHED_GAP_MS) counts for none of these.
extends RefCounted

enum Verdict { GOING, NO_FIRST_BYTE, STALLED, TOO_LONG }

## No byte for this long ends a download that had begun.
const STALL_MS := 20000
## A gap between two checks longer than this wasn't watched: it isn't counted as waiting.
const UNWATCHED_GAP_MS := 2000
## The safety cap on an audio download: this many times the file's own length, at least
## CAP_MIN_MS, at most CAP_MAX_MS. Never a rate faster than the file plays.
const CAP_TIMES_LENGTH := 4
const CAP_MIN_MS := 90000
const CAP_MAX_MS := 3600000

var first_byte_ms := 0
var stall_ms := STALL_MS
var total_ms := 0
var _last_check := 0
var _bytes := 0
var _answered := false
## Watched time since the download began, and since the last byte (or since the wait for the
## first one began).
var _active := 0
var _since_byte := 0


func _init(now_ms: int, first_byte: int, total: int, stall := STALL_MS) -> void:
	_last_check = now_ms
	first_byte_ms = first_byte
	total_ms = total
	stall_ms = stall


## The safety cap for a file this many seconds long.
static func cap_ms(expected_seconds: float) -> int:
	var cap := expected_seconds * CAP_TIMES_LENGTH * 1000.0
	if is_nan(cap) or cap < CAP_MIN_MS:
		return CAP_MIN_MS
	return CAP_MAX_MS if cap > CAP_MAX_MS else int(cap)


## Called on each check with the bytes that have arrived so far.
func check(now_ms: int, bytes: int) -> Verdict:
	var gap := now_ms - _last_check
	_last_check = now_ms
	if gap < 0 or gap > UNWATCHED_GAP_MS:
		gap = 0
	_active += gap
	if bytes != _bytes:
		_bytes = bytes
		_answered = true
		_since_byte = 0
	else:
		_since_byte += gap
	if not _answered:
		var wait := first_byte_ms if first_byte_ms > 0 else stall_ms
		if wait > 0 and _since_byte > wait:
			return Verdict.NO_FIRST_BYTE
	elif stall_ms > 0 and _since_byte > stall_ms:
		return Verdict.STALLED
	if total_ms > 0 and _active > total_ms:
		return Verdict.TOO_LONG
	return Verdict.GOING


## The download waits while nobody can hear the radio: the time since the last check isn't watched.
func hold(now_ms: int) -> void:
	_last_check = now_ms


## A new request of the same download (a Range request): its answer gets the first-byte limit
## again, counted from now. What already arrived stays counted.
func ask_again(now_ms: int) -> void:
	check(now_ms, _bytes)
	_answered = false
	_since_byte = 0


## The time watched so far: what the safety cap counts.
func watched_ms() -> int:
	return _active


## Over the safety cap: never carried on.
func over_cap(now_ms: int) -> bool:
	return check(now_ms, _bytes) == Verdict.TOO_LONG
