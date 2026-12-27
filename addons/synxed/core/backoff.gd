## Growing gaps between retries, with a little jitter.
extends RefCounted

var _first := 2.0
var _max := 300.0
var failures := 0


func _init(first_seconds := 2.0, max_seconds := 300.0) -> void:
	_first = first_seconds
	_max = max_seconds


func reset() -> void:
	failures = 0


## Records a failure and returns how long to wait before the next try.
func fail() -> float:
	var gap := _first * pow(2.0, mini(failures, 16))
	failures += 1
	gap = minf(gap, _max)
	return gap * (0.9 + 0.2 * randf())
