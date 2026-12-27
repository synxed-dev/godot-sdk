## Helpers that make the player's nodes at design positions (top-left, in the state's units).
extends RefCounted

const Shape = preload("shape.gd")
const Text = preload("text.gd")
const Icon = preload("icon.gd")
const Kit = preload("kit.gd")


static func box(name_: String, parent: Node, x: float, y: float, w: float, h: float) -> Control:
	var c := Control.new()
	c.layout_direction = Control.LAYOUT_DIRECTION_LTR # never mirrored: placed before it's in the tree, where the locale would decide
	c.name = name_
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.position = Vector2(x, y)
	c.size = Vector2(w, h)
	parent.add_child(c)
	return c


static func place(c: Control, x: float, y: float, w := -1.0, h := -1.0) -> void:
	c.position = Vector2(x, y)
	if w >= 0:
		c.size = Vector2(w, h)


static func shape(name_: String, parent: Node, x: float, y: float, w: float, h: float, col: Color):
	var s := Shape.new()
	s.name = name_
	s.position = Vector2(x, y)
	s.size = Vector2(w, h)
	s.color = col
	parent.add_child(s)
	return s


static func round_rect(name_: String, parent: Node, x: float, y: float, w: float, h: float, r: float, col: Color):
	var s = shape(name_, parent, x, y, w, h, col)
	s.set_round_rect(r)
	return s


static func circle(name_: String, parent: Node, x: float, y: float, d: float, col: Color):
	var s = shape(name_, parent, x, y, d, d, col)
	s.set_circle()
	return s


static func text(name_: String, parent: Node, x: float, y: float, w: float, h: float, weight: int, font_size: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT):
	var t := Text.new()
	t.name = name_
	t.position = Vector2(x, y)
	t.size = Vector2(w, h)
	t.weight = weight
	t.font_size = font_size
	t.color = col
	t.align = align
	parent.add_child(t)
	return t


static func icon(name_: String, parent: Node, x: float, y: float, w: float, h: float, icon_name: String, col: Color):
	var i := Icon.new()
	i.name = name_
	i.position = Vector2(x, y)
	i.size = Vector2(w, h)
	i.texture = Kit.ICONS.get(icon_name) if not icon_name.is_empty() else null
	i.color = col
	parent.add_child(i)
	return i


static func show(c: CanvasItem, on: bool) -> void:
	if c.visible != on:
		c.visible = on
