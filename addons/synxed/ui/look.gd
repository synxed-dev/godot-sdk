## The look with a sponsor's skin on top: a look sets the three colours,
## the avatar, the corner and the stations view, and nothing else.
extends RefCounted

const Kit = preload("kit.gd")
const UrlCheck = preload("../core/url_check.gd")

## The opacities over a real game, with the gold default too. A look changes colours, never these.
const CAPSULE_ALPHA := 0.6
const PANEL_ALPHA := 0.8
## A panel of words: opaque enough to be read over any game, even where the blur behind it leaves white.
const MODAL_ALPHA := 0.96
const OVERLAY_ALPHA := 0.3
const STATION_RING_ALPHA := 0.2
const CORNERS := ["top_left", "top_right", "bottom_left", "bottom_right"]

## The avatar ring and the wheel's station ring (master: ring-gold).
var accent := Color.html("#FFB90F")
## The capsule (every variant), panel and wheel background, without alpha (master: #0F0F0F).
var surface := Color.html("#0F0F0F")
## The tint drawn over album art, without alpha (master: #2C2C2E).
var background := Color.html("#2C2C2E")
var avatar_small_url := ""
var avatar_large_url := ""
var stations_view := "dashboard"
var corner_portrait := "bottom_left"
var corner_landscape := "top_left"
var skinned := false
var key := ""


func station_ring() -> Color:
	return Color(accent, STATION_RING_ALPHA)


func capsule_fill() -> Color:
	return Color(surface, CAPSULE_ALPHA)


func panel_fill() -> Color:
	return Color(surface, PANEL_ALPHA)


## State G's modal takes the look's surface at 96%; with the gold default, the
## master's own #1F1F1F.
func modal_fill() -> Color:
	if surface.to_html(false).to_upper() == "0F0F0F":
		return Color(Color.html("#1F1F1F"), MODAL_ALPHA)
	return Color(surface, MODAL_ALPHA)


func overlay_fill() -> Color:
	return Color(background, OVERLAY_ALPHA)


## The avatar for a place of this size.
func avatar_url(large: bool) -> String:
	if large:
		return avatar_large_url if not avatar_large_url.is_empty() else avatar_small_url
	return avatar_small_url if not avatar_small_url.is_empty() else avatar_large_url


## Fills this from the session's look and the sponsor's skin. Returns itself.
func resolve(look, sponsor_skin):
	var r = self
	var valid: bool = typeof(look) == TYPE_DICTIONARY and int(look.get("version", 0)) == 1
	if valid and typeof(look.get("look")) == TYPE_DICTIONARY:
		var l: Dictionary = look.look
		_apply_colours(r, l.get("colours"))
		if typeof(l.get("skin")) == TYPE_DICTIONARY:
			_apply_colours(r, l.skin.get("colours"))
		var sizes = l.get("avatar")
		if typeof(sizes) == TYPE_DICTIONARY:
			if UrlCheck.is_plain_https(sizes.get("small_url")):
				r.avatar_small_url = sizes.small_url
			if UrlCheck.is_plain_https(sizes.get("large_url")):
				r.avatar_large_url = sizes.large_url
		if r.avatar_small_url.is_empty() and r.avatar_large_url.is_empty() and UrlCheck.is_plain_https(l.get("avatar_url")):
			r.avatar_small_url = l.avatar_url
			r.avatar_large_url = l.avatar_url
	if valid and typeof(look.get("layout")) == TYPE_DICTIONARY:
		var layout: Dictionary = look.layout
		# The wheel from the menu in landscape; every other view is the dashboard.
		r.stations_view = "wheel" if layout.get("stations_view") == "wheel" else "dashboard"
		var corner = layout.get("avatar_corner")
		if typeof(corner) == TYPE_DICTIONARY:
			if corner.get("portrait") in CORNERS:
				r.corner_portrait = corner.portrait
			if corner.get("landscape") in CORNERS:
				r.corner_landscape = corner.landscape
	if typeof(sponsor_skin) == TYPE_DICTIONARY and _apply_colours(r, sponsor_skin.get("colours")):
		r.skinned = true
	r.key = "%s%s%s|%s|%s|%s|%s|%s" % [r.accent.to_html(false), r.surface.to_html(false), r.background.to_html(false),
		r.avatar_small_url, r.avatar_large_url, r.stations_view, r.corner_portrait, r.corner_landscape]
	return r


static func _apply_colours(r, c) -> bool:
	if typeof(c) != TYPE_DICTIONARY:
		return false
	var any := false
	for pair in [["background", "background"], ["surface", "surface"], ["accent", "accent"]]:
		var parsed = Kit.parse_hex(c.get(pair[0]))
		if parsed != null:
			r.set(pair[1], parsed)
			any = true
	return any
