## The ring's one table of numbers: sizes in points of a 720-point-tall frame from the ring's centre, times in
## milliseconds. Everything the ring draws comes from here, scaled to its room.
extends RefCounted

## The most spots the ring has: with more items it is a window on them.
const SPOTS := 20
const FRAME := 720.0

## Each spot's centre from the ring's own, clockwise from the top. The ring is a little wider than tall.
const RIGHT := [Vector2(0, -280), Vector2(87.3, -266.8), Vector2(168, -229), Vector2(233.5, -167.4), Vector2(278.2, -89.8),
	Vector2(296, -0.3), Vector2(280.2, 89.6), Vector2(233.5, 168.8), Vector2(167.5, 230.6), Vector2(87, 269.2), Vector2(0, 282.8)]

const SPOT := 39.0 ## a spot at rest: its outline's radius
const LIT := 49.0 ## the lit spot's gold band, at its middle
const GLOW := 130.0 ## how far the lit spot's glow reaches
const MARK := 34.0 ## the room a name or a mark has inside a spot
const ARROW := 68.0 ## the arrow's middle from the lit spot's
const ARROW_W := 11.0
const ARROW_H := 13.0
const BAR_GAP := 8.7 ## the bars round the ring
const BAR_W := 4.6
const BAR_MAX := 48.0

const CARD_CHARACTER := Rect2(-211, -120, 421, 242)
const CARD_COVER := Rect2(-198, -120, 397, 242)
## The waveform's box and the level meter's, inside the character's card.
const WAVE := Rect2(173, 82, 222, 78)
const METER := Rect2(374, 20, 23, 17)
const WAVE_BARS := 25
const WAVE_BAR_W := 5.0

## A move of one or two items, from each to the next; then the light's speed by a twentieth of the ring: a move of up
## to a quarter of it, and a longer one, which slows for its last two.
const SLOW := 300.0
const MIDDLE := 125.0
const FAST := 42.0
const LAST := 62.0
## A spot the light has left stays as it is a moment, then shrinks and dims, over by LEAVE.
const LINGER := 85.0
const LEAVE := 210.0
## The joining line keeps its gold, then lets it go.
const TRACE := 400.0
const TRACE_OUT := 100.0
const ARROW_WAIT := 42.0
const ARROW_MOVE := 100.0
const ARROW_OUT := 60.0
## The card's old words go, and the new ones come.
const CARD_OUT := 60.0
const CARD_IN := 300.0
const WORDS_IN := 90.0
const BURST := 1600.0
const GLIDE := 300.0
const CALM := 200.0
const CROSS := 150.0

## How the lit spot grows, by ms since it was lit: past its size by about 2%, settled by 400 ms.
const GROW := [Vector2(0, 0.05), Vector2(42, 0.3), Vector2(84, 0.6), Vector2(125, 0.92), Vector2(210, 1.17), Vector2(290, 1.14), Vector2(400, 1)]

## The burst's middle and half its reach, in twentieths of the ring clockwise from the lit spot: across from it.
const BARS_FROM := 12.0
const BARS_SPAN := 4.6
const RING_BARS := 94

const UP_BELOW := 600.0
const TOUCH := 44.0

static func places() -> PackedVector2Array:
	return Layout.places()


## The ring laid out in a room.
class Layout:
	extends RefCounted
	## Upright: the picture and words sit inside the ring, with the buttons under it.
	var up := false
	## The size of one of the frame's points here.
	var s := 1.0
	var centre := Vector2.ZERO
	## A spot's radius at rest, and each spot's touch area across.
	var r := SPOT
	var touch := TOUCH
	## Each spot's centre from the ring's.
	var at := PackedVector2Array()
	## Upright: the room inside the ring, across, and where the buttons start.
	var inner := 0.0
	var buttons := 0.0
	var _oval := PackedVector2Array()
	var _lengths := PackedFloat32Array()
	static var _places := PackedVector2Array()

	static func places() -> PackedVector2Array:
		if _places.is_empty():
			for i in SPOTS:
				_places.append(RIGHT[i] if i <= 10 else Vector2(-RIGHT[SPOTS - i].x, RIGHT[SPOTS - i].y))
		return _places

	## A point on the ring from its centre; f: how far round, clockwise from the top, 0 to 1.
	func way(f: float) -> Vector2:
		f -= floorf(f)
		if up:
			return _on_oval(f)
		var u := f * SPOTS
		var i := mini(int(u), SPOTS - 1)
		var p: PackedVector2Array = places()
		var a: Vector2 = p[i]
		var b: Vector2 = p[(i + 1) % SPOTS]
		var a0 := atan2(a.x, -a.y)
		var angle := a0 + wrapf(atan2(b.x, -b.y) - a0, -PI, PI) * (u - i)
		var rad := s * lerpf(a.length(), b.length(), u - i)
		return Vector2(rad * sin(angle), -rad * cos(angle))

	func make_oval(a: float, b: float) -> void:
		const N := 720
		var total := 0.0
		for i in N + 1:
			var p := Vector2(a * sin(TAU * i / N), -b * cos(TAU * i / N))
			if i > 0:
				total += p.distance_to(_oval[i - 1])
			_oval.append(p)
			_lengths.append(total)

	## By equal steps along it.
	func _on_oval(f: float) -> Vector2:
		var want := f * _lengths[_lengths.size() - 1]
		var i := clampi(_lengths.bsearch(want, false) - 1, 0, _lengths.size() - 2)
		var span := _lengths[i + 1] - _lengths[i]
		return _oval[i].lerp(_oval[i + 1], (want - _lengths[i]) / span if span > 0 else 0.0)


## The ring for a room of w by h points and this many items.
static func layout(w: float, h: float, items: int) -> Layout:
	var n := mini(items, SPOTS)
	var l := Layout.new()
	if w < h and w < UP_BELOW:
		l.up = true
		# Spots as large as the spacing allows, as close at most as the frame's are.
		var r := w * 0.07
		var z := _upright(w, h, n, r)
		while r > w * 0.05 and z.gap < 2.27 * r:
			r -= 0.25
			z = _upright(w, h, n, r)
		l.r = r
		l.s = r / SPOT
		var top := maxf(4, (h - (2 * (z.b + z.lit) + 20 + 56 + 48)) / 2)
		l.centre = Vector2(w / 2, top + z.lit + z.b)
		l.make_oval(z.a, z.b)
		l.touch = maxf(TOUCH, minf(z.gap, 2 * z.lit))
		l.inner = 2 * (z.a - z.lit - 12)
		l.buttons = l.centre.y + z.b + z.lit + 20
	else:
		l.s = maxf(0.05, minf(w, h) / FRAME)
		l.centre = Vector2(w, h) / 2
		l.r = SPOT * l.s
		l.touch = maxf(TOUCH, 86 * l.s)
	for i in n:
		l.at.append(l.way(float(i) / n))
	return l


static func _upright(w: float, h: float, n: int, r: float) -> Dictionary:
	var lit := r * LIT / SPOT
	var a := w / 2 - lit - 8
	# Taller than wide where the screen has the room, for the card's words inside.
	var b := maxf(a * 0.95, minf(a * 1.22, (h - 124) / 2 - lit - 4))
	# Tall enough that neighbours stay a finger apart.
	while _around(a, b) < n * (TOUCH + 0.6):
		b += 1
	return {"lit": lit, "a": a, "b": b, "gap": _around(a, b) / maxi(1, n)}


static func _around(a: float, b: float) -> float:
	return PI * (3 * (a + b) - sqrt((3 * a + b) * (a + 3 * b)))
