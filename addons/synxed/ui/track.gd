## A progress track: the waveform at its start, then the line.
extends RefCounted

const B = preload("build.gd")
const Kit = preload("kit.gd")
const ProgressLine = preload("progress_line.gd")

var root: Control
var wave
var line
var _wave_end := 0.0
var _end := 0.0


func _init(parent: Node, x: float, y: float, w: float, h: float, wave_icon: String, wave_w: float, wave_h: float, wave_end: float, centre_y: float) -> void:
	root = B.box("progress-track", parent, x, y, w, h)
	_wave_end = wave_end
	_end = w
	wave = B.icon("waveform", root, -1.25, -1.25, wave_w, wave_h, wave_icon, Kit.WHITE)
	# The line's box is the track's width, centred on the waveform's middle line.
	line = ProgressLine.new()
	line.name = "line"
	line.position = Vector2(0, centre_y - 1.25 - 1)
	line.size = Vector2(w, 4.5)
	line.from = wave_end
	root.add_child(line)
	set_fraction(0)


func set_colour(c: Color) -> void:
	wave.color = c
	line.played = c


func set_fraction(f: float) -> void:
	var x := _wave_end + clampf(f, 0, 1) * (_end - _wave_end)
	line.head = roundf(x * 4) / 4


func head() -> float:
	return line.head
