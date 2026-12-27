## A file arriving over the network, read while it arrives. One writer (the download's
## thread) appends; one reader (the decoder's thread) reads what is there. Every access holds the lock.
extends RefCounted

const HARD_MAX_BYTES := 20 * 1024 * 1024

var _lock := Mutex.new()
var _bytes := PackedByteArray()
var _complete := false
var _failed := false
var _status := 0


## Makes this a whole file, already here.
func set_whole(whole: PackedByteArray) -> void:
	_lock.lock()
	_bytes = whole
	_complete = true
	_status = 200
	_lock.unlock()


## The HTTP status of the answer, once the headers are in (0 until then). Only a 2xx answer is
## played as it arrives: an error page that happens to start like audio never is.
func set_status(s: int) -> void:
	_lock.lock()
	_status = s
	_lock.unlock()


func status() -> int:
	_lock.lock()
	var s := _status
	_lock.unlock()
	return s


func status_ok() -> bool:
	var s := status()
	return s >= 200 and s < 300


func length() -> int:
	_lock.lock()
	var n := _bytes.size()
	_lock.unlock()
	return n


func complete() -> bool:
	_lock.lock()
	var c := _complete
	_lock.unlock()
	return c


func failed() -> bool:
	_lock.lock()
	var f := _failed
	_lock.unlock()
	return f


## Adds bytes. False, adding nothing, when they would take it past the limit.
func append(data: PackedByteArray, limit: int = HARD_MAX_BYTES) -> bool:
	_lock.lock()
	var ok := not _complete and not _failed and data.size() > 0 and _bytes.size() + data.size() <= mini(limit, HARD_MAX_BYTES)
	if ok:
		_bytes.append_array(data)
	_lock.unlock()
	return ok


## Bytes from `from` up to `to` (exclusive, clamped to what has arrived).
func read(from: int, to: int) -> PackedByteArray:
	_lock.lock()
	var out := _bytes.slice(from, mini(to, _bytes.size()))
	_lock.unlock()
	return out


func finish() -> void:
	_lock.lock()
	_complete = true
	_lock.unlock()


func fail() -> void:
	_lock.lock()
	_failed = true
	_lock.unlock()


func to_bytes() -> PackedByteArray:
	_lock.lock()
	var b := _bytes
	_lock.unlock()
	return b


## The first bytes are an Ogg page: what arrives is audio, not an error page.
func starts_like_ogg() -> bool:
	_lock.lock()
	var ok := _bytes.size() >= 4 and _bytes[0] == 0x4F and _bytes[1] == 0x67 and _bytes[2] == 0x67 and _bytes[3] == 0x53
	_lock.unlock()
	return ok


static func looks_like_ogg(b: PackedByteArray) -> bool:
	return b.size() > 4 and b[0] == 0x4F and b[1] == 0x67 and b[2] == 0x67 and b[3] == 0x53


## MP3 (for ad audio only): an ID3 tag, or an MPEG audio frame's sync with a layer that isn't the reserved
## one, so AAC's ADTS frames (whose layer bits are 00) don't count.
static func looks_like_mp3(b: PackedByteArray) -> bool:
	if b.size() <= 4:
		return false
	if b[0] == 0x49 and b[1] == 0x44 and b[2] == 0x33:
		return true
	return b[0] == 0xFF and (b[1] & 0xE0) == 0xE0 and ((b[1] >> 1) & 0x03) != 0 and ((b[1] >> 3) & 0x03) != 1
