## The glass rim's opacity round each kind of element, as measured on the masters.
extends RefCounted

## A profile is a dictionary. By facing: {"facing": [right, top-right, top, top-left, left,
## bottom-left, bottom, bottom-right]}, by the outward normal's angle (y up). Wide: {"corners":
## [tl, tr, br, bl], "top", "right", "bottom", "left": [(position, figure) pairs, 0..1]}.

const CORNER_TURN := 30.0
const CORNER_HOLD := 10.0


static func by_facing(tl: float, t: float, tr: float, r: float, br: float, b: float, bl: float, l: float) -> Dictionary:
	return {"facing": [r, tr, t, tl, l, bl, b, br]}


static func wide(tl: float, tr: float, br: float, bl: float, top: Array, right: Array, bottom: Array, left: Array) -> Dictionary:
	return {"corners": [tl, tr, br, bl], "top": top, "right": right, "bottom": bottom, "left": left}


static func is_wide(p: Dictionary) -> bool:
	return not p.has("facing")


## The figure at a point of the edge facing `normal` (y up), `across` 0..1 from the left and
## `down` 0..1 from the top of the element's box.
static func figure_at(p: Dictionary, normal: Vector2, across: float, down: float) -> float:
	var deg := rad_to_deg(atan2(normal.y, normal.x))
	if deg < 0:
		deg += 360.0
	if p.has("facing"):
		var facing: Array = p.facing
		var f := deg / 45.0
		var k := int(floorf(f)) % 8
		var t := f - floorf(f)
		var hold := CORNER_HOLD / 45.0
		t = clampf(t / (1 - hold), 0, 1) if (k & 1) == 0 else clampf((t - hold) / (1 - hold), 0, 1)
		return lerpf(facing[k], facing[(k + 1) % 8], t)
	var side := int(roundf(deg / 90.0)) % 4
	var off := deg - side * 90.0
	if off > 180.0:
		off -= 360.0
	var side_figure := _side_figure(p, side, across, down)
	if absf(off) < 0.01:
		return side_figure
	var corner := 0
	match side:
		0:
			corner = 1 if off > 0 else 2
		1:
			corner = 0 if off > 0 else 1
		2:
			corner = 3 if off > 0 else 0
		_:
			corner = 2 if off > 0 else 3
	return lerpf(side_figure, p.corners[corner], clampf(absf(off) / CORNER_TURN, 0, 1))


static func _side_figure(p: Dictionary, side: int, across: float, down: float) -> float:
	match side:
		0:
			return _along(p.right, down)
		1:
			return _along(p.top, across)
		2:
			return _along(p.left, down)
	return _along(p.bottom, across)


static func _along(profile: Array, at: float) -> float:
	at = clampf(at, 0, 1)
	var i := 2
	while i < profile.size():
		if at <= profile[i]:
			var x0: float = profile[i - 2]
			var x1: float = profile[i]
			return lerpf(profile[i - 1], profile[i + 1], (at - x0) / (x1 - x0)) if x1 > x0 else profile[i + 1]
		i += 2
	return profile[profile.size() - 1]


# The first table: top-left corner, top side, top-right corner, right side, bottom-right
# corner, bottom side, bottom-left corner, left side.
static var PILL = by_facing(0.29, 0.19, 0, 0.14, 0.22, 0.13, 0, 0.19)
static var ROUND_BUTTON = by_facing(0.40, 0.24, 0, 0.17, 0.24, 0.16, 0, 0.23)
static var PANEL = by_facing(0.47, 0.28, 0, 0.19, 0.30, 0.19, 0, 0.28)
static var ACTIVE_ROW = by_facing(0.47, 0.29, 0, 0.17, 0.28, 0.18, 0, 0.29)
static var MODAL = by_facing(0.15, 0.08, 0, 0.03, 0.11, 0.05, 0, 0.08)
# The second table.
static var CAPSULE = wide(0.26, 0, 0.46, 0,
	[0.0, 0.26, 0.40, 0.26, 0.60, 0.0, 1.0, 0.0],
	[0.0, 0.18, 1.0, 0.34],
	[0.0, 0.0, 0.40, 0.0, 0.60, 0.40, 1.0, 0.40],
	[0.0, 0.20, 2.0 / 3.0, 0.0, 1.0, 0.0])
static var WHEEL = wide(0.23, 0, 0.52, 0,
	[0.0, 0.22, 1.0 / 3.0, 0.22, 0.65, 0.0, 1.0, 0.0],
	[0.0, 0.04, 1.0, 0.52],
	[0.0, 0.0, 0.22, 0.0, 0.75, 0.44, 1.0, 0.47],
	[0.0, 0.19, 0.35, 0.19, 0.80, 0.0, 1.0, 0.0])
