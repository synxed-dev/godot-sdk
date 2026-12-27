## Opens the device cache with the session's cache key, and only with it.
##
## The engine asks for the cache at each session start with that session's `cache_key`. The
## cache's own key is read from its wrapped form and unwrapped; with no session nothing is open,
## and nothing of the cache is read. A cache made before this version (its key kept plainly
## beside it) or wrapped under another key can't be opened: it is emptied once and a new key made.
extends RefCounted

const TrackCache = preload("track_cache.gd")
const CacheKey = preload("cache_key.gd")

## A file of an earlier version, removed when it is found.
const OLD_KEY_NAME := "cache.key"
## Games whose caches are kept in one user-data folder.
const MAX_GAMES := 3

var _cache_dir := ""
var _state_dir := ""
var _host
var _open = null
var _session_key := PackedByteArray()
var _tag := ""
## Each open or close moves it on, so an opening answered after a later one is dropped.
var _generation := 0


func _init(cache_dir: String, state_dir: String, host) -> void:
	_cache_dir = cache_dir
	_state_dir = state_dir
	_host = host


## The cache, opened with the session's cache_key (base64url, as the contract sends it), or null
## when the session gave none or the cache can't be kept on this device. Each game key (by its tag,
## EventLog.tag_of) has its own folder and its own wrapped key, since each game's session gives its
## own cache key: two games in one user-data folder never empty each other's cache.
func open(session_cache_key: String, tag := ""):
	var sk := CacheKey.from_base64url(session_cache_key)
	if sk.is_empty():
		close()
		return null
	if tag.is_empty() or not RegEx.create_from_string("^[0-9a-f]{16}$").search(tag):
		tag = "default"
	if _open != null and sk == _session_key and tag == _tag:
		return _open
	close()
	_open = _open_files(sk, tag)
	if _open != null:
		_session_key = sk
		_tag = tag
	return _open


## The file work of opening: the wrapped key read and unwrapped (or a new one made over an emptied
## cache), other games' caches trimmed, and the cache's index read. Touches no state of the door.
func _open_files(sk: PackedByteArray, tag: String):
	DirAccess.make_dir_recursive_absolute(_state_dir)
	_forget_old_layout()
	var dir := _cache_dir.path_join(tag)
	var wrapped_path := wrapped_file(_state_dir, tag)
	var own := PackedByteArray()
	if FileAccess.file_exists(wrapped_path):
		own = CacheKey.unwrap(sk, FileAccess.get_file_as_bytes(wrapped_path))
	if own.is_empty():
		# No key yet, or one wrapped under another session key: what is there can't be read.
		empty(dir)
		own = CacheKey.make_key()
		if not _write(wrapped_path, CacheKey.wrap(sk, own)):
			return null
	_keep_few_games(tag)
	return TrackCache.new(dir, CacheKey.cache_keys(own), _host)


## As open(), with the file work (emptying, trimming other games' caches, reading the index) off the
## main thread. done(cache or null) runs on the main thread, unless the door was closed or asked
## again meanwhile: then the stale answer is dropped.
func open_async(session_cache_key: String, tag: String, done: Callable) -> void:
	var sk := CacheKey.from_base64url(session_cache_key)
	if sk.is_empty():
		close()
		done.call(null)
		return
	var t := tag if not tag.is_empty() and RegEx.create_from_string("^[0-9a-f]{16}$").search(tag) else "default"
	if _open != null and sk == _session_key and t == _tag:
		done.call(_open)
		return
	close()
	_generation += 1
	var gen := _generation
	_host.run_in_background(func():
		var cache = _open_files(sk, t)
		_host.post_to_main(func():
			if gen != _generation:
				return
			_open = cache
			if cache != null:
				_session_key = sk
				_tag = t
			done.call(cache)))


## An earlier version kept its files in the cache folder itself: they go, once.
func _forget_old_layout() -> void:
	empty(_cache_dir)
	var old := _state_dir.path_join(OLD_KEY_NAME)
	if FileAccess.file_exists(old):
		DirAccess.remove_absolute(old)


## At most MAX_GAMES games' caches are kept; the ones used longest ago go, with their keys.
func _keep_few_games(keep: String) -> void:
	if not DirAccess.dir_exists_absolute(_cache_dir):
		return
	var games := []
	for d in DirAccess.get_directories_at(_cache_dir):
		if d != keep:
			games.append([FileAccess.get_modified_time(_cache_dir.path_join(d).path_join(TrackCache.INDEX_NAME)), d])
	games.sort_custom(func(a, b): return a[0] > b[0])
	for i in range(MAX_GAMES - 1, games.size()):
		var d: String = games[i][1]
		empty(_cache_dir.path_join(d))
		DirAccess.remove_absolute(_cache_dir.path_join(d))
		var w := wrapped_file(_state_dir, d)
		if FileAccess.file_exists(w):
			DirAccess.remove_absolute(w)


## Nothing of the cache stays open: the next read needs a session again.
func close() -> void:
	_generation += 1
	_open = null
	_session_key = PackedByteArray()
	_tag = ""


## Where a game's wrapped cache key is kept.
static func wrapped_file(state_dir: String, tag: String) -> String:
	return state_dir.path_join("cache-%s.key.wrapped" % tag)


func is_open() -> bool:
	return _open != null


## Deletes every file of a cache folder (the folder holds nothing else).
static func empty(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))


static func _write(path: String, bytes: PackedByteArray) -> bool:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(bytes)
	f.close()
	return DirAccess.rename_absolute(tmp, path) == OK
