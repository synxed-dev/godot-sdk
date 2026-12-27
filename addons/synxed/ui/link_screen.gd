## "Link to Synxed Hub", drawn in state G's modal (its frame, glass,
## title row and close button) with nothing of the streaming services in it: the title, the
## subtitle, the code with its time left, a QR code of the link and its host, and the last line.
## The code is asked for with the session's token only on a tap (opening, "New code", "Try again"),
## never by a timer. Nothing about the code, the link or the tap is stored, logged or sent.
## The code is drawn as text; like every text the player draws, a screen reader gets it whole.
extends RefCounted

const B = preload("build.gd")
const Kit = preload("kit.gd")
const RimProfile = preload("rim_profile.gd")
const Qr = preload("qr.gd")
const Press = preload("press.gd")

enum Phase { ASKING, SHOWN, EXPIRED, FAILED }

const WIDTH := 476.0
const PAD := 24.0
const GAP := 24.0
const INNER := 428.0
const SUB_TOP := 55.801
const LINE_13 := 17.0
const LINE_12 := 15.0
## One height in every state (code and time, or words and pill), so the modal never changes size.
const BODY_H := 87.0
const CODE_H := 48.0
const CODE_SPACING := 4.0
const CODE_GROUP_GAP := 20.0
const QR_SQUARE := 200.0
const QR_SIDE := 160.0
const PILL_H := 31.0
## "Code copied" stays this long.
const COPIED_SECONDS := 2.0

var v
var root: Control
var outside: Control
var modal
var title
var close_press
var sub_lines: Array = []
var code_box: Control
var c1
var c2
var code_press
var skeleton
var error_text
var run_out_text
var time_text
var pill: Control
var pill_bg
var pill_text
var pill_press
var qr_square
var qr_image
var host_text
var last_text
var height := 0.0
## A phone or tablet (an iOS or Android build), where the Hub app can be: a code's link opens as it
## arrives, and the panel offers "Open Synxed Hub" first. Elsewhere the modal shows the code only.
var phone := false
## Tests only: 1 or 0 decides `phone` for screens made after it is set; -1 asks the build.
static var phone_for_tests := -1
var open_pill: Control
var open_bg
var open_text
var open_press
var other_text
## This code's link was opened from the screen: the game's return to the front closes it.
var opened := false

var phase := Phase.ASKING
var seq := 0
var code := ""
var link := ""
## When the code runs out, in seconds on the code's clock (_code_now).
var ends_at := 0.0
var copied_until := -1.0
var _qr_for := ""
var _qr_ok := false
var _time_shown := ""


func _init(player, parent: Control) -> void:
	v = player
	# A tap outside the modal closes it ; under the modal, over the game.
	outside = B.box("link-outside", parent, 0, 0, 10, 10)
	var p := Press.new()
	p.name = "tap"
	p.set_anchors_preset(Control.PRESET_FULL_RECT)
	p.tapped.connect(func(): v.close_link())
	outside.add_child(p)
	root = B.box("state-g", parent, 0, 0, WIDTH, 500)
	if phone_for_tests >= 0:
		phone = phone_for_tests == 1
	else:
		phone = DisplayServer.get_name() != "headless" and OS.has_feature("mobile")
	_build()


func _build() -> void:
	var f := Kit.font(Kit.Weight.REGULAR)
	var lines := Kit.wrap(Kit.WORDS.link_hub_sub_phone if phone else Kit.WORDS.link_hub_sub, f, 13, INNER)
	var under_sub := SUB_TOP + LINE_13 * lines.size() + GAP
	# On a phone or tablet: "Open Synxed Hub" (31) under the subtitle, then 24 under it the line for
	# another device (17), and the code's place 4 under that.
	var open_top := under_sub
	var other_top := open_top + PILL_H + GAP
	var body_top := other_top + LINE_13 + 4 if phone else under_sub
	var qr_top := body_top + BODY_H + GAP
	var last_top := qr_top + QR_SQUARE + 8 + LINE_13 + GAP
	height = last_top + LINE_12 + PAD
	root.size = Vector2(WIDTH, height)
	modal = B.round_rect("modal", root, 0, 0, WIDTH, height, 24, v.look.modal_fill())
	modal.add_rim(RimProfile.MODAL)
	modal.glass = 10.5 # State G's modal, frost 21, halved
	modal.mouse_filter = Control.MOUSE_FILTER_STOP # a tap inside never closes it
	# 4.6: the title row and the close button.
	title = B.text("title", root, PAD, 25.9, 367.199, 22, Kit.Weight.REGULAR, 18, Kit.WHITE)
	title.text = Kit.WORDS.link_hub
	var close := B.box("close-button", root, 415.199, 24, 36.801, 25.801)
	B.icon("icon", close, 0, 0, 36.801, 25.801, "icon-close", Kit.WHITE)
	close_press = v.control(close, 36.801, 25.801, func(): v.close_link())
	close_press.set_rest(0.5, true)
	close.modulate.a = 0.5
	for i in lines.size():
		var t = B.text("subtitle-%d" % i, root, PAD, SUB_TOP + LINE_13 * i, INNER, LINE_13, Kit.Weight.REGULAR, 13, Kit.SECONDARY)
		t.text = lines[i]
		sub_lines.append(t)
	if phone:
		# "Open Synxed Hub", the pill of "Link account", centred: drawn and acting for a live code only.
		open_pill = B.box("open", root, 0, open_top, 10, PILL_H)
		open_bg = B.round_rect("bg", open_pill, 0, 0, 10, PILL_H, 100, Kit.PILL_50)
		open_bg.add_rim(RimProfile.PILL)
		open_bg.glass = 2.0
		open_text = B.text("label", open_pill, 8, 6, 10, 19, Kit.Weight.REGULAR, 15, Kit.WHITE)
		open_text.text = Kit.WORDS.open_hub
		var ow: float = open_text.text_width(Kit.WORDS.open_hub)
		B.place(open_text, 8, 6, ow, 19)
		open_pill.position.x = (WIDTH - ow - 16) / 2
		open_pill.size.x = ow + 16
		open_bg.size = Vector2(ow + 16, PILL_H)
		open_press = v.control(open_pill, ow + 16, PILL_H, open_hub_tapped)
		other_text = B.text("other", root, PAD, other_top, INNER, LINE_13, Kit.Weight.REGULAR, 13, Kit.SECONDARY, HORIZONTAL_ALIGNMENT_CENTER)
		other_text.text = Kit.WORDS.other_device
	# The code's place: the code (two groups of three), the skeleton, or the words of a failure.
	code_box = B.box("code", root, PAD, body_top, INNER, CODE_H)
	c1 = B.text("group-1", code_box, 0, 0, 10, CODE_H, Kit.Weight.MEDIUM, 40, Kit.WHITE)
	c1.letter_spacing = CODE_SPACING
	c2 = B.text("group-2", code_box, 0, 0, 10, CODE_H, Kit.Weight.MEDIUM, 40, Kit.WHITE)
	c2.letter_spacing = CODE_SPACING
	code_press = v.control(code_box, INNER, CODE_H, copy_tapped)
	skeleton = B.round_rect("skeleton", root, PAD + (INNER - 220) / 2, body_top + 4, 220, 40, 12, Kit.PILL_50)
	error_text = B.text("error", root, PAD, body_top, INNER, CODE_H, Kit.Weight.REGULAR, 15, Kit.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	error_text.text = Kit.WORDS.link_failed
	# A code past its time: its place says so, as a failure says its sentence.
	run_out_text = B.text("run-out", root, PAD, body_top, INNER, CODE_H, Kit.Weight.REGULAR, 15, Kit.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	run_out_text.text = Kit.WORDS.code_run_out
	time_text = B.text("time", root, PAD, body_top + CODE_H + 4, INNER, LINE_13, Kit.Weight.REGULAR, 13, Kit.SECONDARY, HORIZONTAL_ALIGNMENT_CENTER)
	time_text.tabular = true # the time left ticks: tabular figures keep its width
	# "New code" / "Try again": the pill of "Link account" (4.6).
	pill = B.box("again", root, 0, body_top + CODE_H + 4 + 4, 10, PILL_H)
	pill_bg = B.round_rect("bg", pill, 0, 0, 10, PILL_H, 100, Kit.PILL_50)
	pill_bg.add_rim(RimProfile.PILL)
	pill_bg.glass = 2.0
	pill_text = B.text("label", pill, 8, 6, 10, 19, Kit.Weight.REGULAR, 15, Kit.WHITE)
	pill_press = v.control(pill, 10, PILL_H, again_tapped)
	# The QR code of the link on a white rounded square, and the link's host under it.
	qr_square = B.round_rect("qr", root, (WIDTH - QR_SQUARE) / 2, qr_top, QR_SQUARE, QR_SQUARE, 12, Kit.WHITE)
	qr_image = B.icon("code", qr_square, 20, 20, QR_SIDE, QR_SIDE, "", Color.BLACK)
	qr_image.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	host_text = B.text("host", root, PAD, qr_top + QR_SQUARE + 8, INNER, LINE_13, Kit.Weight.REGULAR, 13, Kit.SECONDARY, HORIZONTAL_ALIGNMENT_CENTER)
	last_text = B.text("last-line", root, PAD, last_top, INNER, LINE_12, Kit.Weight.REGULAR, 12, Kit.SECONDARY, HORIZONTAL_ALIGNMENT_CENTER)
	last_text.text = Kit.WORDS.already_linked
	render()


## Opens with a new ask: a code is asked for only on a tap.
func ask() -> void:
	seq += 1
	var s := seq
	phase = Phase.ASKING
	code = ""
	link = ""
	copied_until = -1.0
	opened = false
	render()
	v.engine.link_code(func(a): _on_answer(s, a))


func _on_answer(s: int, a) -> void:
	# Closed, or asked again since: this answer is dropped.
	if s != seq or not v.link_open():
		return
	if typeof(a) != TYPE_DICTIONARY or not a.get("ok", false):
		phase = Phase.FAILED
	else:
		code = a.code
		link = a.link
		var left := float(a.left_ms) / 1000.0
		ends_at = _code_now() + left
		phase = Phase.SHOWN if left > 0 else Phase.EXPIRED
	render()
	# On a phone or tablet the code's link opens the moment it arrives, once, with no second tap. Not
	# while the game is away from the front: no link opens from there, and the screen would then close
	# on a return the player never left for.
	if phase == Phase.SHOWN and v.at_front():
		open_hub()


## "Open Synxed Hub" (and the code's arrival, on a phone or tablet): opens the live code's link.
func open_hub() -> void:
	if not phone or phase != Phase.SHOWN or link.is_empty():
		return
	if v.open_hub_link(link):
		opened = true


func open_hub_tapped() -> void:
	v.engine.report_input()
	open_hub()


## The game is back at the front: true when the screen's link was opened, so the screen closes.
func came_to_front() -> bool:
	return opened


## The screen closed: its code is forgotten, and an answer still on its way is dropped.
func forget() -> void:
	seq += 1
	phase = Phase.ASKING
	code = ""
	link = ""
	copied_until = -1.0
	opened = false
	render()


## Every frame while open: the time left, and the code running out.
func frame(t: float) -> void:
	if phase != Phase.SHOWN:
		return
	if _code_now() >= ends_at:
		phase = Phase.EXPIRED
		render()
		return
	_render_time(t)


func copy_tapped() -> void:
	if phase != Phase.SHOWN or code.is_empty():
		return
	v.copy_text(code)
	copied_until = v.now() + COPIED_SECONDS
	_render_time(v.now())


func again_tapped() -> void:
	if phase == Phase.EXPIRED or phase == Phase.FAILED:
		ask()


func set_colours(look) -> void:
	modal.color = look.modal_fill()


func _render_time(t: float) -> void:
	var s := ""
	if phase == Phase.SHOWN:
		if t < copied_until:
			s = Kit.WORDS.code_copied
		else:
			s = Kit.time(ceilf(maxf(0.0, ends_at - _code_now()))) + Kit.WORDS.time_left + Kit.WORDS.link_close_gap + Kit.WORDS.link_close
	if s != _time_shown:
		_time_shown = s
		time_text.text = s


## The code's clock: the radio's server time, which keeps counting while the device sleeps (the
## engine moves it on by the sleep), so a code never shows time left it no longer has. Before the
## server's time is known, the player's own clock.
func _code_now() -> float:
	if v.engine != null and v.engine.clock.synced:
		return v.engine.server_now_ms() / 1000.0
	return v.now()


func render() -> void:
	var has := not code.is_empty() and (phase == Phase.SHOWN or phase == Phase.EXPIRED)
	c1.text = code.substr(0, 3) if has else ""
	c2.text = code.substr(3) if has else ""
	# The two groups, centred: 4 before (the letters' own trailing space balanced), a gap of 20.
	var w1: float = c1.text_width(c1.text)
	var w2: float = c2.text_width(c2.text)
	var w := CODE_SPACING + w1 + CODE_GROUP_GAP + w2
	B.place(c1, CODE_SPACING, 0, w1, CODE_H)
	B.place(c2, CODE_SPACING + w1 + CODE_GROUP_GAP, 0, w2, CODE_H)
	# The code's touch area is the code itself (at least 44 round its centre).
	code_box.position.x = PAD + (INNER - w) / 2
	code_box.size.x = w
	code_press.set_meta("base", Vector2(w, CODE_H))
	v.size_press(code_press)
	code_press.set_rest(1.0, phase == Phase.SHOWN)
	B.show(code_box, has and phase == Phase.SHOWN)
	B.show(skeleton, phase == Phase.ASKING)
	B.show(error_text, phase == Phase.FAILED)
	B.show(run_out_text, phase == Phase.EXPIRED)
	B.show(time_text, phase == Phase.SHOWN)
	var again: bool = phase == Phase.EXPIRED or phase == Phase.FAILED
	B.show(pill, again)
	var label: String = Kit.WORDS.try_again if phase == Phase.FAILED else Kit.WORDS.new_code
	pill_text.text = label
	var tw: float = pill_text.text_width(label)
	var pw := tw + 16
	B.place(pill_text, 8, 6, tw, 19)
	pill.position.x = (WIDTH - pw) / 2
	pill.size.x = pw
	pill_bg.size = Vector2(pw, PILL_H)
	pill_press.set_meta("base", Vector2(pw, PILL_H))
	v.size_press(pill_press)
	pill_press.set_rest(1.0, again)
	# The QR code: encoded once per link. While asking the square stays, quiet, so the modal keeps
	# its size; when the ask fails the square and host are hidden (their room kept), so the screen
	# never reads as still loading. A link too long for a QR code shows its host only, never an
	# empty square.
	# Once a code has run out its link is dead: the square stays, quiet and empty, with no host.
	var live := has and phase == Phase.SHOWN
	var host := ""
	if live:
		host = _host_of(link)
		if _qr_for != link:
			_qr_for = link
			var q := Qr.encode(link)
			_qr_ok = not q.is_empty()
			qr_image.texture = _texture(q.matrix) if _qr_ok else null
	else:
		_qr_for = ""
		_qr_ok = false
		qr_image.texture = null
	qr_square.color = Kit.WHITE if live else Kit.PILL_50
	B.show(qr_square, (phase == Phase.ASKING or phase == Phase.EXPIRED) if not live else _qr_ok)
	B.show(qr_image, live and _qr_ok)
	host_text.text = host
	B.show(host_text, live)
	# "Open Synxed Hub", on a phone or tablet, for a live code only; its room is kept otherwise.
	if phone:
		B.show(open_pill, live)
		open_press.set_meta("base", Vector2(open_pill.size.x, PILL_H))
		v.size_press(open_press)
		open_press.set_rest(1.0, live)
	_time_shown = "-"
	_render_time(v.now())


static func _host_of(url: String) -> String:
	var rest := url.substr(url.find("://") + 3) if url.contains("://") else url
	for sep in ["/", "?", "#"]:
		var at := rest.find(sep)
		if at >= 0:
			rest = rest.substr(0, at)
	return Kit.clean(rest)


## The modules as an image, one pixel each, drawn 160×160 with nearest filtering: crisp edges.
static func _texture(m: Array) -> ImageTexture:
	var n := m.size()
	var img := Image.create(n, n, false, Image.FORMAT_LA8)
	for y in n:
		for x in n:
			img.set_pixel(x, y, Color(0, 0, 0, 1) if m[y][x] else Color(0, 0, 0, 0))
	return ImageTexture.create_from_image(img)


## Tests: the modules drawn now, or empty.
func _matrix_for_tests() -> Array:
	return Qr.encode(link).matrix if _qr_ok else []
