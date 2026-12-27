## One line of text in a box, drawn with Onest at the design's size: the top of the box is the
## top of the line, as the design lays out text at its own line height. Never wraps; the caller fits it.
## The glyphs are rasterised at the size they reach the screen (the player's
## scale, its layer's points-to-pixels and the viewport's own oversampling), so text stays as sharp
## as the icons at 2x and 3x; the layout's sizes stay the design's.
extends Control

const Kit = preload("kit.gd")
const Blend = preload("blend.gd")
## Font.draw_string's own default, given because the oversampling comes after it.
const JUSTIFY := 3 # TextServer.JUSTIFICATION_KASHIDA | JUSTIFICATION_WORD_BOUND

var text := "":
	set(v):
		whole = v
		if text != v:
			text = v
			queue_redraw()
## The text as given, before it was cut to fit: what a screen reader reads.
var whole := "":
	set(v):
		if whole != v:
			whole = v
			_reader_changed()
## Read instead of `whole` when set: a line that holds more than it draws (the capsule's
## title line when only the brand is drawn).
var reader_override := "":
	set(v):
		if reader_override != v:
			reader_override = v
			_reader_changed()
var weight := 0
var font_size := 12
var color := Color.WHITE:
	set(v):
		if color != v:
			color = v
			queue_redraw()
var align := HORIZONTAL_ALIGNMENT_LEFT
## Optional runs [[text, colour], ...] drawn one after another instead of `text`.
var runs: Array = []:
	set(v):
		runs = v
		_reader_changed()
		queue_redraw()
var underline := false
## Drawn with tabular figures (`Kit.font_for`): a time that ticks keeps its width.
var tabular := false:
	set(v):
		if tabular != v:
			tabular = v
			queue_redraw()
## Extra room after each letter, in points (the link code).
var letter_spacing := 0.0:
	set(v):
		letter_spacing = v
		queue_redraw()
## Drawn straight over the game, not on the player's own surfaces.
var on_game := false
## Points the line moves up from where the font's own metrics put it. The song titles (Onest
## Medium 18 in a 23-point box) sit 1 point lower than the design draws them otherwise.
var baseline_shift := 0.0:
	set(v):
		baseline_shift = v
		queue_redraw()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout_direction = Control.LAYOUT_DIRECTION_LTR # never mirrored, even placed before it's in the tree


## The font for a text (this one's own by default): Onest, with fonts after it only for a text that has letters Onest
## lacks (`Kit.font_for`).
func font(for_text: Variant = null) -> Font:
	return Kit.font_for(weight, text if for_text == null else String(for_text), tabular)


func text_width(value: String) -> float:
	return Kit.width(value, font(value), font_size) + letter_spacing * value.length()


## The width the design lays the line out at: with Onest's own figures, even for a tabular line, so a time's box keeps
## the design's size and place; its tabular figures are drawn in it.
func layout_width(value: String) -> float:
	return Kit.width(value, Kit.font_for(weight, value), font_size) + letter_spacing * value.length()


## Sets the text cut to fit max_width; returns the width it takes. A screen reader still gets it whole.
func set_fitted(value: String, max_width: float) -> float:
	text = Kit.fit(value, font(value), font_size, max_width)
	whole = Kit.clean(value)
	return minf(text_width(text), max_width)


## As set_fitted, cut at its start so its end stays whole.
## With a mark (a test key's "TEST · ") the mark is never cut.
func set_fitted_end(value: String, max_width: float, mark := "") -> float:
	text = Kit.fit_end_marked(value, mark, font(value), font_size, max_width)
	whole = Kit.clean(value)
	return minf(text_width(text), max_width)


## What a screen reader reads for this text: the whole of it, never the cut one.
func reader_text() -> String:
	if not reader_override.is_empty():
		return reader_override
	if whole.is_empty() and not runs.is_empty():
		var joined := ""
		for r in runs:
			joined += String(r[0])
		return joined
	return whole


func _reader_changed() -> void:
	if is_inside_tree():
		queue_accessibility_update()


## Godot's accessibility tree: this text is static text named by its whole text, so a
## screen reader reads what the drawing had to cut.
func _notification(what: int) -> void:
	if what == NOTIFICATION_ACCESSIBILITY_UPDATE:
		var ae: RID = get_accessibility_element()
		if ae.is_valid():
			DisplayServer.accessibility_update_set_role(ae, DisplayServer.ROLE_STATIC_TEXT)
			DisplayServer.accessibility_update_set_name(ae, reader_text())


## Screen pixels per unit of this text's own size: what its glyphs are rasterised at.
func oversampling() -> float:
	var t := get_global_transform_with_canvas()
	var k := maxf(absf(t.get_scale().x), absf(t.get_scale().y))
	var vp := get_viewport()
	if vp != null:
		var vo := vp.get_oversampling()
		k *= vo if vo > 0.0 else 1.0
	return clampf(k, 0.25, 8.0) if k > 0.0 else 1.0


func _draw() -> void:
	var f := font()
	var o := oversampling()
	# The line's place from the player's own font alone: Font's own metrics take the tallest of its fallbacks too, and
	# the Arabic and Hebrew faces would move a line that has such letters.
	var ts := TextServerManager.get_primary_interface()
	var rids := f.get_rids()
	var ascent := ts.font_get_ascent(rids[0], font_size) if not rids.is_empty() else f.get_ascent(font_size)
	var line := ascent + (ts.font_get_descent(rids[0], font_size) if not rids.is_empty() else f.get_descent(font_size))
	var top := (size.y - line) / 2.0 if size.y > line + 0.5 else 0.0
	var baseline := top + ascent - baseline_shift
	if not runs.is_empty():
		var x := 0.0
		for r in runs:
			f.draw_string(get_canvas_item(), Vector2(x, baseline), r[0], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Blend.col(r[1], on_game), JUSTIFY, TextServer.DIRECTION_AUTO, TextServer.ORIENTATION_HORIZONTAL, o)
			x += Kit.width(r[0], f, font_size)
		return
	if text.is_empty():
		return
	var w := text_width(text)
	var x := 0.0
	if align == HORIZONTAL_ALIGNMENT_CENTER:
		x = (size.x - w) / 2.0
	elif align == HORIZONTAL_ALIGNMENT_RIGHT:
		x = size.x - w
	var c := Blend.col(color, on_game)
	if letter_spacing != 0.0:
		for i in text.length():
			f.draw_string(get_canvas_item(), Vector2(x, baseline), text[i], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, c, JUSTIFY, TextServer.DIRECTION_AUTO, TextServer.ORIENTATION_HORIZONTAL, o)
			x += Kit.width(text[i], f, font_size) + letter_spacing
		return
	f.draw_string(get_canvas_item(), Vector2(x, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, c, JUSTIFY, TextServer.DIRECTION_AUTO, TextServer.ORIENTATION_HORIZONTAL, o)
	if underline:
		var y := baseline + maxf(1.0, font_size * 0.08)
		draw_line(Vector2(x, y), Vector2(x + w, y), c, maxf(0.5, font_size / 15.0))


## Premultiplied in linear light (called by the player when the game's blending changes).
func refresh_passes() -> void:
	material = Blend.premult_material() if Blend.linear else null
	queue_redraw()
