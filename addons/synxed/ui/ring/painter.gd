## Draws the ring: into a picture of its own the size of the screen, in pixels, which over.gdshader lays over the game.
## Everything is drawn in gamma there, so the ring looks the same whatever the game's renderer.
extends RefCounted

const N = preload("numbers.gd")
const Motion = preload("motion.gd")
const Icons = preload("icons.gd")
const Lettering = preload("lettering.gd")
const Layer = preload("layer.gd")
const Kit = preload("../kit.gd")
const Look = preload("../look.gd")

const LINE := Color(210 / 255.0, 196 / 255.0, 160 / 255.0, 0.24)
const FACE_SPAN := 1.256 # a face is drawn as large as in the lit spot, and shown smaller at rest
const SHADOW := 90.0
## The gold band and its glow, by points from the lit spot's centre.
const GLOW := [[34, 210, 140, 20, 0], [38, 210, 140, 20, .08], [40, 224, 158, 40, .12], [41, 224, 158, 36, .24], [42, 224, 158, 34, .5],
	[44.6, 228, 160, 26, .74], [46, 232, 182, 66, .9], [47.4, 246, 211, 108, 1], [48.8, 253, 230, 138, 1], [50, 244, 209, 106, 1],
	[51.4, 228, 178, 64, .88], [53, 228, 158, 26, .68], [55, 224, 150, 24, .51], [57.5, 216, 146, 26, .36], [61, 214, 150, 30, .31],
	[66, 208, 148, 36, .24], [78, 202, 148, 44, .165], [100, 200, 146, 44, .07], [130, 200, 146, 44, 0]]

## What the card shows and where, set by the ring: boxes in points of the screen.
var box := {}
var fonts := {}
var up := false

var over: ColorRect
var picture: SubViewport
var root: Layer
var lines: Layer
var spots: Array = []
var arrow: Layer
var card: Layer
var glass: ColorRect
var pic: ColorRect
var words: Layer
var wave: Layer
var bar: Layer
var play: ColorRect
var buttons: Layer
var note: Layer
var menu: Layer
var close: Layer

var v # the ring
var px := 1.0 # pixels to a point
var l: N.Layout
var origin := Vector2.ZERO # the ring's centre on the screen, in points
var gold := Color.html("#FBBA23")
var trace := Color(215 / 255.0, 184 / 255.0, 96 / 255.0)
var fill := Color.html("#F2BB2F")
var ink := Color.html("#191713")
var _frame: Motion.Frame
var _places: Array = []
var _bars := PackedFloat32Array()
var _bars_alpha := 0.0
var _bars_from := 0.0
var _glow: ShaderMaterial
var _mark: ShaderMaterial


func build(view) -> void:
	v = view
	picture = SubViewport.new()
	picture.name = "ring-picture"
	picture.transparent_bg = true
	picture.disable_3d = true
	picture.gui_disable_input = true
	picture.render_target_update_mode = SubViewport.UPDATE_DISABLED
	v.add_child(picture)
	over = ColorRect.new()
	over.name = "over"
	over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	over.material = _material("over")
	over.material.set_shader_parameter("ring", picture.get_texture())
	v.add_child(over)
	root = _layer("root", Callable(), picture, 0)
	lines = _layer("lines", _draw_lines, root, 0)
	_glow = _material("glow")
	_mark = _material("mark")
	for i in N.SPOTS:
		var s := {"light": -1.0, "grow": -1.0, "alpha": -1.0, "face": null, "was": null}
		s.node = _layer("spot-%d" % i, Callable(), root, 1)
		s.disc = _layer("disc", _draw_disc.bind(s), s.node)
		s.glow = ColorRect.new()
		s.glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		s.glow.material = _glow
		s.node.add_child(s.glow)
		s.name = _layer("face", _draw_face.bind(s, "face"), s.node)
		s.old = _layer("face-before", _draw_face.bind(s, "was"), s.node)
		s.queued = _layer("queued", _draw_queued, s.node)
		s.queued.visible = false
		spots.append(s)
	arrow = _layer("arrow", _draw_arrow, root, 40)
	card = _layer("card", Callable(), root, 50)
	glass = _rect("glass", "card", card)
	pic = _rect("picture", "picture", card)
	words = _layer("words", _draw_words, card)
	wave = _layer("wave", _draw_wave, card)
	bar = _layer("progress", _draw_bar, card)
	play = _rect("play", "play", card)
	buttons = _layer("buttons", _draw_buttons, card)
	note = _layer("note", _draw_note, card)
	close = _layer("close", _draw_close, root, 60)
	menu = _layer("menu", _draw_menu, root, 70)


static func _material(shader: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://addons/synxed/ui/ring/%s.gdshader" % shader)
	return m


func _layer(name_: String, fn: Callable, parent: Node, z := 0) -> Layer:
	var n := Layer.new(name_, fn)
	n.z_index = z
	parent.add_child(n)
	return n


func _rect(name_: String, shader: String, parent: Node) -> ColorRect:
	var r := ColorRect.new()
	r.name = name_
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.material = _material(shader)
	parent.add_child(r)
	return r


## One of the ring's golds in the look's accent: as far from it in hue, and as pale or dark beside it, as that gold is
## from the ring's flat one. The player's own accent counts as the flat gold, so it gives the ring's golds exactly.
static func tinted(c: Color, accent: Color) -> Color:
	var flat := Color.html("#FBBA23")
	if accent.to_html(false) == Kit.parse_hex("#FFB90F").to_html(false) or accent.to_html(false) == flat.to_html(false):
		return c
	var a := _hsl(accent)
	var g := _hsl(c)
	var f := _hsl(flat)
	var light := a.z + (1 - a.z) * (g.z - f.z) / (1 - f.z) if g.z >= f.z else a.z * g.z / f.z
	return _from_hsl(Vector3(fposmod(a.x + g.x - f.x, 360), minf(1, a.y * g.y / f.y), light), c.a)


static func _hsl(c: Color) -> Vector3:
	var hi := maxf(c.r, maxf(c.g, c.b))
	var lo := minf(c.r, minf(c.g, c.b))
	var d := hi - lo
	var l_ := (hi + lo) / 2
	if d < 1e-6:
		return Vector3(0, 0, l_)
	var h: float
	if hi == c.r:
		h = fposmod((c.g - c.b) / d, 6)
	elif hi == c.g:
		h = (c.b - c.r) / d + 2
	else:
		h = (c.r - c.g) / d + 4
	return Vector3(h * 60, d / (1 - absf(2 * l_ - 1)), l_)


static func _from_hsl(v: Vector3, alpha: float) -> Color:
	var a := v.y * minf(v.z, 1 - v.z)
	var out := []
	for n in [0, 8, 4]:
		var k := fposmod(n + v.x / 30, 12)
		out.append(roundf((v.z - a * maxf(-1, minf(minf(k - 3, 9 - k), 1))) * 255) / 255)
	return Color(out[0], out[1], out[2], alpha)


## What is drawn on the play button: dark on a light accent, white on a dark one.
static func ink_on(accent: Color) -> Color:
	return Color.html("#191713") if accent.srgb_to_linear().get_luminance() > 0.179 else Color.WHITE


func set_accent(accent: Color) -> void:
	gold = tinted(Color.html("#FBBA23"), accent)
	ink = ink_on(gold)
	fill = tinted(Color.html("#F2BB2F"), accent)
	trace = tinted(Color8(215, 184, 96), accent)
	var g := Gradient.new()
	var at := PackedFloat32Array()
	var colours := PackedColorArray()
	for s in GLOW:
		at.append(s[0] / N.GLOW)
		var c := tinted(Color8(s[1], s[2], s[3]), accent)
		colours.append(Color(c, s[4]))
	g.offsets = at
	g.colors = colours
	var t := GradientTexture1D.new()
	t.width = 1024
	t.gradient = g
	_glow.set_shader_parameter("by_distance", t)
	for p in [["middle", "#FBBD30", 1.0], ["second", "#EEAA1E", 1.0], ["third", "#DC9614", 1.0], ["last", "#CB870F", 1.0], ["line", "#FFD66E", 0.85]]:
		var c := tinted(Color.html(p[1]), accent)
		play.material.set_shader_parameter(p[0], Vector4(c.r, c.g, c.b, p[2]))
	redraw()


func redraw() -> void:
	for n in [lines, arrow, words, wave, bar, buttons, note, close, menu]:
		n.queue_redraw()
	for s in spots:
		s.disc.queue_redraw()
		s.name.queue_redraw()
		s.old.queue_redraw()
		s.queued.queue_redraw()


## The room the ring has, in points, and how many pixels a point is.
func size(layout: N.Layout, screen: Vector2, centre: Vector2, pixels: float) -> void:
	l = layout
	up = l.up
	px = pixels
	origin = centre
	var want := Vector2i((screen * px).ceil()).clamp(Vector2i(2, 2), Vector2i(8192, 8192))
	if picture.size != want:
		picture.size = want
	over.size = screen
	var m: ShaderMaterial = over.material
	m.set_shader_parameter("ring_scale", screen * px / Vector2(want))
	m.set_shader_parameter("pixels", screen * px)
	m.set_shader_parameter("blur", 9.0 * px)
	m.set_shader_parameter("card_blur", 16.6 * px)
	for s in spots:
		s.light = -1.0
	redraw()


## The card's boxes changed.
func placed(cover: bool) -> void:
	glass.visible = not up
	var m: ShaderMaterial = over.material
	if up:
		m.set_shader_parameter("card", Vector4.ZERO)
	else:
		var k := l.s * px
		var c: Rect2 = _px(box.card)
		var around := c.grow(SHADOW * k)
		glass.position = around.position
		glass.size = around.size
		var g: ShaderMaterial = glass.material
		g.set_shader_parameter("box", around.size)
		g.set_shader_parameter("card", Vector4(SHADOW * k, SHADOW * k, c.size.x, c.size.y))
		g.set_shader_parameter("corner", 32.0 * k)
		g.set_shader_parameter("corner_first", (32.0 if cover else 84.0) * k)
		g.set_shader_parameter("unit", k)
		m.set_shader_parameter("card", Vector4(c.position.x, c.position.y, c.size.x, c.size.y))
		m.set_shader_parameter("card_round", 32.0 * k)
	_at(pic, _px(box.pic))
	_at(play, _px(box.play))
	play.pivot_offset = play.size / 2
	play.material.set_shader_parameter("width", play.size.x)
	play.material.set_shader_parameter("unit", (l.s if not up else 1.0) * px)
	redraw()


static func _at(c: Control, r: Rect2) -> void:
	c.position = r.position
	c.size = r.size


func _px(r: Rect2) -> Rect2:
	return Rect2(r.position * px, r.size * px)


## The card's picture: the character in its circle, or a cover. own: the player's own character, which stands in it.
func set_picture(tex: Texture2D, cover: bool, own: bool) -> void:
	var m: ShaderMaterial = pic.material
	var size_ := pic.size
	m.set_shader_parameter("picture", tex)
	m.set_shader_parameter("has_picture", tex != null)
	m.set_shader_parameter("box", size_)
	var k := (1.0 if up else l.s) * px
	m.set_shader_parameter("corner", 6.0 * k if cover else size_.x / 2)
	m.set_shader_parameter("line", 0.0 if cover else 3.5 * k)
	m.set_shader_parameter("inset", 0.0 if cover else 3.0 * k)
	m.set_shader_parameter("empty", Vector4(1, 1, 1, 0.06 if cover else 0.0))
	var place := Vector4(0, 0, 1, 1)
	if tex != null and tex.get_width() > 0 and tex.get_height() > 0:
		var aspect := float(tex.get_width()) / tex.get_height()
		var in_ := 0.0 if cover else 3.0 * k / size_.x
		var room := 1.0 - 2 * in_
		if own:
			place = Vector4(0.5 - 0.43 * room, 1 - in_ - 0.86 * room / aspect, 0.86 * room, 0.86 * room / aspect)
		else:
			var there := size_.x / size_.y
			var w := room * maxf(1.0, aspect / there)
			var h := room * maxf(1.0, there / aspect)
			place = Vector4(0.5 - w / 2, 0.5 - h / 2, w, h)
	m.set_shader_parameter("place", place)


## What a spot holds: {"name": …} or {"name": …, "mark": texture}; null for nothing.
func set_face(i: int, face, was = null) -> void:
	var s: Dictionary = spots[i]
	s.was = was
	s.old.queue_redraw()
	if s.face == face:
		return
	s.face = face
	s.name.queue_redraw()


# ---- every frame ----

## places: each spot's {"f": how far round, "alpha": how far come in, "left": how much of its face before is left}.
func show(frame: Motion.Frame, places: Array, heights: PackedFloat32Array, bars_alpha: float, bars_from: float) -> void:
	_frame = frame
	_places = places
	_bars = heights
	_bars_alpha = bars_alpha
	_bars_from = bars_from
	lines.queue_redraw()
	var n := places.size()
	var order := range(n)
	order.sort_custom(func(a, b): return frame.light[a] < frame.light[b] or (frame.light[a] == frame.light[b] and a < b))
	for rank in n:
		spots[order[rank]].node.z_index = 1 + rank
	for i in N.SPOTS:
		var s: Dictionary = spots[i]
		s.node.visible = i < n
		if i >= n:
			continue
		var p: Dictionary = places[i]
		s.node.position = ((origin + l.way(p.f)) * px)
		s.node.modulate.a = p.alpha
		var light := frame.light[i]
		var grow := frame.grow[i]
		if light != s.light or grow != s.grow:
			s.light = light
			s.grow = grow
			s.disc.queue_redraw()
			var size_ := 1 + (N.LIT / N.SPOT - 1) * grow
			var g := N.GLOW * l.r / N.LIT * size_ * px
			s.glow.visible = light > 0.005
			s.glow.modulate.a = light
			s.glow.position = Vector2(-g, -g)
			s.glow.size = Vector2(2 * g, 2 * g)
			var shown := size_ / FACE_SPAN
			s.name.scale = Vector2(shown, shown)
			s.old.scale = s.name.scale
			s.queued.position = Vector2(0.71, -0.71) * l.r * size_ * px
		var full := 0.52 + 0.48 * light
		s.name.modulate.a = full * (1 - p.left)
		s.old.modulate.a = full * p.left
	arrow.visible = frame.arrow >= 0 and frame.arrow < n
	if arrow.visible:
		arrow.modulate.a = frame.arrow_alpha
		arrow.queue_redraw()


# ---- drawing, in pixels ----

func _draw_lines(c: Control) -> void:
	if l == null or _frame == null:
		return
	var n := _places.size()
	var k := l.s * px
	if n == 0:
		var all := PackedVector2Array()
		for i in 161:
			all.append((origin + l.way(i / 160.0)) * px)
		c.draw_polyline(all, LINE, maxf(px, 1.2 * k), true)
	for i in n:
		var from: float = _places[i].f
		var to: float = _places[i + 1].f if i + 1 < n else _places[0].f + 1
		var pts := _joined(from, to)
		if pts.size() < 2:
			continue
		c.draw_polyline(pts, LINE, maxf(px, 1.2 * k), true)
		if _frame.lines[i] > 0.01:
			c.draw_polyline(pts, Color(trace, _frame.lines[i]), maxf(1.5 * px, 2.4 * k), true)
	if _bars_alpha > 0.01:
		var count := _bars.size()
		for i in count:
			var off := (float(i) / (count - 1) - 0.5) * 2 * N.BARS_SPAN
			var p := l.way(_bars_from + (N.BARS_FROM + off) / N.SPOTS)
			var d := p.normalized()
			var at := (origin + p) * px
			var a := _bars_alpha * (1 - maxf(0, absf(off) - 3.4) / 1.4)
			if a <= 0:
				continue
			var w := maxf(1.5 * px, (N.BAR_W if _bars[i] > 0.04 else 2.6) * k)
			c.draw_line(at - d * 2 * k, at + d * (2 + _bars[i] * N.BAR_MAX) * k, Color(gold, a), w, true)


## The ring's line from one place on it to another, clear of the spots at both ends.
func _joined(from: float, to: float) -> PackedVector2Array:
	var a := l.way(from)
	var b := l.way(to)
	var out := PackedVector2Array()
	var n := maxi(2, ceili(absf(to - from) * 160))
	for i in n + 1:
		var p := l.way(from + (to - from) * i / n)
		if p.distance_to(a) >= l.r and p.distance_to(b) >= l.r:
			out.append((origin + p) * px)
	return out


func _draw_disc(c: Control, s: Dictionary) -> void:
	if l == null or s.light < 0:
		return
	var r: float = l.r * (1 + (N.LIT / N.SPOT - 1) * s.grow) * px
	c.draw_circle(Vector2.ZERO, r, Color(8 / 255.0, 7 / 255.0, 5 / 255.0, 0.42 + 0.44 * s.light), true, -1, true)
	if s.light < 0.99:
		c.draw_circle(Vector2.ZERO, r, Color(1, 1, 1, 0.18 * (1 - s.light)), false, maxf(px, 1.3 * l.s * px), true)


func _draw_face(c: Control, s: Dictionary, which: String) -> void:
	var f = s[which]
	if f == null or l == null:
		return
	var k := l.s * px
	var tex: Texture2D = f.get("mark")
	c.material = _mark if tex != null else null
	if tex != null:
		var w := 2 * N.SPOT * k * FACE_SPAN * 0.75
		var z := tex.get_size() * (w / maxf(tex.get_width(), tex.get_height()))
		c.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		c.draw_texture_rect(tex, Rect2(-z / 2, z), false)
		return
	var set_ := Lettering.set_lines(f.name, N.MARK * k * FACE_SPAN, Lettering.width_of)
	var size_ := int(set_.px)
	if size_ < 1:
		return
	var tall: float = (set_.lines.size() - 1) * Lettering.PITCH * size_ + Lettering.CAP * size_
	for i in set_.lines.size():
		var t: String = set_.lines[i]
		var f2 := Lettering.font_for(t)
		var wide := f2.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, size_).x
		var at := Vector2(-wide / 2, -tall / 2 + Lettering.CAP * size_ + i * Lettering.PITCH * size_)
		c.draw_string(f2, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, size_, Color.WHITE)


## The small mark on the item that waits for the song's end.
func _draw_queued(c: Control) -> void:
	if l == null:
		return
	var r := maxf(5.0, 9.0 * l.s) * px
	c.draw_circle(Vector2.ZERO, r + 1.5 * px, Color(0.05, 0.05, 0.05), true, -1, true)
	c.draw_circle(Vector2.ZERO, r, gold, true, -1, true)
	var a := r * 0.5
	for d in [Vector2(a, 0), Vector2(0, a)]:
		c.draw_line(-d, d, ink, maxf(1.0, r * 0.24), true)


func _draw_arrow(c: Control) -> void:
	if _frame == null or _frame.arrow < 0 or _frame.arrow >= _places.size():
		return
	var p := l.way(_places[_frame.arrow].f + _frame.arrow_behind / _places.size())
	var k := l.s * px
	var w := (8.0 * px if up else N.ARROW_W * k) / 2
	var h := (10.0 * px if up else N.ARROW_H * k) / 2
	var far := p.length() - (l.r * N.LIT / N.SPOT + 11 if up else N.ARROW * l.s)
	c.draw_set_transform((origin + p.normalized() * far) * px, p.angle())
	var pts := PackedVector2Array([Vector2(-w + 0.5 * px, 0), Vector2(w - 0.5 * px, -h + 0.5 * px), Vector2(w - 0.5 * px, h - 0.5 * px)])
	_solid(c, pts, gold, maxf(px, 1.4 * k))
	c.draw_set_transform(Vector2.ZERO)


## A shape with round corners: filled, and stroked in the same colour.
static func _solid(c: Control, pts: PackedVector2Array, col: Color, stroke: float) -> void:
	c.draw_colored_polygon(pts, col)
	var line := pts.duplicate()
	line.append(pts[0])
	c.draw_polyline(line, col, stroke, true)
	for p in pts:
		c.draw_circle(p, stroke / 2, col, true, -1, true)


func _text(c: Control, t: String, r: Rect2, size_: float, weight: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT, tabular := false) -> void:
	if t.is_empty():
		return
	var f := Kit.font_for(weight, t, tabular)
	var own := Kit.font(weight)
	var s := maxi(1, roundi(size_ * px))
	var b := _px(r)
	# The line's place from the player's own font alone, whatever letters the text has.
	var base := b.position.y + (b.size.y - own.get_ascent(s) - own.get_descent(s)) / 2 + own.get_ascent(s)
	var x := b.position.x
	if align != HORIZONTAL_ALIGNMENT_LEFT:
		var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, s).x
		x += (b.size.x - w) * (0.5 if align == HORIZONTAL_ALIGNMENT_CENTER else 1.0)
	c.draw_string(f, Vector2(x, base), t, HORIZONTAL_ALIGNMENT_LEFT, -1, s, col)


func _draw_words(c: Control) -> void:
	if v.content.is_empty() or not box.has("title"):
		return
	var align := HORIZONTAL_ALIGNMENT_CENTER if up else HORIZONTAL_ALIGNMENT_LEFT
	_text(c, fonts.title[0], box.title, fonts.title[1], Kit.Weight.MEDIUM, Color.WHITE, align)
	_text(c, fonts.sub[0], box.sub, fonts.sub[1], Kit.Weight.REGULAR, gold if v.content.gold else Color.html("#B9B7B2"), align)
	_text(c, fonts.third[0], box.third, fonts.third[1], Kit.Weight.REGULAR, gold if v.content.acts else Color.html("#96948F"), align)


## A station's bars grow from the middle, a playlist's from the bottom, and a DJ mix's turn into a line from the right.
func _draw_wave(c: Control) -> void:
	if not box.has("wave"):
		return
	var b := _px(box.wave)
	var heights: PackedFloat32Array = v.heights
	var n := heights.size()
	var unit := px * (1.0 if up else l.s)
	var pitch := (b.size.x - N.WAVE_BAR_W * px) / (n - 1)
	var w := minf(N.WAVE_BAR_W * px, pitch * 0.6)
	var from_middle: bool = v.wave_kind == "station"
	var solid := roundi(n * (1 - v.wave_line)) if v.wave_kind == "show" else n
	for i in solid:
		var h := maxf(4.5 * px, heights[i] * b.size.y)
		var y := b.get_center().y - h / 2 if from_middle else b.end.y - h
		c.draw_rect(Rect2(b.position.x + i * pitch, y, w, h), gold)
	if solid < n:
		var pts := PackedVector2Array()
		for i in range(maxi(0, solid - 1), n):
			pts.append(Vector2(b.position.x + i * pitch + w / 2, b.end.y - 2 * px - maxf(0, heights[i] * (b.size.y - 4 * px))))
		if pts.size() > 1:
			c.draw_polyline(pts, gold, 2.6 * px, true)
			for p in pts:
				c.draw_circle(p, 1.3 * px, gold, true, -1, true)
	if box.has("meter") and v.meter_shown():
		var m := _px(box.meter)
		for i in 4:
			var h := maxf(4 * unit, v.meter[i] * m.size.y)
			c.draw_rect(Rect2(m.position.x + i * 6.3 * unit, m.end.y - h, 4.2 * unit, h), gold)


func _draw_bar(c: Control) -> void:
	if not box.has("bar"):
		return
	var b := _px(box.bar)
	var k := px * (1.0 if up else l.s)
	_capsule(c, b, Color(1, 1, 1, 0.16))
	var f: float = v.progress
	if f > 0:
		_capsule(c, Rect2(b.position, Vector2(maxf(b.size.y, b.size.x * f), b.size.y)), fill)
	c.draw_circle(Vector2(b.position.x + b.size.x * f, b.get_center().y), 5.5 * k, gold, true, -1, true)
	var grey := Color.html("#D6D4CF")
	_text(c, v.time_now, box.elapsed, fonts.time, Kit.Weight.REGULAR, grey, HORIZONTAL_ALIGNMENT_LEFT, true)
	_text(c, v.time_left, box.left, fonts.time, Kit.Weight.REGULAR, grey, HORIZONTAL_ALIGNMENT_RIGHT, true)


static func _capsule(c: Control, r: Rect2, col: Color) -> void:
	var s := StyleBoxFlat.new()
	s.bg_color = col
	s.set_corner_radius_all(ceili(r.size.y / 2))
	c.draw_style_box(s, r)


func _draw_buttons(c: Control) -> void:
	if not box.has("shuffle"):
		return
	var k := px * (1.0 if up else l.s)
	for b in ["shuffle", "back", "play", "forward", "repeat", "dots"]:
		if b == "dots" and not v.dots_shown():
			continue
		var r := _px(box[b])
		var s: float = v.pressed(b)
		c.draw_set_transform(r.get_center(), 0, Vector2(s, s))
		var col: Color = Color.WHITE
		match b:
			"shuffle":
				col = gold if v.shuffle_gold else Color.WHITE
				if not v.can("shuffle"):
					col.a = 0.38
				_stroked(c, Icons.SHUFFLE, k, 1.6, col)
			"repeat":
				_stroked(c, Icons.REPEAT, k, 1.5, Color.html("#C4C3C0"))
			"back", "forward":
				if not v.can(b):
					col.a = 0.38
				_double(c, k * (-1 if b == "back" else 1), k, col)
			"play":
				if v.playing:
					for x in [-6.5, 4.5]:
						var st := StyleBoxFlat.new()
						st.bg_color = ink
						st.set_corner_radius_all(maxi(1, roundi(k)))
						c.draw_style_box(st, Rect2(Vector2(x - 1.5, -10) * k, Vector2(5, 20) * k))
				else:
					_solid(c, PackedVector2Array([Vector2(-6, -8.5) * k, Vector2(-6, 8.5) * k, Vector2(8, 0) * k]), Color.WHITE, 2 * k)
			"dots":
				for x in [-7, 0, 7]:
					c.draw_circle(Vector2(x, 0) * k, 2.2 * k, gold, true, -1, true)
	c.draw_set_transform(Vector2.ZERO)
	play.scale = Vector2.ONE * v.pressed("play")
	play.material.set_shader_parameter("on", 1.0 if v.playing else 0.0)


static func _stroked(c: Control, icon: Array, k: float, w: float, col: Color) -> void:
	for path in icon:
		var pts := PackedVector2Array()
		for i in range(0, path.size(), 2):
			pts.append(Vector2(path[i], path[i + 1]) * k)
		c.draw_polyline(pts, col, w * k, true)
		if col.a >= 1:
			c.draw_circle(pts[0], w * k / 2, col, true, -1, true)
			c.draw_circle(pts[pts.size() - 1], w * k / 2, col, true, -1, true)


## Two triangles after each other, to the right with x above 0.
static func _double(c: Control, x: float, y: float, col: Color) -> void:
	for from in [-12.0, 1.0]:
		var pts := PackedVector2Array([Vector2(from * x, -7.5 * y), Vector2(from * x, 7.5 * y), Vector2((from + 11) * x, 0)])
		if col.a >= 1:
			_solid(c, pts, col, 2 * y)
		else:
			c.draw_colored_polygon(pts, col)


func _draw_note(c: Control) -> void:
	if box.has("note") and not v.note.is_empty():
		_text(c, v.note, box.note, fonts.note, Kit.Weight.REGULAR, gold if v.note_gold else Color.html("#A5A39E"), HORIZONTAL_ALIGNMENT_CENTER)


func _draw_close(c: Control) -> void:
	if not box.has("close"):
		return
	var at := _px(box.close).get_center()
	var a: float = 7.5 * px * v.pressed("close")
	var col := Color(1, 1, 1, 0.52)
	c.draw_line(at + Vector2(-a, -a), at + Vector2(a, a), col, 1.8 * px, true)
	c.draw_line(at + Vector2(-a, a), at + Vector2(a, -a), col, 1.8 * px, true)


func _draw_menu(c: Control) -> void:
	if v.menu_rows.is_empty():
		return
	var r := _px(box.menu)
	var s := StyleBoxFlat.new()
	s.bg_color = Color(28 / 255.0, 27 / 255.0, 25 / 255.0, 0.97)
	s.border_color = Color(1, 1, 1, 0.14)
	s.set_border_width_all(maxi(1, roundi(px)))
	s.set_corner_radius_all(roundi(14 * px))
	s.shadow_color = Color(0, 0, 0, 0.35)
	s.shadow_size = roundi(20 * px)
	s.shadow_offset = Vector2(0, 10 * px)
	c.draw_style_box(s, r)
	for row in v.menu_rows:
		if row.hot and row.on:
			var h := StyleBoxFlat.new()
			h.bg_color = Color(1, 1, 1, 0.08)
			h.set_corner_radius_all(roundi(9 * px))
			c.draw_style_box(h, _px(row.box))
		var b: Rect2 = row.box
		var test: bool = row.act.is_empty()
		var col: Color = Color.html("#A5A39E") if test else (gold if row.gold else Color(1, 1, 1, 1.0 if row.on else 0.4))
		_text(c, row.words, Rect2(b.position + Vector2(14, 0), b.size - Vector2(28, 0)), 12.0 if test else 15.0, Kit.Weight.MEDIUM, col)
