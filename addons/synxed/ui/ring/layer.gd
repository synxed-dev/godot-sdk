## One thing the ring draws, by the painter's own function.
extends Control

var paint: Callable


func _init(name_ := "", fn := Callable()) -> void:
	if not name_.is_empty():
		name = name_
	paint = fn
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout_direction = Control.LAYOUT_DIRECTION_LTR


func _draw() -> void:
	if paint.is_valid():
		paint.call(self)
