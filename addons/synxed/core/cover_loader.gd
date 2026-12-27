## Covers, sponsor images and the look's avatar. Each image is fetched once, from its
## addresses in order, kept in the encrypted cache (covers), checked to be a PNG or JPEG of a
## sane size, and decoded off the main thread. done(texture or null) runs on the main thread.
extends RefCounted

const UrlCheck = preload("url_check.gd")
const Http = preload("http.gd")
const TrackCache = preload("track_cache.gd")

const MAX_BYTES := 2 * 1024 * 1024
const TOTAL_TIMEOUT_MS := 20000
const MAX_SIDE := 1024
const MAX_SMALL_SIDE := 256
## The decoded images kept for reuse, least recently used going first once they
## take more than this (a large cover with its mipmaps is about 5.6 MB). The player holds what it
## draws itself, so a texture let go here lives on while it is on screen.
const MAX_TEXTURE_BYTES := 24 * 1024 * 1024
## And the images that failed, remembered so they aren't fetched again, at most this many.
const MAX_FAILED := 200

var _engine
var _waiting := {}
## id -> true, oldest first.
var _failed := {}
## id -> ImageTexture, least recently used first.
var _textures := {}
var _texture_bytes := 0


func _init(engine) -> void:
	_engine = engine


static func song_key(track_id: String) -> String:
	return track_id


static func station_key(id: String) -> String:
	return "station:" + id


static func playlist_key(id: String) -> String:
	return "playlist:" + id


static func show_key(id: String) -> String:
	return "show:" + id


## A cover ({small, large} image files) by key. False when it can't be fetched now (nobody can
## hear the radio): asked again later.
func get_cover(key: String, cover, large: bool, done: Callable) -> bool:
	var file = null
	if typeof(cover) == TYPE_DICTIONARY:
		file = cover.get("large" if large else "small")
	if key.is_empty() or typeof(file) != TYPE_DICTIONARY or (file.get("addresses", []) as Array).is_empty():
		done.call(null)
		return true
	var quality := TrackCache.COVER_LARGE if large else TrackCache.COVER_SMALL
	var max_side := MAX_SIDE if large else MAX_SMALL_SIDE
	var id := key + "|" + quality
	if _textures.has(id):
		done.call(_use(id))
		return true
	if _failed.has(id):
		done.call(null)
		return true
	if _waiting.has(id):
		_waiting[id].append(done)
		return true
	var cache = _engine.cache()
	if cache != null and cache.has(key, quality):
		_waiting[id] = [done]
		cache.load_exact(key, quality, func(bytes):
			if bytes != null and looks_like_image(bytes, max_side):
				_decode(id, bytes)
			else:
				_download(id, key, quality, file.addresses, max_side))
		return true
	# A song's cover is fetched while the radio is quiet too, so a song
	# drawn after a silent skip shows its own cover, not the no-cover look. Only audio waits for a listener.
	if not _engine.may_fetch_covers():
		return false
	_waiting[id] = [done]
	_download(id, key, quality, file.addresses, max_side)
	return true


## An image by its address alone (a sponsor's logo or skin, the look's avatar), not cached.
func get_url(url: String, done: Callable) -> bool:
	if not UrlCheck.is_plain_https(url):
		done.call(null)
		return true
	var id := "url|" + url
	if _textures.has(id):
		done.call(_use(id))
		return true
	if _failed.has(id):
		done.call(null)
		return true
	if _waiting.has(id):
		_waiting[id].append(done)
		return true
	if not _engine.may_download():
		return false
	_waiting[id] = [done]
	_try_address(id, "", "", [url], 0, MAX_SIDE)
	return true


func _download(id: String, key: String, quality: String, addresses: Array, max_side: int) -> void:
	if not _engine.may_fetch_covers():
		_finish(id, null, true)
		return
	_try_address(id, key, quality, addresses, 0, max_side)


func _try_address(id: String, key: String, quality: String, addresses: Array, index: int, max_side: int) -> void:
	if index >= addresses.size():
		_fail(id)
		_finish(id, null)
		return
	var url: Variant = addresses[index]
	if not UrlCheck.is_plain_https(url):
		_try_address(id, key, quality, addresses, index + 1, max_side)
		return
	_engine.http().get_stream(url, _engine.first_byte_timeout_ms(), TOTAL_TIMEOUT_MS, MAX_BYTES, null, func(r):
		if r.cancelled:
			_finish(id, null, true)
			return
		if Http.ok(r) and looks_like_image(r.body, max_side):
			if not key.is_empty() and _engine.cache() != null:
				# Only a song that has started keeps its cover for the cache period; the rest (the
				# next song's, the rows') are kept unheard and go at the next sweep.
				_engine.cache().store(key, quality, r.body, _engine.server_now_ms(), _engine.cover_heard(key))
			_decode(id, r.body)
			return
		if r.network_error and index + 1 >= addresses.size():
			_finish(id, null, true)
			return
		_try_address(id, key, quality, addresses, index + 1, max_side))


func _decode(id: String, bytes: PackedByteArray) -> void:
	var host = _engine.host()
	host.run_in_background(func():
		var img := Image.new()
		var err := img.load_png_from_buffer(bytes) if bytes[0] == 0x89 else img.load_jpg_from_buffer(bytes)
		if err == OK and not img.is_empty():
			img.generate_mipmaps()
		host.post_to_main(func():
			if err != OK or img.is_empty():
				_fail(id)
				_finish(id, null)
				return
			var tex := ImageTexture.create_from_image(img)
			_keep(id, tex)
			_finish(id, tex)))


## A kept texture, now the most recently used.
func _use(id: String) -> ImageTexture:
	var tex: ImageTexture = _textures[id]
	_textures.erase(id)
	_textures[id] = tex
	return tex


func _keep(id: String, tex: ImageTexture) -> void:
	if _textures.has(id):
		_texture_bytes -= texture_bytes(_textures[id])
		_textures.erase(id)
	_textures[id] = tex
	_texture_bytes += texture_bytes(tex)
	while _texture_bytes > MAX_TEXTURE_BYTES and _textures.size() > 1:
		var oldest: String = _textures.keys()[0]
		_texture_bytes -= texture_bytes(_textures[oldest])
		_textures.erase(oldest)


func _fail(id: String) -> void:
	_failed.erase(id)
	_failed[id] = true
	while _failed.size() > MAX_FAILED:
		_failed.erase(_failed.keys()[0])


## What a texture takes in memory: RGBA, with a third more for its mipmaps.
static func texture_bytes(tex: Texture2D) -> int:
	return int(tex.get_width() * tex.get_height() * 4 * 4 / 3) if tex != null else 0


## Textures and failures held now (for the tests).
func held() -> Dictionary:
	return {"textures": _textures.size(), "bytes": _texture_bytes, "failed": _failed.size()}


func _finish(id: String, tex, retry_later := false) -> void:
	if not _waiting.has(id):
		return
	var list: Array = _waiting[id]
	_waiting.erase(id)
	if retry_later:
		return
	for cb in list:
		cb.call(tex)


## Drops decoded textures (the session changed); files stay in the cache.
func clear_textures() -> void:
	_textures.clear()
	_texture_bytes = 0


static func looks_like_image(b: PackedByteArray, max_side := MAX_SIDE) -> bool:
	var s := image_size(b)
	return s.x > 0 and s.y > 0 and s.x <= max_side and s.y <= max_side


## A PNG's or JPEG's width and height from its header, or (0, 0).
static func image_size(b: PackedByteArray) -> Vector2i:
	if b.size() < 24:
		return Vector2i.ZERO
	if b[0] == 0x89 and b[1] == 0x50 and b[2] == 0x4E and b[3] == 0x47 and b[4] == 0x0D and b[5] == 0x0A and b[6] == 0x1A and b[7] == 0x0A:
		if b.slice(12, 16).get_string_from_ascii() != "IHDR":
			return Vector2i.ZERO
		var w := (b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19]
		var h := (b[20] << 24) | (b[21] << 16) | (b[22] << 8) | b[23]
		return Vector2i(w, h) if w > 0 and h > 0 else Vector2i.ZERO
	if b[0] != 0xFF or b[1] != 0xD8:
		return Vector2i.ZERO
	var i := 2
	while i + 9 < b.size():
		if b[i] != 0xFF:
			return Vector2i.ZERO
		var marker := b[i + 1]
		if marker == 0xFF:
			i += 1
			continue
		if marker == 0xD8 or marker == 0x01 or (marker >= 0xD0 and marker <= 0xD7):
			i += 2
			continue
		var length := (b[i + 2] << 8) | b[i + 3]
		if length < 2:
			return Vector2i.ZERO
		var sof := marker >= 0xC0 and marker <= 0xCF and marker != 0xC4 and marker != 0xC8 and marker != 0xCC
		if sof:
			var h := (b[i + 5] << 8) | b[i + 6]
			var w := (b[i + 7] << 8) | b[i + 8]
			return Vector2i(w, h) if w > 0 and h > 0 else Vector2i.ZERO
		if marker == 0xDA or marker == 0xD9:
			return Vector2i.ZERO
		i += 2 + length
	return Vector2i.ZERO
