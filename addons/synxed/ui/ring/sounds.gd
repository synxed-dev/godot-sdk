## The ring's own sounds, and what it reads of the radio's: both on the radio's own bus.
extends Node

const AudioOut = preload("../../audio/audio_out.gd")

const FILES := {
	"click": "res://addons/synxed/assets/ring-click.wav",
	"bell": "res://addons/synxed/assets/ring-bell.wav",
	"thud": "res://addons/synxed/assets/ring-thud.wav",
}
## Clicks closer than this would blur into a buzz.
const CLICK_GAP := 40.0
const VOICES := 8
## A frame is seen this long after it is drawn for.
const SEEN := 25.0
const LOW := 55.0
const HIGH := 9000.0
const SMOOTHING := 0.55
## From this analyser's scale to the one the rules are written for (a tone reads 0.21 of its height there).
const SCALE := 0.42
## The sounds have a bus of their own, beside the radio's and as loud, so they don't shake the bars.
const BUS := "SynxedRing"

## The radio's level now, 0 while it is silent.
var level: Callable
var _streams := {}
var _voices: Array[AudioStreamPlayer] = []
var _turn := 0
var _last_click := -INF
## Sounds of the light's move still to come: [name, due in ms].
var _due: Array = []
var _effect: AudioEffectSpectrumAnalyzer
var _peak := 90.0
var _held := PackedFloat32Array()
var _read_at := 0.0
var _silent_since := INF
var _bands := PackedFloat32Array()
var _smooth := PackedFloat32Array()
## Tests: every sound played, as [name, ms].
var played: Array = []


func _init() -> void:
	name = "ring-sounds"
	process_mode = Node.PROCESS_MODE_ALWAYS


## Open: the sounds are loaded and the radio's bus is listened to. Closed: neither.
func open() -> void:
	for k in FILES:
		if not _streams.has(k):
			_streams[k] = load(FILES[k])
	AudioOut.ensure_bus()
	if AudioServer.get_bus_index(BUS) < 0:
		AudioServer.add_bus()
		AudioServer.set_bus_name(AudioServer.bus_count - 1, BUS)
	_follow_bus()
	for i in VOICES - _voices.size():
		var p := AudioStreamPlayer.new()
		p.bus = BUS
		add_child(p)
		_voices.append(p)
	if _effect == null:
		_effect = AudioEffectSpectrumAnalyzer.new()
		_effect.fft_size = AudioEffectSpectrumAnalyzer.FFT_SIZE_2048
		_effect.buffer_length = 0.2
		AudioServer.add_bus_effect(AudioServer.get_bus_index(AudioOut.BUS), _effect)


func close() -> void:
	_due.clear()
	for p in _voices:
		p.stop()
		p.queue_free()
	_voices.clear()
	if _effect != null:
		var bus := AudioServer.get_bus_index(AudioOut.BUS)
		if bus >= 0:
			for i in AudioServer.get_bus_effect_count(bus):
				if AudioServer.get_bus_effect(bus, i) == _effect:
					AudioServer.remove_bus_effect(bus, i)
					break
		_effect = null
	if AudioServer.get_bus_index(BUS) >= 0:
		AudioServer.remove_bus(AudioServer.get_bus_index(BUS))


## The game may turn the radio's bus down, or send it elsewhere: the sounds go with it.
func _follow_bus() -> void:
	var from := AudioServer.get_bus_index(AudioOut.BUS)
	var to := AudioServer.get_bus_index(BUS)
	if from < 0 or to < 0:
		return
	if AudioServer.get_bus_send(to) != AudioServer.get_bus_send(from):
		AudioServer.set_bus_send(to, AudioServer.get_bus_send(from))
	AudioServer.set_bus_volume_db(to, AudioServer.get_bus_volume_db(from))
	AudioServer.set_bus_mute(to, AudioServer.is_bus_mute(from))


func _exit_tree() -> void:
	close()


## A sound for what is seen at `due` ms.
func play(sound: String, due: float) -> void:
	if sound == "click":
		if due - _last_click < CLICK_GAP:
			return
		_last_click = due
	_due.append([sound, due])


## The light is sent elsewhere: the sounds of what is still to come aren't played.
func drop(now: float) -> void:
	if not _due.is_empty():
		_last_click = minf(_last_click, now)
	_due.clear()


## The output's own delay in ms: what the engine says, or, where it says nothing (macOS), the buffer the game asks for.
static func delay() -> float:
	var says := AudioServer.get_output_latency() * 1000.0
	return says if says > 0 else float(ProjectSettings.get_setting("audio/driver/output_latency", 15))


## Starts what is due, at the frame nearest to it, so that it is heard when its light is seen.
func step(now: float, frame_ms: float) -> void:
	_follow_bus()
	var ahead := delay() + frame_ms / 2.0 - SEEN
	while not _due.is_empty() and _due[0][1] <= now + ahead:
		var s: Array = _due.pop_front()
		_start(s[0], now)


func _start(sound: String, now: float) -> void:
	var v: float = level.call() if level.is_valid() else 0.0
	if v <= 0.0 or _voices.is_empty():
		return
	var p := _voices[_turn]
	_turn = (_turn + 1) % _voices.size()
	p.stream = _streams[sound]
	p.volume_db = linear_to_db(v)
	p.play()
	if played.size() < 1000:
		played.append([sound, now])


## Heights for the bars, 0 to 1, from the radio's own sound before its dip: low notes first. A quiet made-up movement
## where the engine gives none; flat while nothing sounds.
func read(now: float, sounding: bool, dipped: float, out: PackedFloat32Array) -> PackedFloat32Array:
	if sounding:
		_measure(out.size(), dipped)
	return shape(now, sounding, _bands, out)


## The loudest of each band now, on the scale the rules are written for: -100 decibels is 0 and -30 is 255.
func _measure(n: int, dipped: float) -> void:
	_bands.resize(n)
	var bus := AudioServer.get_bus_index(AudioOut.BUS)
	var analyser: AudioEffectSpectrumAnalyzerInstance = null
	if _effect != null and bus >= 0:
		for i in AudioServer.get_bus_effect_count(bus):
			if AudioServer.get_bus_effect(bus, i) == _effect:
				analyser = AudioServer.get_bus_effect_instance(bus, i) as AudioEffectSpectrumAnalyzerInstance
	if analyser == null:
		_bands.fill(0)
		return
	if _smooth.size() != n:
		_smooth.resize(n)
	var ratio := log(HIGH / LOW)
	for i in n:
		var m := analyser.get_magnitude_for_frequency_range(LOW * exp(ratio * i / n), LOW * exp(ratio * (i + 1) / n), AudioEffectSpectrumAnalyzerInstance.MAGNITUDE_MAX)
		_smooth[i] = SMOOTHING * _smooth[i] + (1 - SMOOTHING) * (m.x + m.y) / 2 * SCALE / dipped
		_bands[i] = floorf(clampf((linear_to_db(maxf(_smooth[i], 1e-9)) + 100.0) / 70.0, 0, 1) * 255.0)


## The bars from the bands' loudest, 0 to 255.
func shape(now: float, sounding: bool, bands: PackedFloat32Array, out: PackedFloat32Array) -> PackedFloat32Array:
	var n := out.size()
	if not sounding:
		_silent_since = INF
		for i in n:
			out[i] *= 0.8
		return out
	var top := 0.0
	var v := PackedFloat32Array()
	v.resize(n)
	for i in n:
		v[i] = bands[i] * (1 + 0.45 * i / n) # high notes carry less energy
		top = maxf(top, v[i])
	if top <= 0:
		if _silent_since == INF:
			_silent_since = now
		var made := 0.0 if now - _silent_since < 800 else 1.0
		for i in n:
			var w := sin(now / 210 + i * 0.9) * sin(now / 370 - i * 0.55) * sin(now / 900 + i * 0.21)
			out[i] = made * (0.08 + 0.34 * w * w)
		return out
	_silent_since = INF
	# Against the loudest lately, so a peak stands out; then each bar leans on its neighbours, so they make one shape,
	# and rises quickly and falls slowly at any frame rate.
	_peak = maxf(60, top if top > _peak else _peak * 0.995)
	for i in n:
		v[i] = minf(1, pow(v[i] / _peak, 2.6))
	if _held.size() != n:
		_held.resize(n)
	var dt := clampf(now - _read_at, 0, 100)
	_read_at = now
	var rise := 1 - exp(-dt / 45)
	var fall := 1 - exp(-dt / 140)
	for i in n:
		var near := 0.5 * v[i] + 0.25 * (v[maxi(0, i - 1)] + v[mini(n - 1, i + 1)])
		_held[i] += (near - _held[i]) * (rise if near > _held[i] else fall)
		out[i] = _held[i]
	return out
