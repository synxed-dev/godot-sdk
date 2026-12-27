## An icon or image drawn in its box, tinted.
extends Control

const Blend = preload("blend.gd")

var texture: Texture2D:
	set(v):
		texture = v
		queue_redraw()
var color := Color.WHITE:
	set(v):
		if color != v:
			color = v
			queue_redraw()
var flip_h := false
## A mask for the layers under it (the lists' fades), not drawn: never corrected.
var mask := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout_direction = Control.LAYOUT_DIRECTION_LTR # never mirrored, even placed before it's in the tree


func _draw() -> void:
	if texture == null:
		return
	var r := Rect2(Vector2.ZERO, size)
	if flip_h:
		r = Rect2(Vector2(size.x, 0), Vector2(-size.x, size.y))
	draw_texture_rect(texture, r, false, color if mask else Blend.col(color))


## Premultiplied in linear light (called by the player when the game's blending changes).
func refresh_passes() -> void:
	if mask:
		return
	material = Blend.premult_material() if Blend.linear else null
	queue_redraw()
