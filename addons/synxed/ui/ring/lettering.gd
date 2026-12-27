## A name set in a spot: condensed capitals on up to three lines, as large as the circle lets them be.
extends RefCounted

const Kit = preload("../kit.gd")
const FACE := "res://addons/synxed/fonts/BebasNeue-Ring.ttf"
const CAP := 0.7
const PITCH := 0.82

static var _fonts := {}


## The condensed face, and for letters it doesn't have, the player's own bold with its fallbacks.
static func font_for(text: String) -> Font:
	var kind := Kit.needs(text)
	if not _fonts.has(kind):
		var v := FontVariation.new()
		v.base_font = load(FACE)
		var after: Array[Font] = [Kit.font_for(Kit.Weight.BOLD, text)]
		v.fallbacks = after
		# A thirty-second of its size wider in every stroke, in the glyph itself: an edge drawn round it would show twice
		# where a resting spot lets the light through.
		v.variation_embolden = 0.5
		_fonts[kind] = v
	return _fonts[kind]


## Every way to put words, in order, on up to three lines.
static func splits(words: PackedStringArray) -> Array:
	var out := [[" ".join(words)]]
	for i in range(1, words.size()):
		out.append([" ".join(words.slice(0, i)), " ".join(words.slice(i))])
		for j in range(i + 1, words.size()):
			out.append([" ".join(words.slice(0, i)), " ".join(words.slice(i, j)), " ".join(words.slice(j))])
	return out


## The name's lines and size: the largest that keeps every line inside a circle of radius r. width(text): its width at
## a size of 1.
static func set_lines(text: String, r: float, width: Callable) -> Dictionary:
	var words := Kit.clean(text).strip_edges().to_upper().split(" ", false)
	if words.size() > 7:
		words = words.slice(0, 6) + PackedStringArray([" ".join(words.slice(6))])
	var best := {"lines": [" ".join(words)], "px": 0.0}
	for lines in splits(words):
		var wide := []
		for l in lines:
			wide.append(width.call(l))
		var lo := 0.0
		var hi := r * 0.82
		for k in 14:
			var px := (lo + hi) / 2
			var tall: float = (lines.size() - 1) * PITCH * px + CAP * px
			var ok := true
			for i in lines.size():
				var top: float = -tall / 2 + i * PITCH * px
				var far := maxf(absf(top), absf(top + CAP * px))
				if far >= r or wide[i] * px > 2 * sqrt(r * r - far * far):
					ok = false
					break
			if ok:
				lo = px
			else:
				hi = px
		if lo > best.px:
			best = {"lines": lines, "px": lo}
	return best


static func width_of(text: String) -> float:
	return font_for(text).get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 100).x / 100.0
