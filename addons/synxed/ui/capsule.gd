## State B's capsule, also the player section of the dashboard: the music
## variants, the ad variant, and in the dashboard the close button in place of the menu button.
extends RefCounted

const B = preload("build.gd")
const Kit = preload("kit.gd")
const RimProfile = preload("rim_profile.gd")
const Track = preload("track.gd")
const Blend = preload("blend.gd")
const AboutPill = preload("about_pill.gd")

const MAX_TIME_SECONDS := 7200
## The first line, from the title's left (116) to the brand label's right (514), and the gap between them.
const LINE_W := 398.0
const TITLE_GAP := 12.0
## The smallest the title is drawn before it is cut: 85% of its size.
const TITLE_MIN_SCALE := 0.85
## Less room than this left by the brand label, and the line shows the brand only.
const TITLE_MIN_ROOM := 40.0
const TITLE_Y := 12.0
const TITLE_H := 23.0

var _v
var root: Control
var bg_plain
var bg_art
var art_tint
var overlay
var music: Control
var ad: Control
var title
var brand
var artist
var heart_root: Control
var heart_circle
var heart_outline
var heart_filled
var heart_press
var pp_circle
var pause_icon
var play_icon
var play_press
var skip_press
var skip_icon
var menu_press
var track
var time_pill: Control
var time_bg
var time_text
var badge: Control
var badge_bg
var badge_logo
var sponsor_text
var ad_title
var ad_track
var ad_pause
var ad_play
var ad_play_press
var ad_skip_press
var ad_time_pill: Control
var ad_time_bg
var ad_time
var cta: Control
var cta_bg
var cta_text
var cta_icon
var cta_press
## "About this ad": in the ad footer (B), and in the dashboard's footer row, where a song's sponsor badge goes.
var about_ad
var about_music
var _close := false
var gold := false
var _gold_set := false
var mirrored := false
var _times: Array = []
var _second := -1
var _toast := false
var is_ad := false
var _time_w := 68.0


func _init(v, parent: Node, x: float, y: float, close: bool) -> void:
	_v = v
	_close = close
	root = B.box("hud-capsule", parent, x, y, 532, 155)
	var look = v.look
	# The surface at 60% and the tint at 30%.
	bg_plain = _shape("capsule-bg", Kit.PATH_CAPSULE_PLAIN, look.capsule_fill())
	bg_art = _shape("capsule-bg-art", Kit.PATH_CAPSULE_ART, Kit.WHITE)
	art_tint = _shape("capsule-bg-art-tint", Kit.PATH_CAPSULE_ART, Kit.ART_TINT)
	overlay = _shape("capsule-bg-overlay", Kit.PATH_CAPSULE_PLAIN, look.overlay_fill())
	# The measured rim, on the topmost layer shown.
	bg_plain.add_rim(RimProfile.CAPSULE)
	overlay.add_rim(RimProfile.CAPSULE)
	# The surfaces, over the game and the album art.
	for s in [bg_plain, art_tint, overlay]:
		s.surface = true
	overlay.fit_override = Blend.fit_as_one(art_tint.color, overlay.color)

	# Music (4.2.2). Positions are inside the capsule.
	music = B.box("music", root, 0, 0, 532, 155)
	title = B.text("title", music, 116, 12, 94, 23, Kit.Weight.MEDIUM, 18, Kit.WHITE)
	title.baseline_shift = 1.0
	brand = B.text("brand-label", music, 421, 17, 93, 13, Kit.Weight.MEDIUM, 10, Kit.TEXT_50, HORIZONTAL_ALIGNMENT_RIGHT)
	artist = B.text("artist", music, 116, 32, 36, 17, Kit.Weight.REGULAR, 13, Kit.TEXT_50)
	heart_root = B.box("heart", music, 116, 58, 38, 38)
	heart_circle = B.circle("circle", heart_root, 0, 0, 38, Kit.BUTTON_50)
	heart_circle.add_rim(RimProfile.ROUND_BUTTON)
	heart_outline = B.icon("heart-outline", heart_root, 8.25, 9, 21.5, 20, "icon-heart-outline", Kit.WHITE)
	heart_filled = B.icon("heart-filled", heart_root, 9, 9, 20, 20, "icon-heart-filled", Kit.WHITE)
	heart_press = v.control(heart_root, 38, 38, v.like_tapped)
	track = Track.new(music, 166, 68, 256, 18, "progress-track-music-wave", 61.299, 20.5, 58.8, 9)
	var controls := B.box("playback-controls", music, 434, 58, 80, 38)
	var pp := B.box("play-pause", controls, 6, 0, 38, 38)
	pp_circle = B.circle("circle", pp, 0, 0, 38, Kit.BUTTON_50)
	pp_circle.add_rim(RimProfile.ROUND_BUTTON)
	pause_icon = B.icon("pause", pp, 9, 9, 20, 20, "icon-pause", Kit.WHITE)
	play_icon = B.icon("play", pp, 9, 9, 20, 20, "icon-play", Kit.WHITE)
	play_press = v.control(pp, 38, 38, v.play_pause_tapped)
	var skip := B.box("skip-forward", controls, 56, 10, 18, 18)
	skip_icon = B.icon("icon", skip, 0, 0, 18, 18, "icon-skip-forward", Kit.WHITE)
	skip_press = v.control(skip, 18, 18, v.skip_tapped)

	time_pill = B.box("time-display", music, 110, 117.75, 68, 25)
	time_bg = B.round_rect("bg", time_pill, 0, 0, 68, 25, 100, Kit.PILL_50)
	time_bg.add_rim(RimProfile.PILL)
	time_text = B.text("text", time_pill, 8, 6, 52, 13, Kit.Weight.REGULAR, 10, Kit.WHITE)
	time_text.tabular = true # the time ticks: tabular figures keep its width
	badge = B.box("sponsor-badge", music, 184, 117.75, 142, 25)
	badge_bg = B.round_rect("bg", badge, 0, 0, 142, 25, 100, Kit.PILL_50)
	badge_bg.add_rim(RimProfile.PILL)
	badge_logo = B.icon("sponsor-logo", badge, 8, 8, 25, 9, "", Kit.WHITE)
	sponsor_text = B.text("text", badge, 37, 6, 97, 13, Kit.Weight.REGULAR, 10, Kit.WHITE)
	if close:
		var b := B.box("close-button", music, 483.199, 117.199, 36.801, 25.801)
		B.icon("icon", b, 0, 0, 36.801, 25.801, "icon-close", Kit.WHITE)
		menu_press = v.control(b, 36.801, 25.801, v.close_tapped)
	else:
		var b := B.box("menu-button", music, 479.5, 117.5, 40.5, 25.5)
		B.icon("icon", b, 0, 0, 40.5, 25.5, "icon-menu", Kit.WHITE)
		menu_press = v.control(b, 40.5, 25.5, v.menu_tapped)
	about_music = AboutPill.new(v, music, 184, 117.75)
	v.neighbours([heart_press, play_press, skip_press, menu_press, about_music.press])

	# The ad (4.2.1).
	ad = B.box("ad", root, 0, 0, 532, 155)
	ad_title = B.text("title", ad, 116, 12, 87, 23, Kit.Weight.MEDIUM, 18, Kit.WHITE)
	ad_title.baseline_shift = 1.0
	B.text("ads-label", ad, 492, 16, 22, 15, Kit.Weight.MEDIUM, 12, Kit.TEXT_50, HORIZONTAL_ALIGNMENT_RIGHT).text = Kit.WORDS.ads
	ad_track = Track.new(ad, 119, 60, 283, 18, "progress-track-ad-wave", 67.5, 20.5, 65.0, 9)
	var ad_controls := B.box("playback-controls", ad, 431, 50, 80, 38)
	var app := B.box("play-pause", ad_controls, 6, 0, 38, 38)
	B.circle("circle", app, 0, 0, 38, Kit.BUTTON_50).add_rim(RimProfile.ROUND_BUTTON)
	ad_pause = B.icon("pause", app, 9, 9, 20, 20, "icon-pause", Kit.WHITE)
	ad_play = B.icon("play", app, 9, 9, 20, 20, "icon-play", Kit.WHITE)
	ad_play_press = v.control(app, 38, 38, v.play_pause_tapped)
	var ad_skip := B.box("skip-forward", ad_controls, 56, 10, 18, 18)
	B.icon("icon", ad_skip, 0, 0, 18, 18, "icon-skip-forward", Kit.WHITE)
	ad_skip_press = v.control(ad_skip, 18, 18, v.skip_tapped)
	ad_skip_press.set_rest(0.2, false) # Never during an ad
	ad_time_pill = B.box("time-display", ad, 110, 118, 67, 25)
	ad_time_bg = B.round_rect("bg", ad_time_pill, 0, 0, 67, 25, 100, Kit.PILL_50)
	ad_time_bg.add_rim(RimProfile.PILL)
	ad_time = B.text("text", ad_time_pill, 8, 6, 51, 13, Kit.Weight.REGULAR, 10, Kit.WHITE)
	ad_time.tabular = true
	cta = B.box("ad-cta-link", ad, 183, 118, 77, 25)
	cta_bg = B.round_rect("bg", cta, 0, 0, 77, 25, 100, Kit.PILL_50)
	cta_bg.add_rim(RimProfile.PILL)
	cta_text = B.text("text", cta, 8, 6, 48, 13, Kit.Weight.REGULAR, 10, Kit.WHITE)
	cta_text.text = Kit.WORDS.shop_now
	cta_icon = B.icon("link-icon", cta, 60, 7.82, 9.357, 9.357, "icon-link", Kit.WHITE)
	cta_press = v.control(cta, 77, 25, v.ad_link_tapped)
	about_ad = AboutPill.new(v, ad, 183, 118)
	v.neighbours([ad_play_press, ad_skip_press, cta_press, about_ad.press])
	ad.visible = false


func _shape(name_: String, svg: String, col: Color):
	var s = B.shape(name_, root, 0, 0, 532, 155, col)
	s.set_path(svg, Vector2(532, 155))
	return s


func set_colours(look) -> void:
	bg_plain.color = look.capsule_fill()
	overlay.color = look.overlay_fill()
	# The tint and the overlay over the album art are fitted as one.
	overlay.fit_override = Blend.fit_as_one(art_tint.color, overlay.color)


func set_art(art: Texture2D) -> void:
	var has := art != null and not is_ad
	if has:
		bg_art.set_image(art, Rect2(0, -188.5, 532, 532))
	B.show(bg_art, has)
	B.show(art_tint, has)
	B.show(overlay, has)
	B.show(bg_plain, not has)
	_set_gold(not has and not is_ad)


func _set_gold(on: bool) -> void:
	if gold == on and _gold_set:
		return
	gold = on
	_gold_set = true
	# Music-alt: with no album art the accents are gold.
	var c := Kit.ACCENT_GOLD if on else Kit.WHITE
	title.color = c
	heart_circle.color = Kit.RING_GOLD_19 if on else Kit.BUTTON_50
	pp_circle.color = Kit.RING_GOLD_19 if on else Kit.BUTTON_50
	heart_outline.color = c
	heart_filled.color = c
	pause_icon.color = c
	play_icon.color = c
	skip_icon.color = c
	track.set_colour(c)


## In a right-hand corner the capsule's outline is mirrored; text and controls keep their order.
func set_mirrored(on: bool) -> void:
	if mirrored == on:
		return
	mirrored = on
	for s in [bg_plain, bg_art, art_tint, overlay]:
		s.set_flip_x(on)
	if on:
		bg_art.set_image(bg_art.texture, Rect2(0, -188.5, 532, 532))
	# The content's left padding (110) clears the ring; mirrored, it is the right padding and the
	# left is the content's own 12.
	var dx := -(110.0 - 12.0) if on else 0.0
	music.position = Vector2(dx, 0)
	ad.position = Vector2(dx, 0)


func set_sponsor_logo(logo: Texture2D) -> void:
	badge_logo.texture = logo
	_layout_badge()


func show(info: Dictionary) -> void:
	is_ad = info.ad and not _close
	# In the dashboard an ad keeps the music layout: the advertiser as the title, "Ads" as the
	# brand label, and no heart.
	B.show(music, not is_ad)
	B.show(ad, is_ad)
	_second = -1
	var total := int(minf(MAX_TIME_SECONDS, maxf(0, ceilf(info.duration - 0.001))))
	var total_text := Kit.time(total)
	_times = []
	for i in total + 1:
		_times.append(Kit.time(i) + Kit.WORDS.time_gap + total_text)
	var zeros := RegEx.create_from_string("[0-9]").sub(total_text, "0", true)
	if is_ad:
		var w: float = ad_title.set_fitted(info.title, 360)
		ad_title.size = Vector2(w, 23)
		# The time pill hugs the widest the times will be.
		var tw: float = ad_time.layout_width(zeros + Kit.WORDS.time_gap + total_text)
		# The design draws a hugging pill in whole points (67 for "0:08 - 0:15").
		_time_w = floorf(8 + tw + 8)
		ad_time_pill.size = Vector2(_time_w, 25)
		ad_time_bg.size = Vector2(_time_w, 25)
		ad_time.size = Vector2(tw, 13)
		# "Shop now" only when the ad has a link, 6 after the time.
		var shop := not String(info.ad_link).is_empty()
		B.show(cta, shop)
		var cw: float = 8 + cta_text.text_width(Kit.WORDS.shop_now) + 4 + 9.357 + 8
		B.place(cta, 110 + _time_w + 6, 118, cw, 25)
		cta_bg.size = Vector2(cw, 25)
		cta_text.size = Vector2(cw - 8 - 4 - 9.357 - 8, 13)
		cta_icon.position = Vector2(cw - 8 - 9.357, 7.82)
		# "About this ad" 6 after "Shop now", or after the time when there's none.
		about_ad.place(110 + _time_w + 6 + (cw + 6 if shop else 0.0), 118)
		about_ad.show(info.get("about", false))
		about_music.show(false)
		# The footer's controls moved: their presses are split again at their new halfway lines.
		_v.presses_moved()
		set_art(null)
		return
	about_ad.show(false)
	var brand_text: String = Kit.WORDS.ads.to_upper() if info.ad else info.brand
	# The brand label keeps its natural width and is never cut, unless it alone is wider than
	# the whole line; then it keeps its end (and a test key's mark).
	var bw: float = brand.set_fitted_end(brand_text, LINE_W, "" if info.ad or not info.get("test", false) else Kit.WORDS.test_prefix)
	B.place(brand, 514 - bw, 17, bw, 13)
	_fit_title(info.title, LINE_W - bw - TITLE_GAP)
	var aw: float = artist.set_fitted("" if info.ad else info.artist, 398)
	artist.size = Vector2(aw, 17)
	B.show(heart_root, not info.ad)
	var sponsor: bool = not String(info.sponsor).is_empty()
	B.show(badge, sponsor and not info.ad)
	sponsor_text.set_fitted(Kit.WORDS.powered_by + info.sponsor, 220)
	_layout_badge()
	# In the dashboard an ad has "About this ad" where a song's sponsor badge goes.
	about_music.show(info.ad and info.get("about", false))
	# 68 wide as drawn, wider only when a long time needs it.
	_time_w = 68.0 if total_text.length() <= 4 else maxf(68, 8 + time_text.layout_width(zeros + Kit.WORDS.time_gap + total_text) + 8)
	_size_time(_time_w)
	# What is drawn changed (the pill shown or hidden): the presses are split again for it.
	_v.presses_moved()


func _size_time(w: float) -> void:
	time_pill.size = Vector2(w, 25)
	time_bg.size = Vector2(w, 25)
	time_text.size = Vector2(w - 16, 13)
	badge.position = Vector2(110 + w + 6, 117.75)
	about_music.place(110 + w + 6, 117.75)


## The title takes the room the brand label leaves: whole at its size, or drawn smaller (to
## 85%) to stay whole, or at 85% cut with "...". With too little room it isn't drawn, and the
## brand label's reader name carries it.
func _fit_title(value: String, room: float) -> void:
	title.scale = Vector2.ONE
	title.position.y = TITLE_Y
	brand.reader_override = ""
	if room < TITLE_MIN_ROOM:
		title.set_fitted(value, 0)
		B.show(title, false)
		var whole := Kit.clean(value)
		if not whole.is_empty():
			brand.reader_override = whole + ", " + brand.whole
		return
	B.show(title, true)
	var natural: float = title.text_width(Kit.clean(value))
	var s := 1.0
	var drawn: float
	if natural <= room + 0.01:
		drawn = title.set_fitted(value, room)
	elif natural * TITLE_MIN_SCALE <= room + 0.01:
		s = room / natural
		drawn = title.set_fitted(value, natural)
	else:
		s = TITLE_MIN_SCALE
		drawn = title.set_fitted(value, room / s)
	title.size = Vector2(drawn, TITLE_H)
	title.scale = Vector2(s, s)
	# Smaller about the line's middle, so it stays level with the brand label.
	title.position.y = TITLE_Y + TITLE_H * (1.0 - s) * 0.5


func _layout_badge() -> void:
	var logo: bool = badge_logo.texture != null
	B.show(badge_logo, logo)
	var tx := 8.0 + 25 + 4 if logo else 8.0
	var tw := minf(220, sponsor_text.text_width(sponsor_text.text))
	B.place(sponsor_text, tx, 6, tw, 13)
	var w := tx + tw + 8
	badge.size = Vector2(w, 25)
	badge_bg.size = Vector2(w, 25)


func frame(f: float, second: int, toast: bool, held: bool, can_skip: bool, liked: bool, ad_now: bool, ad_live: bool, heart_live: bool = true) -> void:
	if _times.is_empty():
		return
	var i := clampi(second, 0, _times.size() - 1)
	if is_ad:
		ad_track.set_fraction(f)
		if second != _second:
			_second = second
			# The elapsed time white, then the rest white at 50%.
			var total: String = _times[i].split(Kit.WORDS.time_gap)[1]
			ad_time.runs = [[Kit.time(i) + " ", Kit.WHITE], [Kit.WORDS.time_gap.strip_edges(true, false) + total, Kit.TEXT_50]]
		B.show(ad_pause, not held)
		B.show(ad_play, held)
		# "Shop now" belongs to the ad while it plays. Once it has gone (ended, or cut by
		# kids mode) and nothing plays yet, it is drawn at 20% and does nothing.
		cta_press.set_rest(1.0 if ad_live else 0.2, ad_live)
		return
	track.set_fraction(f)
	if second != _second or toast != _toast:
		_second = second
		if toast != _toast:
			_toast = toast
			# "Link copied" in the time pill; the pill grows to fit it.
			var w := maxf(_time_w, 8 + time_text.layout_width(Kit.WORDS.link_copied) + 8) if toast else _time_w
			_size_time(w)
		time_text.text = Kit.WORDS.link_copied if toast else _times[i]
	B.show(pause_icon, not held)
	B.show(play_icon, held)
	# With no skip left (or during an ad) the icon is drawn at 20% and does nothing.
	var skippable := can_skip and not ad_now
	skip_press.set_rest(1.0 if skippable else 0.2, skippable)
	B.show(heart_outline, not liked)
	B.show(heart_filled, liked)
	heart_press.set_rest(1.0 if heart_live else 0.2, heart_live)
