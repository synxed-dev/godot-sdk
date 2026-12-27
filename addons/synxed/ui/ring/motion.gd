## The ring's movement, as a pure function of its state and the time in milliseconds. The light's way round is a list of
## visits: which spot it lit, when, and when it left. A new target drops the visits still to come and goes on from the
## spot lit now, so the light never jumps or starts over.
extends RefCounted

const N = preload("numbers.gd")

const LONG_AGO := -1e9


class Visit:
	extends RefCounted
	var spot := 0
	var on := LONG_AGO
	## When the light went on to the next spot; INF while it stays.
	var off := INF
	## When it came to rest here; INF for a spot only passed.
	var land := INF
	## Which way it came: 1 clockwise, -1 back.
	var dir := 1
	## How many spots clockwise of the start this is, counted along the way.
	var count := 0

	func copy() -> Visit:
		var v := Visit.new()
		v.spot = spot
		v.on = on
		v.off = off
		v.land = land
		v.dir = dir
		v.count = count
		return v


class State:
	extends RefCounted
	var n := 0
	var visits: Array[Visit] = []
	## Reduced motion: the light doesn't run; spots fade in place.
	var calm := false


class Frame:
	extends RefCounted
	## Each spot's light (0 to 1), and how far it has grown (0 at rest, 1 lit, a little over as it lands).
	var light := PackedFloat32Array()
	var grow := PackedFloat32Array()
	## The gold left on the line from each spot to the next, clockwise.
	var lines := PackedFloat32Array()
	## The arrow: its spot (-1: none), how far behind its place it still is (in spots, signed), and how visible.
	var arrow := -1
	var arrow_behind := 0.0
	var arrow_alpha := 0.0
	var moving := false


static func _smooth(v: float) -> float:
	var t := clampf(v, 0, 1)
	return t * t * (3 - 2 * t)


static func ease_out(v: float) -> float:
	return 1 - pow(1 - clampf(v, 0, 1), 3)


static func at(spot: int, n: int, calm := false, on := LONG_AGO) -> State:
	var s := State.new()
	s.n = n
	s.calm = calm
	var v := Visit.new()
	v.spot = spot
	v.on = on
	v.land = on
	s.visits.append(v)
	return s


## Where the light is at t.
static func visit_at(s: State, t: float) -> Visit:
	var here := s.visits[0]
	for v in s.visits:
		if v.on <= t:
			here = v
	return here


## Where it is on its way to.
static func target(s: State) -> Visit:
	return s.visits[s.visits.size() - 1]


## When the light is at rest on its target.
static func lands_at(s: State) -> float:
	var v := target(s)
	return v.on if v.land == INF else maxf(v.on, v.land)


static func steps(from: int, to: int, dir: int, n: int) -> int:
	return posmod((to - from) * dir, n)


## The waits between the spots of a move of k, one fewer than its spots: the first lights at once. The light goes round
## at one speed however many spots there are, so the fewer they are, the longer it takes from each to the next.
static func waits(k: int, n: int) -> PackedFloat32Array:
	var wide := float(N.SPOTS) / n
	var out := PackedFloat32Array()
	for i in maxi(0, k - 1):
		if k <= 2:
			out.append(N.SLOW)
		elif k * wide < 5.6:
			out.append(wide * N.MIDDLE)
		else:
			out.append(wide * (N.LAST if i >= k - 3 else N.FAST))
	return out


## Sends the light k spots on from where it is now. pace: the wait between spots for a drag, which follows the hand.
static func go(s: State, t: float, k: int, dir: int, pace := -1.0) -> State:
	var out := State.new()
	out.n = s.n
	out.calm = s.calm
	for v in s.visits:
		if v.on <= t and (v.off > t or t - v.off < maxf(N.LEAVE, N.TRACE + N.TRACE_OUT)):
			out.visits.append(v.copy())
	var now := out.visits[out.visits.size() - 1]
	now.off = INF
	if k == 0:
		if now.land == INF:
			now.land = t
		return out
	if s.calm:
		now.off = t
		var v := _next(now, k, dir, t, s.n)
		v.land = t
		out.visits.append(v)
		return out
	var gaps := waits(k, s.n)
	# Sent on while it runs: the next spot keeps the run's own time from the last one. From rest it lights at once.
	var on := t
	if now.land == INF:
		on = maxf(t, now.on + (pace if pace >= 0 else (gaps[0] if not gaps.is_empty() else N.FAST * N.SPOTS / s.n)))
	var last := now
	for i in k:
		if i > 0:
			on += pace if pace >= 0 else gaps[i - 1]
		last.off = on
		last = _next(now, i + 1, dir, on, s.n)
		out.visits.append(last)
	last.land = on
	return out


static func _next(from: Visit, i: int, dir: int, on: float, n: int) -> Visit:
	var v := Visit.new()
	v.spot = posmod(from.spot + dir * i, n)
	v.on = on
	v.dir = dir
	v.count = from.count + dir * i
	return v


static func grown(ms: float) -> float:
	for i in range(1, N.GROW.size()):
		var b: Vector2 = N.GROW[i]
		if ms <= b.x:
			var a: Vector2 = N.GROW[i - 1]
			return a.y + (b.y - a.y) * maxf(0, ms - a.x) / (b.x - a.x)
	return 1.0


## Everything the ring's light, lines and arrow show at t.
static func ring_at(s: State, n: int, t: float) -> Frame:
	var f := Frame.new()
	f.light.resize(n)
	f.grow.resize(n)
	f.lines.resize(n)
	if s == null:
		return f
	var gone := maxf(N.LEAVE, N.TRACE + N.TRACE_OUT)
	for i in s.visits.size():
		var v := s.visits[i]
		if v.on > t:
			f.moving = true
			continue
		var since := t - v.on
		var staying := v.off > t
		var left := 0.0 if staying else t - v.off
		var stay := 1.0
		if not staying:
			stay = 1 - _smooth(left / N.CALM if s.calm else (left - N.LINGER) / (N.LEAVE - N.LINGER))
		f.light[v.spot] = maxf(f.light[v.spot], (_smooth(since / N.CALM) if s.calm else 1.0) * stay)
		f.grow[v.spot] = maxf(f.grow[v.spot], (_smooth(since / N.CALM) if s.calm else grown(since)) * stay)
		if since < 400 or (not staying and left < gone):
			f.moving = true
		if i > 0 and not s.calm:
			var e := s.visits[i - 1].spot if v.dir == 1 else v.spot
			f.lines[e] = maxf(f.lines[e], 1 - _smooth((since - N.TRACE) / N.TRACE_OUT))
		if v.land <= t:
			var a := t - v.land - N.ARROW_WAIT
			var alpha := clampf(a / 60, 0, 1) * (1.0 if staying else 1 - clampf(left / N.ARROW_OUT, 0, 1))
			if alpha > 0 and (f.arrow < 0 or staying or alpha > f.arrow_alpha):
				f.arrow = v.spot
				f.arrow_alpha = alpha
				f.arrow_behind = 0.0 if s.calm else (-v.dir * 0.35 * s.n / N.SPOTS) * (1 - ease_out(a / N.ARROW_MOVE))
	return f


## The card's words, ms after a change from an opacity: [how visible they are, whether the new ones show]. whole: the card
## changes its shape and picture too, which come in more slowly than words alone.
static func card_at(ms: float, from: float, whole: bool) -> Array:
	if ms < N.CARD_OUT:
		return [from * (1 - clampf(ms / N.CARD_OUT, 0, 1)), false]
	return [ease_out((ms - N.CARD_OUT) / (N.CARD_IN if whole else N.WORDS_IN)), true]


## How far the bars round the ring are out, ms after a song starts: a little, then one swell, then back to the line.
static func burst_at(ms: float) -> float:
	if ms < 0 or ms > N.BURST:
		return 0.0
	return clampf(ms / 160, 0, 1) * (0.4 + 0.6 * _smooth((ms - 500) / 200)) * (1 - _smooth((ms - 1050) / 550))
