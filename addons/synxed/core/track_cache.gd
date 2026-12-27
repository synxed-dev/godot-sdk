## The encrypted device cache. Files are AES-256-CBC with an HMAC-SHA256 over the
## item's ID and quality, the IV and the ciphertext, so a file can only ever be read back as the
## item it was written for. File names are keyed hashes of the ID; the index beside them names the
## track IDs (as the recent-songs list in the state does), never their audio. The keys come from the cache's own key, which is kept only wrapped
## under the session's cache key (core/cache_door.gd). The index is
## kept in memory on the main thread; every file read and write happens off it.
## The cache never decides what plays: the engine only asks for items in the current queue.
extends RefCounted

const JsonUtil = preload("json_util.gd")

const INDEX_NAME := "index.json"
const COVER_SMALL := "cover_small"
const COVER_LARGE := "cover_large"
## The most parts a DJ mix can have (the events schema allows 100).
const MAX_MIX_PARTS := 100
## The most the cache holds on the device. A 2-hour DJ mix at 64 kbps is about
## 58 MB with its covers; 100 MB holds one whole with room for the station's songs around it.
## When a write takes it over, the files played longest ago go first.
const MAX_BYTES := 100_000_000
const _DAY_MS := 86400000

var _dir := ""
var _host
var _enc_key := PackedByteArray()
var _mac_key := PackedByteArray()
## [{id, quality, file, last_played_ms, bytes, heard}]. A song fetched
## ahead is kept unheard until it starts; one never heard goes at the next sweep.
var entries: Array = []
## The cache period in days (the session's cache_days, 1 to 7) and the server's
## time now in ms, set by the engine. An entry older than the period is never read back, even
## before the next sweep. With no time known yet (0), nothing is judged by age.
var days := 7
var now_ms := 0
## The byte cap (MAX_BYTES; the tests set a smaller one).
var max_bytes := MAX_BYTES


func _init(dir: String, key64: PackedByteArray, host) -> void:
	assert(key64.size() >= 64)
	_dir = dir
	_host = host
	_enc_key = key64.slice(0, 32)
	_mac_key = key64.slice(32, 64)
	DirAccess.make_dir_recursive_absolute(_dir)
	entries = _load_index()
	_drop_ads_and_idents()


## Only songs are ever kept. An ad's or an ident's audio found in the cache (from an older
## version) is deleted when the cache opens: an ad partner's terms may forbid keeping it.
## The cache opens off the main thread, so its files go here at once.
func _drop_ads_and_idents() -> void:
	var gone := []
	for i in range(entries.size() - 1, -1, -1):
		if not is_song_id(entries[i].id):
			gone.append(entries[i])
			entries.remove_at(i)
	if gone.is_empty():
		return
	for e in gone:
		_delete(_dir, e.file)
	_write_atomic(_dir.path_join(INDEX_NAME), _index_json().to_utf8_buffer())


## A song's (or a song's cover's) ID; never an ad's or an ident's.
static func is_song_id(id: String) -> bool:
	return not id.is_empty() and not id.begins_with("ad:") and not id.begins_with("ident:")


func count() -> int:
	return entries.size()


func directory() -> String:
	return _dir


## The audio for this ID is cached, in either quality, and still inside the cache period.
func has(id: String, quality := "") -> bool:
	return _find_fresh(id, quality) != null


## Bytes held, as the index counts them.
func total_bytes() -> int:
	var n := 0
	for e in entries:
		n += int(e.bytes)
	return n


## _find, but an entry older than the cache period is deleted and not found.
func _find_fresh(id: String, quality: String):
	var e = _find(id, quality)
	if e != null and not _fresh(e):
		_remove_entry(e)
		return _find_fresh(id, quality) # the other quality may still be fresh
	return e


func _fresh(e: Dictionary) -> bool:
	if now_ms <= 0 or days <= 0:
		return true
	return int(e.last_played_ms) >= now_ms - clampi(days, 1, 7) * _DAY_MS


## Reads a cached file, preferring the quality asked for and falling back to the other one.
## done(bytes or null, quality) runs on the main thread; null when missing or damaged.
func load_audio(id: String, preferred_quality: String, done: Callable) -> void:
	var entry = _find_fresh(id, preferred_quality)
	if entry == null:
		entry = _find_fresh(id, "")
	if entry == null:
		done.call(null, "")
		return
	_read(entry, func(plain): done.call(plain, "" if plain == null else entry.quality))


## Reads a cached cover. done(bytes or null).
func load_exact(id: String, quality: String, done: Callable) -> void:
	var entry = _find_fresh(id, quality)
	if entry == null:
		done.call(null)
		return
	_read(entry, done)


func _read(entry: Dictionary, done: Callable) -> void:
	var path := _dir.path_join(entry.file)
	var id: String = entry.id
	var quality: String = entry.quality
	var host = _host
	var self_ref = self
	_host.run_in_background(func():
		var plain = self_ref.decrypt(FileAccess.get_file_as_bytes(path), id, quality)
		host.post_to_main(func():
			if plain == null:
				self_ref._remove_entry(entry)
			done.call(plain)))


func store(id: String, quality: String, data: PackedByteArray, now_ms: int, heard := true) -> void:
	if data.is_empty() or not is_song_id(id):
		return
	var existing = _find(id, quality)
	var file := file_name(id, quality)
	if existing == null:
		existing = {"id": id, "quality": quality, "file": file, "last_played_ms": 0, "bytes": 0, "heard": heard}
		entries.append(existing)
	elif heard:
		existing.heard = true
	existing.last_played_ms = maxi(existing.last_played_ms, now_ms)
	# The file is the data padded to 16, with a 16-byte IV and a 32-byte MAC.
	existing.bytes = (data.size() / 16 + 1) * 16 + 48
	var gone := _over_cap(existing)
	var path := _dir.path_join(file)
	var index := _index_json()
	var index_path := _dir.path_join(INDEX_NAME)
	var self_ref = self
	var dir := _dir
	_host.run_in_background(func():
		for g in gone:
			_delete(dir, g.file)
		_write_atomic(path, self_ref.encrypt(data, id, quality))
		_write_atomic(index_path, index.to_utf8_buffer()))


## Takes entries out of the index, played longest ago first, until what is left
## fits the cap with `keep` in it. Returns them for their files to be deleted.
func _over_cap(keep: Dictionary) -> Array:
	var gone := []
	var total := total_bytes()
	while total > max_bytes:
		var oldest = null
		for e in entries:
			if e != keep and (oldest == null or int(e.last_played_ms) < int(oldest.last_played_ms)):
				oldest = e
		if oldest == null:
			break
		total -= int(oldest.bytes)
		entries.erase(oldest)
		gone.append(oldest)
	return gone


## Marks a cached item as played now, so it stays for the cache period.
func touch(id: String, now_ms: int) -> void:
	var changed := false
	for e in entries:
		if e.id == id:
			e.last_played_ms = now_ms
			e.heard = true
			changed = true
	if changed:
		_save_index()


## Deletes taken-down tracks at once, every quality, its covers and every piece of every
## cut of a mix, whatever the index says.
func remove(ids: Array) -> void:
	if ids.is_empty():
		return
	var files: Array[String] = []
	for i in range(entries.size() - 1, -1, -1):
		if not ids.has(base_id(entries[i].id)):
			continue
		var f: String = entries[i].file
		if not f.is_empty() and not f.contains("/") and not f.contains("\\") and f != "." and f != "..":
			files.append(f)
		entries.remove_at(i)
	var names: Array[String] = []
	for id in ids:
		if typeof(id) == TYPE_STRING and not id.is_empty():
			names.append(id)
	var index := _index_json()
	var dir := _dir
	var mac_key := _mac_key
	var kept := {}
	for e in entries:
		kept[e.file] = true
	_host.run_in_background(func():
		for f in files:
			DirAccess.remove_absolute(dir.path_join(f))
		# A mix part's file name holds its cut, which can't be listed by name, so any audio file
		# the index no longer names goes too. Files written in the last minute are left.
		var now := int(Time.get_unix_time_from_system())
		for f in DirAccess.get_files_at(dir):
			if f.ends_with(".sxa") and not kept.has(f) and now - FileAccess.get_modified_time(dir.path_join(f)) > 60:
				DirAccess.remove_absolute(dir.path_join(f))
		for id in names:
			for q in ["mobile", "wifi", COVER_SMALL, COVER_LARGE]:
				_delete(dir, _file_name_with(mac_key, id, q))
			for part in range(1, MAX_MIX_PARTS + 1):
				_delete(dir, _file_name_with(mac_key, "%s:p%d" % [id, part], "mobile"))
				_delete(dir, _file_name_with(mac_key, "%s:p%d" % [id, part], "wifi"))
				# The cover of each track of a mix.
				_delete(dir, _file_name_with(mac_key, "%s:e%d" % [id, part], COVER_SMALL))
				_delete(dir, _file_name_with(mac_key, "%s:e%d" % [id, part], COVER_LARGE))
		_write_atomic(dir.path_join(INDEX_NAME), index.to_utf8_buffer()))


## The synced clock moved: the last-played times move with it, so one far-off answer prunes nothing.
func shift_clock(by_ms: int) -> void:
	if by_ms == 0 or entries.is_empty():
		return
	for e in entries:
		if int(e.last_played_ms) > 0:
			e.last_played_ms = int(e.last_played_ms) + by_ms
	_save_index()


## Deletes anything not played within the cache period, and
## anything fetched but never heard.
func prune(now_ms: int, days: int) -> void:
	if now_ms <= 0 or days <= 0:
		return
	var cutoff := now_ms - days * 86400000
	var gone := []
	for i in range(entries.size() - 1, -1, -1):
		if entries[i].last_played_ms >= cutoff and entries[i].get("heard", true):
			continue
		gone.append(entries[i])
		entries.remove_at(i)
	if not gone.is_empty():
		_delete_files(gone)


func _delete_files(gone: Array) -> void:
	var index := _index_json()
	var dir := _dir
	_host.run_in_background(func():
		for e in gone:
			_delete(dir, e.file)
		_write_atomic(dir.path_join(INDEX_NAME), index.to_utf8_buffer()))


func _remove_entry(entry: Dictionary) -> void:
	var at := entries.find(entry)
	if at >= 0:
		entries.remove_at(at)
		_delete_files([entry])


func _save_index() -> void:
	var index := _index_json()
	var path := _dir.path_join(INDEX_NAME)
	_host.run_in_background(func(): _write_atomic(path, index.to_utf8_buffer()))


func _index_json() -> String:
	return JSON.stringify({"items": entries})


func _load_index() -> Array:
	var out := []
	var index_path := _dir.path_join(INDEX_NAME)
	if not FileAccess.file_exists(index_path):
		return out
	var parsed: Variant = JsonUtil.parse(FileAccess.get_file_as_string(index_path))
	if typeof(parsed) != TYPE_DICTIONARY or typeof(parsed.get("items")) != TYPE_ARRAY:
		return out
	for e in parsed.items:
		if typeof(e) != TYPE_DICTIONARY or typeof(e.get("id")) != TYPE_STRING or typeof(e.get("quality")) != TYPE_STRING:
			continue
		# An entry is only trusted when its file is the one its ID and quality name.
		if e.id.is_empty() or e.quality.is_empty() or e.get("file") != file_name(e.id, e.quality):
			continue
		var bytes := int(e.get("bytes", -1))
		if bytes < 0: # written before the cap: its file's length
			var f := FileAccess.open(_dir.path_join(e.file), FileAccess.READ)
			if f == null:
				continue
			bytes = f.get_length()
			f.close()
		out.append({"id": e.id, "quality": e.quality, "file": e.file, "last_played_ms": int(e.get("last_played_ms", 0)), "bytes": bytes, "heard": e.get("heard") != false})
	return out


## With no quality, only audio counts: a cover is never read as a song.
func _find(id: String, quality: String):
	for e in entries:
		if e.id != id:
			continue
		if (quality.is_empty() and e.quality in ["mobile", "wifi"]) or e.quality == quality:
			return e
	return null


## A mix's ID from a part's (":c2:p3", or ":p3" with no cut) or a mix track's cover (":e3").
static func base_id(id: String) -> String:
	var re := RegEx.create_from_string("^(.+?)(:c\\d+)?(:[pe]\\d+)$")
	var m := re.search(id)
	return m.get_string(1) if m != null else id


func file_name(id: String, quality: String) -> String:
	return _file_name_with(_mac_key, id, quality)


static func _file_name_with(mac_key: PackedByteArray, id: String, quality: String) -> String:
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, mac_key, _bind(id, quality)).slice(0, 16).hex_encode() + ".sxa"


## "sxa1", then the ID and the quality, each with its length in front.
static func _bind(id: String, quality: String) -> PackedByteArray:
	var a := id.to_utf8_buffer()
	var b := quality.to_utf8_buffer()
	var buf := "sxa1".to_ascii_buffer()
	buf.append_array(_int32(a.size()))
	buf.append_array(a)
	buf.append_array(_int32(b.size()))
	buf.append_array(b)
	return buf


static func _int32(v: int) -> PackedByteArray:
	return PackedByteArray([(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff])


static func _delete(dir: String, file: String) -> void:
	var path := dir.path_join(file)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func _write_atomic(path: String, bytes: PackedByteArray) -> void:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_buffer(bytes)
	f.close()
	DirAccess.rename_absolute(tmp, path)


func encrypt(plain: PackedByteArray, id: String, quality: String) -> PackedByteArray:
	var iv := Crypto.new().generate_random_bytes(16)
	var pad := 16 - plain.size() % 16
	var padded := plain.duplicate()
	for i in pad:
		padded.append(pad)
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_ENCRYPT, _enc_key, iv)
	var cipher := aes.update(padded)
	aes.finish()
	var mac := _mac(id, quality, iv, cipher)
	var out := PackedByteArray()
	out.append_array(iv)
	out.append_array(cipher)
	out.append_array(mac)
	return out


## The plain bytes, or null when the file is damaged or was written for another item.
func decrypt(data: PackedByteArray, id: String, quality: String) -> Variant:
	if data.size() < 16 + 16 + 32 or (data.size() - 48) % 16 != 0:
		return null
	var iv := data.slice(0, 16)
	var cipher := data.slice(16, data.size() - 32)
	var mac := data.slice(data.size() - 32)
	if not _equal(mac, _mac(id, quality, iv, cipher)):
		return null
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_DECRYPT, _enc_key, iv)
	var padded := aes.update(cipher)
	aes.finish()
	var pad := padded[padded.size() - 1]
	if pad < 1 or pad > 16:
		return null
	for i in pad:
		if padded[padded.size() - 1 - i] != pad:
			return null
	return padded.slice(0, padded.size() - pad)


func _mac(id: String, quality: String, iv: PackedByteArray, cipher: PackedByteArray) -> PackedByteArray:
	var h := HMACContext.new()
	h.start(HashingContext.HASH_SHA256, _mac_key)
	h.update(_bind(id, quality))
	h.update(iv)
	h.update(cipher)
	return h.finish()


static func _equal(a: PackedByteArray, b: PackedByteArray) -> bool:
	if a.size() != b.size():
		return false
	var diff := 0
	for i in a.size():
		diff |= a[i] ^ b[i]
	return diff == 0
