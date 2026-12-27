## A 1-point line drawn on whole screen pixels, so it reads the same on every row at any scale
## (1 wide, white at 25%). Below 1 pixel a point is drawn as one pixel at a
## matching lower opacity, never split across two rows of different brightness.
extends Control

const Blend = preload("blend.gd")

var color := Color(1, 1, 1, 0.25):
	set(v):
		color = v
		queue_redraw()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout_direction = Control.LAYOUT_DIRECTION_LTR # never mirrored, even placed before it's in the tree
	# Moved by a scroll or a slide, it snaps again.
	set_notify_transform(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED or what == NOTIFICATION_RESIZED:
		queue_redraw()


## What is drawn, in screen pixels: [the rect, its colour]; an empty rect when nothing is.
func screen_line() -> Array:
	var t := get_global_transform_with_canvas()
	var vp := get_viewport()
	var to_screen := vp.get_final_transform() * t if vp != null else t
	var s := absf(to_screen.get_scale().y)
	if s <= 1e-5:
		return [Rect2(), color]
	var px := size.y * s # the line's height in screen pixels
	var rows := maxf(1.0, roundf(px))
	var c := color
	if px < 1.0:
		c.a *= px # one row, as faint as the thinner line would be over it
	var origin := to_screen * Vector2.ZERO
	var top := roundf(origin.y + (px - rows) / 2.0)
	return [Rect2(origin.x, top, size.x * absf(to_screen.get_scale().x), rows), c]


func _draw() -> void:
	var line := screen_line()
	var r: Rect2 = line[0]
	if r.size.y <= 0.0:
		return
	# Back from screen pixels to local units.
	var vp := get_viewport()
	var to_screen := vp.get_final_transform() * get_global_transform_with_canvas() if vp != null else get_global_transform_with_canvas()
	var inv := to_screen.affine_inverse()
	var a := inv * r.position
	var b := inv * r.end
	draw_rect(Rect2(0, a.y, size.x, b.y - a.y), Blend.col(line[1], false))
