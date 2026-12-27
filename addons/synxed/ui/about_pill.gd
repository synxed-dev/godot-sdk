## "About this ad": a pill like "Shop now" (pill-50 glass, pill-10 text) with Lucide's `info` before the words:
## padding 8, the 9-point icon, a gap of 4, the words, padding 8. It opens the sheet and never touches the ad.
extends RefCounted

const B = preload("build.gd")
const Kit = preload("kit.gd")
const RimProfile = preload("rim_profile.gd")

const H := 25.0

var root: Control
var bg
var icon
var text
var press
var width := 0.0


func _init(v, parent: Control, x: float, y: float) -> void:
	root = B.box("about-ad", parent, x, y, 10, H)
	bg = B.round_rect("bg", root, 0, 0, 10, H, 100, Kit.PILL_50)
	bg.add_rim(RimProfile.PILL)
	icon = B.icon("info-icon", root, 8, 8, 9, 9, "icon-info", Kit.WHITE)
	text = B.text("text", root, 21, 6, 10, 13, Kit.Weight.REGULAR, 10, Kit.WHITE)
	text.text = Kit.WORDS.about_ad
	var tw: float = text.text_width(Kit.WORDS.about_ad)
	text.size = Vector2(tw, 13)
	width = 8 + 9 + 4 + tw + 8
	root.size = Vector2(width, H)
	bg.size = Vector2(width, H)
	press = v.control(root, width, H, v.open_about)
	press.reader_name = Kit.WORDS.about_ad
	root.visible = false


func place(x: float, y: float) -> void:
	root.position = Vector2(x, y)


func show(on: bool) -> void:
	B.show(root, on)
	press.set_rest(1.0, on)
