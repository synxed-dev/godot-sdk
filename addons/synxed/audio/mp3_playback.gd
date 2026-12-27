## An MP3 ad being played (a partner's ad audio comes as MP3): decoded by Godot's own AudioStreamMP3 from
## the downloaded bytes, in memory only, on the radio's bus. Songs and idents are always Opus; only ads
## play this way. The same calls as an Opus playback, so the radio treats both alike.
extends RefCounted

var _player: AudioStreamPlayer
var _stream: AudioStreamMP3
var _length := 0.0
var _failed := false
var _playing := false
var _paused := false
var _ended := false
var _volume := 1.0
var _disposed := false
## Seconds heard, as the player reports it (with the time since its last mix), never going back.
var _position := 0.0


func _init(bytes: PackedByteArray, player: AudioStreamPlayer) -> void:
	_player = player
	var stream := AudioStreamMP3.load_from_buffer(bytes) if not bytes.is_empty() else null
	if stream == null or stream.get_length() <= 0.0:
		_failed = true
		return
	_stream = stream
	_length = stream.get_length()
	_player.stream = _stream
	_player.finished.connect(func(): _ended = true)


## Main thread, every frame: nothing to copy; the player reads the stream itself.
func pump() -> void:
	if _playing and not _paused and _player != null and _player.playing:
		_position = maxf(_position, _player.get_playback_position() + AudioServer.get_time_since_last_mix())


func is_ready() -> bool:
	return not _failed and not _disposed


func failed() -> bool:
	return _failed


func ended() -> bool:
	return _playing and _ended


func position() -> float:
	if _ended:
		return _length
	return clampf(_position, 0.0, _length)


func duration() -> float:
	return _length


func play() -> void:
	if _disposed or _playing or _failed:
		return
	_playing = true
	_player.volume_db = linear_to_db(maxf(_volume, 0.0001))
	_player.play()
	_player.stream_paused = _paused


func set_paused(paused: bool) -> void:
	_paused = paused
	if _player != null and _playing:
		_player.stream_paused = paused


func set_volume(v: float) -> void:
	_volume = clampf(v, 0.0, 1.0)
	if _player != null:
		_player.volume_db = linear_to_db(maxf(_volume, 0.0001))


func volume() -> float:
	return _volume


func is_paused() -> bool:
	return _paused


func is_playing() -> bool:
	return _playing and not _paused


func stop() -> void:
	if _player != null:
		_player.stop()
	_playing = false


func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	if _player != null:
		_player.stop()
		_player.queue_free()
		_player = null
	_stream = null


func disposed() -> bool:
	return _disposed


## No thread of its own.
func thread_finished() -> bool:
	return true


func join() -> void:
	pass
