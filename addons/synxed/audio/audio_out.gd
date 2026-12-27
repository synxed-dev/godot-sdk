## Plays the radio's audio on its own bus, "Synxed", so a game can route and mix it. Owns one
## AudioStreamPlayer per item playing and copies decoded audio into them every frame.
extends Node

const OpusPlayback = preload("opus_playback.gd")
const Mp3Playback = preload("mp3_playback.gd")
const GrowingBytes = preload("../core/growing_bytes.gd")

const BUS := "Synxed"

var _playbacks: Array = []
var _finishing: Array = []


func _ready() -> void:
	ensure_bus()
	process_mode = Node.PROCESS_MODE_ALWAYS


## The radio's bus, made (sending to Master) if the game hasn't made one of that name.
static func ensure_bus() -> void:
	if AudioServer.get_bus_index(BUS) >= 0:
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, BUS)
	AudioServer.set_bus_send(i, "Master")


## Downloaded audio: Ogg Opus, or an MP3 ad (only ad audio is ever fetched as MP3), which Godot's own
## AudioStreamMP3 decodes in memory.
func prepare(bytes: PackedByteArray, expected_seconds: float):
	if not GrowingBytes.looks_like_ogg(bytes) and GrowingBytes.looks_like_mp3(bytes):
		var player := AudioStreamPlayer.new()
		player.bus = BUS
		add_child(player)
		var m := Mp3Playback.new(bytes, player)
		_playbacks.append(m)
		return m
	var src := GrowingBytes.new()
	src.set_whole(bytes)
	return prepare_stream(src, expected_seconds)


## Audio still arriving; it can start once enough has.
func prepare_stream(arriving, expected_seconds: float):
	var player := AudioStreamPlayer.new()
	player.bus = BUS
	add_child(player)
	var p := OpusPlayback.new(arriving, expected_seconds, player)
	_playbacks.append(p)
	return p


func _process(_delta: float) -> void:
	pump()


func pump() -> void:
	var i := 0
	while i < _playbacks.size():
		var p = _playbacks[i]
		if p.disposed():
			_playbacks.remove_at(i)
			_finishing.append(p)
			continue
		p.pump()
		i += 1
	i = 0
	while i < _finishing.size():
		if _finishing[i].thread_finished():
			_finishing[i].join()
			_finishing.remove_at(i)
		else:
			i += 1


## Everything stops; decoder threads are joined (when the game closes).
func shutdown() -> void:
	for p in _playbacks:
		p.dispose()
		_finishing.append(p)
	_playbacks.clear()
	for p in _finishing:
		p.join()
	_finishing.clear()


func playing_count() -> int:
	var n := 0
	for p in _playbacks:
		if p.is_playing():
			n += 1
	return n
