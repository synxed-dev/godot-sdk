## A filled shape: a rounded rectangle, a circle, a ring or one of the design's outlines, with
## an image clipped to it where it has one. Edges are soft over one pixel at any scale. With
## `rim` set it draws only the glass rim round the same outline.
extends Control

const SvgPath = preload("svg_path.gd")
const RimProfile = preload("rim_profile.gd")
const Blend = preload("blend.gd")

enum Kind { ROUND_RECT, CIRCLE, PATH }

## The rim is a line just inside the edge, about 0.6 of a point wide at every size...
const RIM_POINTS := 0.6
## ...holding as much white as a line half a point wide at the measured figure.
const RIM_FIGURE_POINTS := 0.5
const RIM_STEP := 4.0
## What lies under a see-through fill, as Gamma shows it, on the player's dark surfaces.
const RIM_BEHIND_DEFAULT := 0.09

var kind: Kind = Kind.ROUND_RECT
var radius := 0.0
var path := PackedVector2Array()
var path_size := Vector2.ONE
## > 0: an inside ring of this width (the avatar ring).
var ring := 0.0
var color := Color.WHITE:
	set(v):
		color = v
		queue_redraw()
		if _rim_node != null:
			_rim_node.queue_redraw()
		for p in _passes:
			p.color = v
var texture: Texture2D
## Where the image is drawn, in this control's own coordinates.
var image_rect := Rect2()
var flip_x := false
## A rim drawn round this shape: its profile, or empty.
var rim_profile: Dictionary = {}
var rim_only := false
var _rim_node: Control
## A surface over the game or album art, drawn in two fitted passes when the game blends in
## linear light.
var surface := false
## Glass straight over the game: what is behind is blurred by this radius (design units,
## half the recipe's frost) and the colour laid over it in the shader, exactly in either blending.
var glass := 0.0
var _glass_material: ShaderMaterial
## Drawn straight over the game (the wheel's thumbs).
var on_game := false
## 1: a surface's darkening pass, 2: its light pass (children made by the surface itself).
var pass_mode := 0
var _passes: Array = []
## This surface's passes fitted with the layer below it ([K, P]), or empty.
var fit_override: Array = []:
	set(v):
		fit_override = v
		for p in _passes:
			p.fit_override = v
		queue_redraw()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout_direction = Control.LAYOUT_DIRECTION_LTR # never mirrored, even placed before it's in the tree


func set_round_rect(r: float) -> void:
	kind = Kind.ROUND_RECT
	radius = r
	_changed()


func set_circle(ring_width := 0.0) -> void:
	kind = Kind.CIRCLE
	ring = ring_width
	_changed()


func set_path(svg: String, box: Vector2) -> void:
	kind = Kind.PATH
	path = SvgPath.flatten(svg)
	path_size = box
	_changed()


func set_flip_x(flip: bool) -> void:
	if flip_x == flip:
		return
	flip_x = flip
	_changed()


func set_image(tex: Texture2D, where: Rect2) -> void:
	texture = tex
	image_rect = where
	queue_redraw()


## The glass rim, drawn on top of this shape, kept to the same outline.
func add_rim(profile: Dictionary) -> Control:
	if _rim_node == null:
		_rim_node = get_script().new()
		_rim_node.name = "rim"
		_rim_node.rim_only = true
		add_child(_rim_node)
	_rim_node.rim_profile = profile
	_copy_outline_to(_rim_node)
	return _rim_node


func rim():
	return _rim_node


func _changed() -> void:
	queue_redraw()
	if _rim_node != null:
		_copy_outline_to(_rim_node)
	for p in _passes:
		_copy_outline_to(p)


func _copy_outline_to(o) -> void:
	o.kind = kind
	o.radius = radius
	o.path = path
	o.path_size = path_size
	o.flip_x = flip_x
	o.size = size
	o.queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		if _rim_node != null:
			_rim_node.size = size
		for p in _passes:
			p.size = size


## Local units per screen pixel, for the soft edge.
func _pixel() -> float:
	var s := get_global_transform_with_canvas().get_scale().x
	var vp := get_viewport()
	if vp != null:
		s *= vp.get_final_transform().get_scale().x
	return 1.0 / s if s > 1e-5 else 1.0


## Local units per point (the player's CanvasLayer works in points).
func _point() -> float:
	var s := get_global_transform().get_scale().x
	return 1.0 / s if s > 1e-5 else 1.0


func outline() -> PackedVector2Array:
	var pts := PackedVector2Array()
	var w := size.x
	var h := size.y
	if w <= 0 or h <= 0:
		return pts
	match kind:
		Kind.CIRCLE:
			var c := size / 2
			var rad := minf(w, h) / 2
			# About one segment per 1.5 pixels of edge, so the outline doesn't sag inside the circle.
			var n := clampi(int(ceilf(TAU * rad / (_pixel() * 1.5))), 24, 512)
			for i in n:
				var a := TAU * i / n
				pts.append(c + Vector2(cos(a), sin(a)) * rad)
		Kind.PATH:
			for p in path:
				pts.append(Vector2(p.x / path_size.x * w, p.y / path_size.y * h))
		_:
			var rad := minf(radius, minf(w, h) / 2)
			if rad <= 0.01:
				pts.append_array([Vector2(0, 0), Vector2(w, 0), Vector2(w, h), Vector2(0, h)])
			else:
				var seg := clampi(int(ceilf(PI / 2 * rad / (_pixel() * 1.5))), 4, 128)
				_corner(pts, Vector2(w - rad, rad), rad, -90, 0, seg)
				_corner(pts, Vector2(w - rad, h - rad), rad, 0, 90, seg)
				_corner(pts, Vector2(rad, h - rad), rad, 90, 180, seg)
				_corner(pts, Vector2(rad, rad), rad, 180, 270, seg)
	if flip_x:
		var flipped := PackedVector2Array()
		for i in range(pts.size() - 1, -1, -1):
			flipped.append(Vector2(w - pts[i].x, pts[i].y))
		pts = flipped
	return pts


static func _corner(pts: PackedVector2Array, c: Vector2, rad: float, from_deg: float, to_deg: float, seg: int) -> void:
	for i in seg + 1:
		var a := deg_to_rad(lerpf(from_deg, to_deg, float(i) / seg))
		pts.append(c + Vector2(cos(a), sin(a)) * rad)


## +1 when the outline's normals (-e.y, e.x) point outwards, in y-down space.
static func _outward_sign(pts: PackedVector2Array) -> float:
	var area := 0.0
	var n := pts.size()
	for i in n:
		area += pts[i].x * pts[(i + 1) % n].y - pts[(i + 1) % n].x * pts[i].y
	# y down: a positive area is clockwise on screen, whose left normal (e.y, -e.x)... see _normals.
	return 1.0 if area < 0 else -1.0


static func _normals(pts: PackedVector2Array, sign: float) -> PackedVector2Array:
	var n := pts.size()
	var out := PackedVector2Array()
	out.resize(n)
	for i in n:
		var e1 := (pts[i] - pts[(i - 1 + n) % n]).normalized()
		var e2 := (pts[(i + 1) % n] - pts[i]).normalized()
		var nm := Vector2(-e1.y, e1.x) + Vector2(-e2.y, e2.x)
		out[i] = (nm.normalized() if nm.length_squared() > 1e-6 else Vector2(-e1.y, e1.x)) * sign
	return out


func _draw() -> void:
	var pts := outline()
	if pts.size() < 3:
		return
	var px := _pixel()
	if glass > 0 and pass_mode == 0 and texture == null:
		_draw_glass(pts, px)
		return
	if surface and pass_mode == 0 and Blend.linear and texture == null and not _passes.is_empty():
		return # the two passes draw it
	if rim_only:
		_draw_rim(pts, px)
	elif ring > 0 and kind == Kind.CIRCLE:
		_draw_ring(px)
	else:
		_draw_fill(pts, px)


## How this draws, as the game's viewport blends (called by the player when it changes).
func refresh_passes() -> void:
	if pass_mode != 0:
		return
	if glass > 0:
		queue_redraw()
		return
	if surface:
		_ensure_passes(Blend.linear and texture == null)
	else:
		material = Blend.premult_material() if Blend.linear and texture == null else null
	queue_redraw()


func _ensure_passes(on: bool) -> void:
	if _passes.is_empty() and on:
		for mode in [1, 2]:
			var p = get_script().new()
			p.name = "darken" if mode == 1 else "light"
			p.pass_mode = mode
			p.material = Blend.darken_material() if mode == 1 else Blend.light_material()
			p.fit_override = fit_override
			add_child(p)
			move_child(p, mode - 1)
			_passes.append(p)
	for p in _passes:
		p.visible = on
		if on:
			p.color = color
			_copy_outline_to(p)
			p.ring = ring


const GLASS_SHADER := preload("glass.gdshader")


func _draw_glass(pts: PackedVector2Array, px: float) -> void:
	if _glass_material == null:
		_glass_material = ShaderMaterial.new()
		_glass_material.shader = GLASS_SHADER
		material = _glass_material
	_glass_material.set_shader_parameter("fill_rgb", Vector3(color.r, color.g, color.b))
	_glass_material.set_shader_parameter("fill_alpha", color.a)
	_glass_material.set_shader_parameter("radius", glass / px)
	_glass_material.set_shader_parameter("linear_light", Blend.linear)
	# The vertices carry only coverage; the shader makes the colour.
	var n := pts.size()
	var normals := _normals(pts, _outward_sign(pts))
	var points := PackedVector2Array()
	var colors := PackedColorArray()
	var centre := Vector2.ZERO
	for p in pts:
		centre += p
	centre /= n
	points.append(centre)
	colors.append(Color(1, 1, 1, 1))
	for i in n:
		var off := normals[i] * (px * 0.5)
		points.append_array([pts[i] - off, pts[i] + off])
		colors.append_array([Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	var idx := PackedInt32Array()
	for i in n:
		var a := 1 + i * 2
		var b := 1 + ((i + 1) % n) * 2
		idx.append_array([0, a, b, a, a + 1, b + 1, a, b + 1, b])
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), idx, points, colors)


## The colour each vertex of this pass gets, for a coverage of 0 to 1.
func _pass_colour(c: Color, coverage: float) -> Color:
	var fit: Array = fit_override if not fit_override.is_empty() else Blend.fit_surface(c)
	var v: Vector3 = fit[0] if pass_mode == 1 else fit[1]
	var g := Color(Blend.to_gamma(v.x), Blend.to_gamma(v.y), Blend.to_gamma(v.z))
	if pass_mode == 1:
		return Color(1, 1, 1).lerp(g, coverage) # out = dst · K, nothing outside the shape
	return Color(g, coverage) # out = dst + P · coverage


## A vertex's colour: the shape's own, or its pass's, or fitted onto the player's surfaces.
func _vc(c: Color, coverage: float) -> Color:
	if pass_mode != 0:
		return _pass_colour(c, coverage)
	if texture != null:
		return Color(c, c.a * coverage)
	var b := Blend.col(c, on_game)
	if Blend.linear:
		return b if coverage >= 1 else Color(0, 0, 0, 0) # premultiplied
	return Color(b, b.a * coverage)


func _uv(p: Vector2) -> Vector2:
	if texture == null or image_rect.size.x <= 0 or image_rect.size.y <= 0:
		return Vector2(0.5, 0.5)
	return (p - image_rect.position) / image_rect.size


func _draw_fill(pts: PackedVector2Array, px: float) -> void:
	var n := pts.size()
	var normals := _normals(pts, _outward_sign(pts))
	var c := _vc(color, 1.0)
	var clear := _vc(color, 0.0)
	var points := PackedVector2Array()
	var colors := PackedColorArray()
	var uvs := PackedVector2Array()
	var centre := Vector2.ZERO
	for p in pts:
		centre += p
	centre /= n
	points.append(centre)
	colors.append(c)
	uvs.append(_uv(centre))
	for i in n:
		var off := normals[i] * (px * 0.5)
		var inner := pts[i] - off
		var outer := pts[i] + off
		points.append(inner)
		colors.append(c)
		uvs.append(_uv(inner))
		points.append(outer)
		colors.append(clear)
		uvs.append(_uv(outer))
	var idx := PackedInt32Array()
	for i in n:
		var a := 1 + i * 2
		var b := 1 + ((i + 1) % n) * 2
		idx.append_array([0, a, b, a, a + 1, b + 1, a, b + 1, b])
	var tex_rid := texture.get_rid() if texture != null else RID()
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), idx, points, colors, uvs, PackedInt32Array(), PackedFloat32Array(), tex_rid)


func _draw_ring(px: float) -> void:
	var c := size / 2
	var outer := minf(size.x, size.y) / 2
	var inner := maxf(0.0, outer - ring)
	var n := clampi(int(ceilf(TAU * outer / (_pixel() * 1.5))), 32, 512)
	var col := _vc(color, 1.0)
	var clear := _vc(color, 0.0)
	var h := px * 0.5
	var points := PackedVector2Array()
	var colors := PackedColorArray()
	for i in n:
		var a := TAU * i / n
		var d := Vector2(cos(a), sin(a))
		points.append_array([c + d * (outer + h), c + d * (outer - h), c + d * (inner + h), c + d * maxf(0.0, inner - h)])
		colors.append_array([clear, col, col, clear])
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), _band_indices(n), points, colors)


static func _band_indices(n: int) -> PackedInt32Array:
	var idx := PackedInt32Array()
	for i in n:
		var a := i * 4
		var b := ((i + 1) % n) * 4
		for k in 3:
			idx.append_array([a + k, a + k + 1, b + k + 1, a + k, b + k + 1, b + k])
	return idx


func _draw_rim(pts: PackedVector2Array, px: float) -> void:
	if rim_profile.is_empty():
		return
	var pt := _point()
	if RimProfile.is_wide(rim_profile):
		# A wide element's figure changes along its straight sides: give them vertices.
		var fine := PackedVector2Array()
		var step := RIM_STEP * pt
		for i in pts.size():
			var a := pts[i]
			var b := pts[(i + 1) % pts.size()]
			var parts := maxi(1, int(ceilf(a.distance_to(b) / step)))
			for k in parts:
				fine.append(a.lerp(b, float(k) / parts))
		pts = fine
	var n := pts.size()
	var sign := _outward_sign(pts)
	var normals := _normals(pts, sign)
	var w := RIM_POINTS * pt
	var we := maxf(w, px)
	var per_figure := RIM_FIGURE_POINTS * pt / we
	var h := px * 0.5
	var points := PackedVector2Array()
	var colors := PackedColorArray()
	for i in n:
		var p := pts[i]
		var nm := normals[i]
		var facing := _facing_at(pts, i, sign)
		# The profile's angles are y up.
		var figure := RimProfile.figure_at(rim_profile, Vector2(facing.x, -facing.y), p.x / size.x, p.y / size.y)
		var c := _rim_colour(clampf(color.a * figure * per_figure, 0, 1))
		var clear := Color(0, 0, 0, 0) if Blend.linear else Color(c, 0.0)
		points.append_array([p + nm * h, p - nm * h, p - nm * maxf(h, we - h), p - nm * (we + h)])
		colors.append_array([clear, c, c, clear])
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), _band_indices(n), points, colors)


## The rim's white at opacity a. In linear light it is light added over its own shape's fill,
## worked out from that fill as Gamma shows it.
func _rim_colour(a: float) -> Color:
	if not Blend.linear:
		return Color(color, a)
	var under = get_parent()
	var fill: Color = under.color if under != null and "color" in under else Color(0, 0, 0, 0)
	var lum := 0.2126 * fill.r + 0.7152 * fill.g + 0.0722 * fill.b
	var behind := fill.a * lum + (1 - fill.a) * RIM_BEHIND_DEFAULT
	var light := Blend.to_linear(a + (1 - a) * behind) - Blend.to_linear(behind)
	var g := Blend.to_gamma(light)
	return Color(g, g, g, 0) # premultiplied: light only


static func _facing_at(pts: PackedVector2Array, i: int, sign: float) -> Vector2:
	var n := pts.size()
	var d1 := pts[i] - pts[(i - 1 + n) % n]
	var d2 := pts[(i + 1) % n] - pts[i]
	var l1 := d1.length()
	var l2 := d2.length()
	if l1 < 1e-6:
		d1 = d2
	elif l2 < 1e-6:
		d2 = d1
	var e: Vector2
	if l1 > 1.5 * l2:
		e = d1.normalized()
	elif l2 > 1.5 * l1:
		e = d2.normalized()
	else:
		e = d1.normalized() + d2.normalized()
	var nm := Vector2(-e.y, e.x)
	return nm.normalized() * sign if nm.length_squared() > 1e-12 else Vector2(-d1.y, d1.x).normalized() * sign
