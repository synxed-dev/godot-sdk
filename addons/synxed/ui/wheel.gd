## State C's centre player. There is no backward button.
extends RefCounted

const B = preload("build.gd")
const Kit = preload("kit.gd")
const RimProfile = preload("rim_profile.gd")
const Track = preload("track.gd")
const Blend = preload("blend.gd")
const AboutPill = preload("about_pill.gd")

var root: Control
## "About this ad", centred in the sponsor badge's row during an ad.
var about_ad
var bg_plain
var bg_art
var art_tint
var overlay
var brand
var title
var artist
var start_text
var end_text
var heart_root: Control
var heart_outline
var heart_filled
var heart_press
var pause_icon
var play_icon
var play_press
var skip_press
var track
var badge: Control
var badge_bg
var badge_logo
var sponsor_text
var _second := -1
var _starts: Array = []
var _ad := false
var _v


func _init(v, parent: Node, x: float, y: float) -> void:
	root = B.box("center-player", parent, x, y, 338, 280)
	# A press on the centre player doesn't close the wheel.
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	bg_plain = _shape("player-bg", Kit.PATH_WHEEL_BG, v.look.capsule_fill())
	bg_art = _shape("player-bg-art", Kit.PATH_WHEEL_BG, Kit.WHITE)
	art_tint = _shape("player-bg-art-tint", Kit.PATH_WHEEL_BG, Kit.ART_TINT)
	overlay = _shape("player-bg-overlay", Kit.PATH_WHEEL_OVERLAY, v.look.overlay_fill())
	bg_plain.add_rim(RimProfile.WHEEL)
	overlay.add_rim(RimProfile.WHEEL)
	for s in [bg_plain, art_tint, overlay]:
		s.surface = true
	overlay.fit_override = Blend.fit_as_one(art_tint.color, overlay.color)
	brand = B.text("brand-label", root, 30, 20.5, 93, 13, Kit.Weight.MEDIUM, 10, Kit.TEXT_50)
	heart_root = B.box("heart", root, 290, 18, 18, 18)
	heart_outline = B.icon("heart-outline", heart_root, -0.75, 0, 19.5, 18, "wheel-icon-heart", Kit.WHITE)
	# Liked, the filled heart at the outline's opacity (50%).
	heart_filled = B.icon("heart-filled", heart_root, 0, 0, 18, 18, "icon-heart-filled", Kit.TEXT_50)
	heart_press = v.control(heart_root, 18, 18, v.like_tapped)
	title = B.text("title", root, 122, 48, 94, 23, Kit.Weight.MEDIUM, 18, Kit.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	title.baseline_shift = 1.0
	artist = B.text("artist", root, 151, 71, 36, 17, Kit.Weight.REGULAR, 13, Kit.TEXT_50, HORIZONTAL_ALIGNMENT_CENTER)
	track = Track.new(root, 39, 115, 260, 23.339, "wheel-progress-track-wave", 62.218, 25.839, 59.7175, 11.6695)
	start_text = B.text("start-time", root, 39, 150.339, 33, 19, Kit.Weight.MEDIUM, 15, Kit.WHITE)
	end_text = B.text("end-time", root, 268, 150.339, 31, 19, Kit.Weight.MEDIUM, 15, Kit.TEXT_50, HORIZONTAL_ALIGNMENT_RIGHT)
	# The times tick: tabular figures keep their widths.
	start_text.tabular = true
	end_text.tabular = true
	var pp := B.box("play-pause", root, 148, 175.339, 42, 42)
	B.circle("circle", pp, 0, 0, 42, Kit.BUTTON_50).add_rim(RimProfile.ROUND_BUTTON)
	pause_icon = B.icon("pause", pp, 9, 9, 24, 24, "wheel-icon-pause-circle", Kit.WHITE)
	play_icon = B.icon("play", pp, 11, 11, 20, 20, "icon-play", Kit.WHITE)
	play_press = v.control(pp, 42, 42, v.play_pause_tapped)
	var skip := B.box("skip-forward", root, 208, 185.839, 21, 21)
	B.icon("icon", skip, 0, 0, 21, 21, "wheel-icon-skip", Kit.WHITE)
	skip_press = v.control(skip, 21, 21, v.skip_tapped)
	v.neighbours([heart_press, play_press, skip_press])
	badge = B.box("sponsor-badge", root, 98, 243, 142, 25)
	badge_bg = B.round_rect("bg", badge, 0, 0, 142, 25, 100, Kit.PILL_50)
	badge_bg.add_rim(RimProfile.PILL)
	badge_logo = B.icon("sponsor-logo", badge, 8, 8, 25, 9, "", Kit.WHITE)
	sponsor_text = B.text("text", badge, 37, 6, 97, 13, Kit.Weight.REGULAR, 10, Kit.WHITE)
	_v = v
	about_ad = AboutPill.new(v, root, 0, 243)
	about_ad.place(169 - about_ad.width / 2, 243)
	# Its press meets the play button's at the halfway line, as every pair of the wheel's controls does.
	v.neighbours([play_press, about_ad.press])
	v.neighbours([skip_press, about_ad.press])


func _shape(name_: String, svg: String, col: Color):
	var s = B.shape(name_, root, 0, 0, 338, 280, col)
	s.set_path(svg, Vector2(338, 280))
	return s


func set_colours(look) -> void:
	bg_plain.color = look.capsule_fill()
	overlay.color = look.overlay_fill()
	# The tint and the overlay over the album art are fitted as one.
	overlay.fit_override = Blend.fit_as_one(art_tint.color, overlay.color)


func set_art(art: Texture2D) -> void:
	var has := art != null and not _ad
	if has:
		bg_art.set_image(art, Rect2(-53.36, -39.51, 405.06, 464.94))
	B.show(bg_art, has)
	B.show(art_tint, has)
	B.show(overlay, has)
	B.show(bg_plain, not has)


func set_sponsor_logo(logo: Texture2D) -> void:
	badge_logo.texture = logo
	_layout_badge()


func show(info: Dictionary) -> void:
	_ad = info.ad
	var bw: float = brand.set_fitted_end(Kit.WORDS.ads.to_upper() if info.ad else info.brand, 240, "" if info.ad or not info.get("test", false) else Kit.WORDS.test_prefix)
	brand.size = Vector2(bw, 13)
	var tw: float = title.set_fitted(info.title, 266)
	B.place(title, 169 - tw / 2, 48, tw, 23)
	var aw: float = artist.set_fitted("" if info.ad else info.artist, 266)
	B.place(artist, 169 - aw / 2, 71, aw, 17)
	B.show(heart_root, not info.ad)
	var total := int(minf(7200, maxf(0, ceilf(info.duration - 0.001))))
	_starts = []
	for i in total + 1:
		_starts.append(Kit.time(i))
	end_text.set_fitted(Kit.time(total), 80)
	var ew: float = minf(end_text.layout_width(end_text.text), 80)
	B.place(end_text, 299 - ew, 150.339, ew, 19)
	_second = -1
	B.show(badge, not String(info.sponsor).is_empty() and not info.ad)
	sponsor_text.set_fitted(Kit.WORDS.powered_by + info.sponsor, 220)
	_layout_badge()
	about_ad.show(info.ad and info.get("about", false))
	_v.presses_moved()
	if info.ad:
		set_art(null)


func _layout_badge() -> void:
	var logo: bool = badge_logo.texture != null
	B.show(badge_logo, logo)
	var tx := 37.0 if logo else 8.0
	var tw := minf(220, sponsor_text.text_width(sponsor_text.text))
	B.place(sponsor_text, tx, 6, tw, 13)
	var w := tx + tw + 8
	B.place(badge, 169 - w / 2, 243, w, 25)
	badge_bg.size = Vector2(w, 25)


func frame(f: float, second: int, held: bool, can_skip: bool, liked: bool, ad_now: bool, heart_live: bool = true) -> void:
	if _starts.is_empty():
		return
	track.set_fraction(f)
	if second != _second:
		_second = second
		start_text.text = _starts[clampi(second, 0, _starts.size() - 1)]
	B.show(pause_icon, not held)
	B.show(play_icon, held)
	var skippable := can_skip and not ad_now
	skip_press.set_rest(1.0 if skippable else 0.2, skippable)
	B.show(heart_outline, not liked)
	B.show(heart_filled, liked)
	heart_press.set_rest(1.0 if heart_live else 0.2, heart_live)
