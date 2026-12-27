## "Linked to Synxed Hub": state G's modal frame (its frame, glass, title row and close button), shown
## instead of the code screen while the radio says this install is linked. No code is asked for. On a
## phone or tablet "Open Synxed Hub" opens the Hub's home; elsewhere a last line says where to see it.
## The game learns only that it is linked: nothing about an account is drawn, stored or sent.
extends RefCounted

const B = preload("build.gd")
const Kit = preload("kit.gd")
const RimProfile = preload("rim_profile.gd")
const Press = preload("press.gd")
const LinkScreen = preload("link_screen.gd")

const WIDTH := LinkScreen.WIDTH
const PAD := LinkScreen.PAD
const GAP := LinkScreen.GAP
const INNER := LinkScreen.INNER
const SUB_TOP := LinkScreen.SUB_TOP
const LINE_13 := LinkScreen.LINE_13
const LINE_12 := LinkScreen.LINE_12
const PILL_H := LinkScreen.PILL_H

var v
var root: Control
var outside: Control
var modal
var title
var close_press
var sub_lines: Array = []
var height := 0.0
## A phone or tablet (an iOS or Android build), where the Hub app can be: the pill; elsewhere the line.
var phone := false
var open_pill: Control
var open_bg
var open_text
var open_press
var last_text
## The Hub was opened from this screen: the game's return to the front closes it, and asks once.
var opened := false


func _init(player, parent: Control) -> void:
	v = player
	outside = B.box("linked-outside", parent, 0, 0, 10, 10)
	var p := Press.new()
	p.name = "tap"
	p.set_anchors_preset(Control.PRESET_FULL_RECT)
	p.tapped.connect(func(): v.close_link())
	outside.add_child(p)
	root = B.box("state-g-linked", parent, 0, 0, WIDTH, 300)
	if LinkScreen.phone_for_tests >= 0:
		phone = LinkScreen.phone_for_tests == 1
	else:
		phone = DisplayServer.get_name() != "headless" and OS.has_feature("mobile")
	_build()


func _build() -> void:
	var f := Kit.font(Kit.Weight.REGULAR)
	var lines := Kit.wrap(Kit.WORDS.linked_hub_sub, f, 13, INNER)
	var under_sub := SUB_TOP + LINE_13 * lines.size() + GAP
	height = under_sub + (PILL_H if phone else LINE_12) + PAD
	root.size = Vector2(WIDTH, height)
	modal = B.round_rect("modal", root, 0, 0, WIDTH, height, 24, v.look.modal_fill())
	modal.add_rim(RimProfile.MODAL)
	modal.glass = 10.5 # State G's modal, frost 21, halved
	modal.mouse_filter = Control.MOUSE_FILTER_STOP # a tap inside never closes it
	title = B.text("title", root, PAD, 25.9, 367.199, 22, Kit.Weight.REGULAR, 18, Kit.WHITE)
	title.text = Kit.WORDS.linked_hub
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
		# "Open Synxed Hub", the pill of "Link account", centred.
		open_pill = B.box("open", root, 0, under_sub, 10, PILL_H)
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
		open_press.set_rest(1.0, true)
	else:
		last_text = B.text("last-line", root, PAD, under_sub, INNER, LINE_12, Kit.Weight.REGULAR, 12, Kit.SECONDARY, HORIZONTAL_ALIGNMENT_CENTER)
		last_text.text = Kit.WORDS.linked_hub_last


## Opened: nothing is asked for.
func show() -> void:
	opened = false


## "Open Synxed Hub": the Hub's home, in its app where it is installed.
func open_hub_tapped() -> void:
	v.engine.report_input()
	if not phone or v.engine == null:
		return
	if v.open_hub_link(v.engine.hub_open_url()):
		opened = true


## The game is back at the front: true when the Hub was opened from here, so the screen closes.
func came_to_front() -> bool:
	return opened


func forget() -> void:
	opened = false


func set_colours(look) -> void:
	modal.color = look.modal_fill()
