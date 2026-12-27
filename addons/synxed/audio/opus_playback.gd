## One song, ad or ident being played: decoded on its own thread by the bundled Opus decoder,
## fed into an AudioStreamGenerator on the radio's bus. It can start as soon as enough of
## the file has arrived. The main thread only copies decoded frames into the generator.
extends RefCounted

const OggOpus = preload("ogg_opus.gd")

const SAMPLE_RATE := 48000
## Decoded ahead of what is heard, at most.
const DECODE_AHEAD_SECONDS := 3.0
## Decoded before it counts as ready to start.
const READY_SECONDS := 0.25
## Enough that a game's main thread can stall for a second or so without a gap in the music.
const GENERATOR_SECONDS := 2.0

var _src
var _expected := 0.0
var _player: AudioStreamPlayer
var _gen_playback: AudioStreamGeneratorPlayback
var _capacity := 0

var _lock := Mutex.new()
var _thread: Thread
var _stop := false
var _pcm: Array[PackedVector2Array] = []
var _pcm_frames := 0
var _decoded_frames := 0
var _decode_done := false
var _failed := false
var _total_samples := 0

var _pushed_frames := 0
var _playing := false
var _paused := false
var _volume := 1.0
var _disposed := false


func _init(src, expected_seconds: float, player: AudioStreamPlayer) -> void:
	_src = src
	_expected = expected_seconds
	_player = player
	# The decoder writes single-precision frames; a double-precision engine build isn't supported.
	if not ClassDB.class_exists("SynxedOpusDecoder") or OS.has_feature("double"):
		_failed = true
		_decode_done = true
		return
	_thread = Thread.new()
	_thread.start(_decode_loop)


func _decode_loop() -> void:
	var file := OggOpus.new(_src)
	var decoder: Object = ClassDB.instantiate("SynxedOpusDecoder")
	var opened := false
	var skip := 0
	var limit := -1
	var out_frames := 0
	while true:
		_lock.lock()
		var stop := _stop
		var buffered := _pcm_frames
		_lock.unlock()
		if stop:
			break
		if not file.advance():
			_set_failed()
			break
		if not opened and file.header_read():
			if decoder == null or decoder.call("open", file.channels) != 0:
				_set_failed()
				break
			decoder.call("set_gain", file.output_gain_q8)
			skip = file.priming_samples
			opened = true
		if file.total_samples > 0:
			limit = file.total_samples
			_lock.lock()
			_total_samples = limit
			_lock.unlock()
		if opened and buffered < DECODE_AHEAD_SECONDS * SAMPLE_RATE and file.packets_waiting() > 0:
			var frames: PackedVector2Array = decoder.call("decode", file.next_packet())
			if skip > 0 and frames.size() > 0:
				var drop := mini(skip, frames.size())
				frames = frames.slice(drop)
				skip -= drop
			if limit >= 0 and out_frames + frames.size() > limit:
				frames = frames.slice(0, maxi(0, limit - out_frames))
			out_frames += frames.size()
			if frames.size() > 0:
				_lock.lock()
				_pcm.append(frames)
				_pcm_frames += frames.size()
				_decoded_frames += frames.size()
				_lock.unlock()
			continue
		if file.finished and file.packets_waiting() == 0:
			if not file.header_read():
				_set_failed()
			break
		if _src.failed() and file.packets_waiting() == 0 and not file.finished:
			# The download stopped: what arrived plays, and the song ends there.
			if not file.header_read():
				_set_failed()
			break
		OS.delay_msec(10)
	_lock.lock()
	_decode_done = true
	_lock.unlock()


func _set_failed() -> void:
	_lock.lock()
	_failed = true
	_lock.unlock()


## Main thread, every frame: copies decoded frames into the generator.
func pump() -> void:
	if _disposed or not _playing or _paused or _gen_playback == null:
		return
	var room := _gen_playback.get_frames_available()
	while room > 0:
		_lock.lock()
		if _pcm.is_empty():
			_lock.unlock()
			break
		var chunk: PackedVector2Array = _pcm[0]
		if chunk.size() <= room:
			_pcm.pop_front()
		else:
			_pcm[0] = chunk.slice(room)
			chunk = chunk.slice(0, room)
		_pcm_frames -= chunk.size()
		_lock.unlock()
		_gen_playback.push_buffer(chunk)
		_pushed_frames += chunk.size()
		room -= chunk.size()


func is_ready() -> bool:
	_lock.lock()
	var ok := not _failed and (_decoded_frames >= READY_SECONDS * SAMPLE_RATE or (_decode_done and _decoded_frames > 0))
	_lock.unlock()
	return ok


func failed() -> bool:
	_lock.lock()
	var f := _failed or (_decode_done and _decoded_frames == 0)
	_lock.unlock()
	return f


## Every decoded frame has been heard.
func ended() -> bool:
	_lock.lock()
	var done := _decode_done and _pcm_frames == 0
	_lock.unlock()
	return done and _playing and _in_generator() == 0


func _in_generator() -> int:
	if _gen_playback == null:
		return 0
	return maxi(0, _capacity - _gen_playback.get_frames_available())


## Seconds heard so far.
func position() -> float:
	return maxf(0.0, float(_pushed_frames - _in_generator()) / SAMPLE_RATE)


## Length in seconds, once known.
func duration() -> float:
	_lock.lock()
	var t := _total_samples
	var done := _decode_done
	var decoded := _decoded_frames
	_lock.unlock()
	if t > 0:
		return float(t) / SAMPLE_RATE
	if done:
		return float(decoded) / SAMPLE_RATE
	return _expected


func play() -> void:
	if _disposed or _playing:
		return
	_playing = true
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = SAMPLE_RATE
	gen.buffer_length = GENERATOR_SECONDS
	_player.stream = gen
	_player.volume_db = linear_to_db(maxf(_volume, 0.0001))
	_player.play()
	_gen_playback = _player.get_stream_playback()
	_capacity = _gen_playback.get_frames_available()
	_player.stream_paused = _paused
	pump()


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


## Frees the player; the decoder thread is told to stop and is joined once it has.
func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	_lock.lock()
	_stop = true
	_pcm.clear()
	_pcm_frames = 0
	_lock.unlock()
	if _player != null:
		_player.stop()
		_player.queue_free()
		_player = null
	_gen_playback = null


func disposed() -> bool:
	return _disposed


## The decoder thread has finished and can be joined without waiting.
func thread_finished() -> bool:
	return _thread == null or not _thread.is_alive()


func join() -> void:
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()
	_thread = null
