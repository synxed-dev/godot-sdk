## "About this ad", drawn in state G's modal (its frame, glass, title row and close button): why the listener
## hears the ad, then a report with five reasons and no note. It is about the ad drawn when it opened, and stays
## on it after the ad ends. Drawn at the player's scale; where it's taller than the room it's cut to the room and
## its content scrolls, so every choice keeps its 44 points. Nothing about a report is logged or kept.
extends RefCounted

const B = preload("build.gd")
const Kit = preload("kit.gd")
const RimProfile = preload("rim_profile.gd")
const Press = preload("press.gd")
const LinkScreen = preload("link_screen.gd")
const RadioEngine = preload("../core/radio_engine.gd")
const ApiTypes = preload("../core/api_types.gd")

const WIDTH := LinkScreen.WIDTH
const PAD := LinkScreen.PAD
const GAP := LinkScreen.GAP
const INNER := LinkScreen.INNER
const TITLE_ROW := 25.801
const HEADING := 19.0
const LINE_13 := LinkScreen.LINE_13
const LINE_15 := 19.0
## A reason's row in master points: 80 (44 points at a phone's 55%), more where the player draws smaller.
const ROW := 80.0
const PILL_H := LinkScreen.PILL_H
const HEADING_COLOUR := Color(1, 1, 1, 0.8)
## The reasons, in the order drawn, with the words for each code.
const REASONS := ["offensive", "not_for_my_age", "misleading_or_scam", "too_loud", "something_else"]

var v
var root: Control
var outside: Control
var modal
## Everything inside the frame, moved up by the scroll.
var content: Control
var scroller
var title
var close_press
var why_heading
var why_lines: Array = []
var report_heading
var rows: Array = []
var row_presses: Array = []
var row_dots: Array = []
var problem_lines: Array = []
var thanks_lines: Array = []
var pill: Control
var pill_bg
var pill_text
var pill_press

## The ad it's about (the engine's ad_ref), or null while closed.
var ad = null
var reason := ""
var sending := false
var sent := false
## The last failure (a RadioEngine.ReportAnswer), or -1.
var failure := -1
## The content's whole height, and the height drawn (the room, where that's less).
var height := 0.0
var drawn_height := 0.0
var scroll := 0.0
var _room := INF
var _row_h := ROW


func _init(player, parent: Control) -> void:
	v = player
	outside = B.box("about-outside", parent, 0, 0, 10, 10)
	var p := Press.new()
	p.name = "tap"
	p.set_anchors_preset(Control.PRESET_FULL_RECT)
	p.tapped.connect(func(): v.close_link())
	outside.add_child(p)
	root = B.box("state-g-about", parent, 0, 0, WIDTH, 300)
	root.clip_contents = true
	modal = B.round_rect("modal", root, 0, 0, WIDTH, 300, 24, v.look.modal_fill())
	modal.add_rim(RimProfile.MODAL)
	modal.glass = 10.5 # State G's modal, frost 21, halved
	modal.mouse_filter = Control.MOUSE_FILTER_STOP # a tap inside never closes it
	# A drag or a wheel anywhere inside scrolls; a tap does nothing.
	scroller = Press.new()
	scroller.name = "scroll"
	scroller.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroller.scroll = scroll_by
	root.add_child(scroller)
	content = B.box("content", root, 0, 0, WIDTH, 300)
	title = B.text("title", content, PAD, 25.9, 367.199, 22, Kit.Weight.REGULAR, 18, Kit.WHITE)
	title.text = Kit.WORDS.about_ad
	var close := B.box("close-button", content, 415.199, 24, 36.801, 25.801)
	B.icon("icon", close, 0, 0, 36.801, 25.801, "icon-close", Kit.WHITE)
	close_press = _control(close, 36.801, 25.801, func(): v.close_link(), Kit.WORDS.close)
	close_press.set_rest(0.5, true)
	close.modulate.a = 0.5
	why_heading = B.text("why-heading", content, PAD, 0, INNER, HEADING, Kit.Weight.MEDIUM, 15, HEADING_COLOUR)
	why_heading.text = Kit.WORDS.why_this_ad
	report_heading = B.text("report-heading", content, PAD, 0, INNER, HEADING, Kit.Weight.MEDIUM, 15, HEADING_COLOUR)
	report_heading.text = Kit.WORDS.report_ad
	for code in REASONS:
		var row := B.box("reason-" + code, content, PAD, 0, INNER, ROW)
		var ring = B.circle("ring", row, 0, 0, 20, Kit.TEXT_50)
		ring.set_circle(1.5)
		var dot = B.circle("dot", row, 5, 5, 10, Kit.WHITE)
		var words = B.text("words", row, 32, 0, INNER - 32, LINE_15, Kit.Weight.REGULAR, 15, HEADING_COLOUR)
		words.text = reason_words(code)
		var c: String = code
		var press = _control(row, INNER, ROW, func(): reason_tapped(c), words.text)
		rows.append(row)
		row_dots.append(dot)
		row_presses.append(press)
	pill = B.box("send", content, PAD, 0, 10, PILL_H)
	pill_bg = B.round_rect("bg", pill, 0, 0, 10, PILL_H, 100, Kit.PILL_50)
	pill_bg.add_rim(RimProfile.PILL)
	pill_bg.glass = 2.0
	pill_text = B.text("label", pill, 8, 6, 10, 19, Kit.Weight.REGULAR, 15, Kit.WHITE)
	pill_press = _control(pill, 10, PILL_H, send, "")


func _control(box: Control, w: float, h: float, cb: Callable, reader: String):
	var p = v.control(box, w, h, cb)
	p.scroll = scroll_by
	p.into_view = func(): show_in_view(box)
	p.reader_name = reader
	return p


## Scrolls just enough that a control of the content (a reason, the close button, the pill) is whole in view.
func show_in_view(box: Control) -> void:
	var y := box.position.y
	var h := box.size.y
	if y < scroll:
		scroll_by(y - scroll)
	elif y + h > scroll + drawn_height:
		scroll_by(y + h - (scroll + drawn_height))


static func reason_words(code: String) -> String:
	return Kit.WORDS.get("reason_" + code, code)


## Opens on an ad: a report already sent for it thanks, and one on its way shows "Sending…" with its reason, kept
## if it fails.
func open(ref: Dictionary, sending_reason: String, is_sent: bool) -> void:
	ad = ref
	reason = sending_reason
	sending = not sending_reason.is_empty()
	sent = is_sent
	failure = -1
	scroll = 0.0
	render()


## The sheet closed: what it showed goes. A report on its way still counts when it arrives (the player's).
func forget() -> void:
	ad = null
	reason = ""
	sending = false
	sent = false
	failure = -1
	scroll = 0.0


func is_open() -> bool:
	return ad != null


## Why this ad: the radio's lines, which came with the ad; where it sent none, the ad's source alone.
func why() -> Array:
	if ad == null:
		return []
	var about = ad.get("about")
	if typeof(about) == TYPE_ARRAY and not about.is_empty():
		return about
	return [Kit.WORDS.ad_comes_from % String(ad.get("source", ""))]


func can_send() -> bool:
	return ad != null and not reason.is_empty() and not sending and not sent


## A reason chosen; a tap on another changes it, and a failure's words go.
func reason_tapped(code: String) -> void:
	v.engine.report_input()
	if ad == null or sending or sent or not REASONS.has(code):
		return
	reason = code
	failure = -1
	render()


## "Send report", and "Try again" after a failure. Nothing is queued: a closed sheet drops what wasn't sent.
func send() -> void:
	v.engine.report_input()
	if not can_send():
		return
	v.send_report(ad, reason)


## The player's report is on its way, or has its answer (RadioEngine.ReportAnswer).
func report_sending() -> void:
	sending = true
	failure = -1
	render()


func report_answered(answer: int) -> void:
	sending = false
	if answer == RadioEngine.ReportAnswer.SENT:
		sent = true
	else:
		failure = answer
	render()


func problem() -> String:
	match failure:
		RadioEngine.ReportAnswer.OFFLINE:
			return Kit.WORDS.report_offline
		RadioEngine.ReportAnswer.TOO_MANY:
			return Kit.WORDS.report_too_many
		RadioEngine.ReportAnswer.REFUSED:
			return Kit.WORDS.report_refused
	return ""


func pill_words() -> String:
	if sending:
		return Kit.WORDS.sending
	return Kit.WORDS.try_again if failure >= 0 else Kit.WORDS.send_report


## The room it may take, in its own points (the player's), and the smallest a row may be (44 points).
func set_room(room: float, min_row: float) -> void:
	_room = room
	_row_h = maxf(ROW, min_row)
	render()


func set_colours(look) -> void:
	modal.color = look.modal_fill()


func scroll_by(dy: float) -> void:
	var s := clampf(scroll + dy, 0.0, maxf(0.0, height - drawn_height))
	if not is_equal_approx(s, scroll):
		scroll = s
		content.position.y = -scroll


## Lines of wrapped text at a size, as their own texts under content, replacing the old ones.
func _lines(old: Array, name_: String, words: Array, y: float, size: int, line_h: float, col: Color) -> float:
	for t in old:
		t.queue_free()
	old.clear()
	var f := Kit.font(Kit.Weight.REGULAR)
	var first := true
	for w in words:
		if not first:
			y += 4 # between the radio's lines
		first = false
		for line in Kit.wrap(String(w), f, size, INNER):
			var t = B.text("%s-%d" % [name_, old.size()], content, PAD, y, INNER, line_h, Kit.Weight.REGULAR, size, col)
			t.text = line
			old.append(t)
			y += line_h
	return y


func render() -> void:
	# Padding 24, the title row, 24, why, 24, the report, padding 24.
	var y := PAD + TITLE_ROW + GAP
	B.place(why_heading, PAD, y)
	y = _lines(why_lines, "why", why(), y + HEADING + 8, 13, LINE_13, Kit.SECONDARY) + GAP
	B.place(report_heading, PAD, y)
	y += HEADING + 8
	var thanks: Array = [Kit.WORDS.report_thanks] if sent else []
	y = _lines(thanks_lines, "thanks", thanks, y, 15, LINE_15, HEADING_COLOUR)
	for i in rows.size():
		var row: Control = rows[i]
		B.show(row, not sent)
		B.place(row, PAD, y, INNER, _row_h)
		row.get_node("ring").position.y = (_row_h - 20) / 2
		row_dots[i].position.y = (_row_h - 20) / 2 + 5
		row.get_node("words").position.y = (_row_h - LINE_15) / 2
		B.show(row_dots[i], reason == REASONS[i])
		row_presses[i].set_meta("base", Vector2(INNER, _row_h))
		v.size_press(row_presses[i])
		# Drawn at 50% while it sends, by the press's own rest opacity, so a press can't brighten it.
		row_presses[i].set_rest(0.5 if sending else 1.0, not sending and not sent)
		if not sent:
			y += _row_h
	var p := problem() if not sent else ""
	y = _lines(problem_lines, "problem", [p] if not p.is_empty() else [], y + (16 if not p.is_empty() else 0), 13, LINE_13, Kit.SECONDARY)
	B.show(pill, not sent)
	if not sent:
		y += 8 if not p.is_empty() else 16
		var words := pill_words()
		pill_text.text = words
		var tw: float = pill_text.text_width(words)
		B.place(pill_text, 8, 6, tw, 19)
		B.place(pill, PAD, y, tw + 16, PILL_H)
		pill_bg.size = Vector2(tw + 16, PILL_H)
		pill_press.set_meta("base", Vector2(tw + 16, PILL_H))
		pill_press.reader_name = words
		v.size_press(pill_press)
		var live := can_send()
		pill_press.set_rest(1.0 if live else 0.2, live)
		y += PILL_H
	height = y + PAD
	drawn_height = minf(height, _room)
	root.size = Vector2(WIDTH, drawn_height)
	modal.size = Vector2(WIDTH, drawn_height)
	content.size = Vector2(WIDTH, height)
	scroll_by(0.0)
	content.position.y = -scroll
	v.about_resized()
