## The progress line after the waveform: drawn in the played colour from the waveform's
## end up to the playhead, white at 30% after it. 2.5 wide with round caps. Never dragged.
extends Control

const Kit = preload("kit.gd")
const Blend = preload("blend.gd")

var from := 0.0
var thickness := 2.5
var head := -1.0:
	set(v):
		if not is_equal_approx(v, head):
			head = v
			queue_redraw()
var played := Color.WHITE:
	set(v):
		if v != played:
			played = v
			queue_redraw()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout_direction = Control.LAYOUT_DIRECTION_LTR # never mirrored, even placed before it's in the tree


func _draw() -> void:
	var x := clampf(from if head < 0 else head, from, size.x)
	var cy := size.y / 2.0
	if x > from + 0.1:
		_pill(from, x, cy, played)
	_pill(x, size.x, cy, Kit.TRACK_REST)


func _pill(x0: float, x1: float, cy: float, c: Color) -> void:
	c = Blend.col(c)
	var h := thickness / 2.0
	var px := 1.0
	var s := get_global_transform_with_canvas().get_scale().x * get_viewport().get_final_transform().get_scale().x
	if s > 1e-5:
		px = 1.0 / s
	var pts := PackedVector2Array()
	const SEG := 8
	for i in SEG + 1:
		var a := -PI / 2 + PI * i / SEG
		pts.append(Vector2(x1 + cos(a) * h, cy + sin(a) * h))
	for i in SEG + 1:
		var a := PI / 2 + PI * i / SEG
		pts.append(Vector2(x0 + cos(a) * h, cy + sin(a) * h))
	var n := pts.size()
	var centre := Vector2((x0 + x1) / 2.0, cy)
	var points := PackedVector2Array([centre])
	var colors := PackedColorArray([c])
	var clear := Color(0, 0, 0, 0) if Blend.linear else Color(c, 0.0)
	for p in pts:
		var on := Vector2(clampf(p.x, x0, x1), cy)
		var d := p - on
		var nm := d.normalized() if d.length_squared() > 1e-8 else Vector2.UP
		points.append_array([p - nm * px * 0.5, p + nm * px * 0.5])
		colors.append_array([c, clear])
	var idx := PackedInt32Array()
	for i in n:
		var a := 1 + i * 2
		var b := 1 + ((i + 1) % n) * 2
		idx.append_array([0, a, b, a, a + 1, b + 1, a, b + 1, b])
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), idx, points, colors)


## Premultiplied in linear light (called by the player when the game's blending changes).
func refresh_passes() -> void:
	material = Blend.premult_material() if Blend.linear else null
	queue_redraw()
