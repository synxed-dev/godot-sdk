## The radio ring: the listener's stations, playlists and shows round a card with what plays, over the game. The player's
## menu button opens it. It draws nothing and runs nothing while it is closed, and loads nothing before it first opens.
extends Control

const N = preload("numbers.gd")
const Motion = preload("motion.gd")
const Painter = preload("painter.gd")
const Sounds = preload("sounds.gd")
const Reader = preload("reader.gd")
const Kit = preload("../kit.gd")
const Blend = preload("../blend.gd")
const Programme = preload("../../core/programme.gd")
const CoverLoader = preload("../../core/cover_loader.gd")

const WORDS := {
	"stations": "Stations", "shuffle": "Shuffle", "back": "Previous station", "forward": "Next station", "play": "Play",
	"pause": "Pause", "repeat": "Repeat", "dots": "More", "close": "Close", "like": "Like", "liked": "Liked",
	"link": "Link account", "linked": "Linked to Synxed Hub", "after_ad": "%s starts after the ad", "powered": "Powered by %s",
	"test": "TEST", "radio": "Synxed Radio", "starting": "Starting…", "choose_next": "Choose what plays next",
}
## Another choice this soon after a press takes its place, and only the last is asked for.
const SETTLE := 240.0
## Moved by the wheel, the arrow keys or a controller, the light tunes in once nothing has moved it for this long.
const REST := 700.0
## The music while the light is on its way: 10 dB down.
const DIP := 0.316
const DRAG := 9.0
const COVER_WAIT := 1200.0
const PRESS_MS := 140.0
## The most rows the menu has.
const MENU_ROWS := 5
const OPEN_MS := 160.0
const BUTTONS := ["shuffle", "back", "play", "forward", "repeat", "dots", "close"]

var player
var painter: Painter
var sounds: Sounds
var is_open := false
var l: N.Layout
## Tests and films: the system's reduced-motion setting is read from here when set (0 or 1).
var _calm_for_tests := -1
## Tests: the stick is moved by stick() alone, not read from the controllers.
var _stick_for_tests := false

# What the painter draws.
var content := {}
var heights := PackedFloat32Array()
var wave_kind := "station"
var wave_line := 0.0
var meter := PackedFloat32Array([0.2, 0.2, 0.2, 0.2])
var progress := 0.0
## A finger can't hover: on a touch screen the three dots are always there.
var touch := DisplayServer.is_touchscreen_available()
var time_now := "0:00"
var time_left := ""
var playing := false
var shuffle_gold := true
var note := ""
var note_gold := false
var menu_rows: Array = []

var _items: Array = []
var _lists_seen := -1
## With more items than spots: the item at count 0 of the light's way.
var _base := 0
var _window_at := -(1 << 30)
var _state: Motion.State
var _pending := false
## When the choice is asked for; INF while the hand is still on it.
var _ask_at := INF
var _landed := true
## The listener sent the light: where it lands is said to a screen reader.
var _tell := false
## An item was asked for and its first song isn't heard yet.
var _awaiting := false
var _asked_at := -INF
var _dipped := false
var _dip_ends := INF
var _song_at := -INF
var _burst_from := 0.0
var _raw := PackedFloat32Array()
var _ring_heights := PackedFloat32Array()
var _line_from := -1.0
var _change := {}
var _alpha := 1.0
var _cover_tex: Texture2D
var _cover_of := ""
var _cover_went := -INF
var _pictures := {}
var _marks := {}
var _asked := {}
var _faded := {}
var _glide_at := -INF
var _glide_from := {}
var _spot_keys: Array = []
var _size := Vector2.ZERO
var _safe := Rect2()
var _pixels := 1.0
var _opened_at := 0.0
var _last_step := 0.0
var _down := {}
var _hover := false
var _pressed := ""
var _press := {}
var _wheel := 0.0
var _stick_away := false
var _still_drawn := 0
var _accent := ""
var _readers := {}
var _shown_np = null
var _drawn_picture := ""
var _kids := false


func _init(p) -> void:
	player = p
	name = "radio-ring"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	layout_direction = Control.LAYOUT_DIRECTION_LTR
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR


func now() -> float:
	return player.now() * 1000.0


func calm() -> bool:
	if _calm_for_tests >= 0:
		return _calm_for_tests == 1
	# Where Godot can read the system's setting (macOS, iOS, Windows, Android); -1 where it can't.
	return DisplayServer.has_method("accessibility_should_reduce_animation") and int(DisplayServer.call("accessibility_should_reduce_animation")) == 1


# ---- opening and closing ----

func open() -> void:
	if is_open:
		return
	is_open = true
	if painter == null:
		painter = Painter.new()
		painter.build(self)
		sounds = Sounds.new()
		sounds.level = func(): return player.engine.sounds_level() if player.engine != null else 0.0
		add_child(sounds)
		_raw.resize(32)
		heights.resize(N.WAVE_BARS)
		_ring_heights.resize(N.RING_BARS)
		_accent = ""
		_make_readers()
	sounds.open()
	_opened_at = now()
	_last_step = _opened_at
	_lists_seen = -1
	_items = []
	_state = null
	_landed = true
	_pending = false
	_ask_at = INF
	_awaiting = false
	_dipped = false
	_dip_ends = INF
	_song_at = -INF
	_change = {}
	_alpha = 1.0
	content = {}
	_down = {}
	_pressed = ""
	menu_rows = []
	_hover = false
	_stick_away = false
	_glide_at = -INF
	_faded = {}
	_drawn_picture = ""
	_still_drawn = 0
	_shown_np = player.np
	_layout_now()
	visible = true
	step()


func close() -> void:
	if not is_open:
		return
	ask_now()
	is_open = false
	visible = false
	menu_rows = []
	if player.engine != null:
		player.engine.dip(1.0, N.GLIDE / 1000.0)
	_dipped = false
	sounds.close()
	painter.picture.render_target_update_mode = SubViewport.UPDATE_DISABLED


## A choice already made is asked for at once; one still in the hand isn't.
func ask_now() -> void:
	if _pending and _ask_at != INF:
		_ask_at = -INF
		_due(now())


## The room, the safe area in it, and the pixels to a point.
func place(size_: Vector2, safe: Rect2) -> void:
	_size = size_
	_safe = safe
	size = size_
	if is_open:
		_layout_now()


func _pixels_now() -> float:
	var s := get_global_transform_with_canvas().get_scale().x
	var vp := get_viewport()
	if vp != null:
		s *= vp.get_final_transform().get_scale().x
	return clampf(s, 0.25, 8.0) if s > 0 else 1.0


func _layout_now() -> void:
	_pixels = _pixels_now()
	l = N.layout(_safe.size.x, _safe.size.y, _items.size())
	painter.size(l, _size, _safe.position + l.centre, _pixels)
	_place_card()
	_refaces(true)
	_place_readers()
	_still_drawn = 0


## The boxes of everything on the card, in points of the screen.
func _place_card() -> void:
	var b := {}
	var o: Vector2 = _safe.position + l.centre
	var cover: bool = content.get("cover", false)
	var fonts := {}
	if l.up:
		# Inside the ring, top to bottom: picture, words, waveform, progress. The buttons are under it, whole size.
		var w := l.inner
		var corner := Vector2(o.x - w / 2, o.y)
		var at := func(x: float, y: float, ww: float, h: float) -> Rect2: return Rect2(corner + Vector2(x, y), Vector2(ww, h))
		var top := maxf(-104, -(l.buttons - l.centre.y) + 2 * l.r * 1.256 + 32)
		var pic := minf(72, maxf(52, -top * 0.62))
		b.pic = at.call((w - pic) / 2, top, pic, pic)
		var y := top + pic + 7
		for f in [["title", 16.0], ["sub", 12.5], ["third", 11.0]]:
			var fit := _fit(content.get(f[0], ""), Kit.Weight.MEDIUM if f[0] == "title" else Kit.Weight.REGULAR, f[1], w + 6, 11.0)
			fonts[f[0]] = fit
			b[f[0]] = at.call(-3, y, w + 6, fit[1] * 1.05)
			y += fit[1] * 1.05
		b.wave = at.call(w * 0.17, top + pic + 60, w * 0.66, 30)
		var by := top + pic + 100
		b.bar = at.call(w * 0.12, by, w * 0.76, 4)
		b.elapsed = at.call(w * 0.12, by + 9, 50, 12)
		b.left = at.call(w * 0.88 - 50, by + 9, 50, 12)
		fonts.time = 11.0
		fonts.note = 13.0
		var by2 := l.buttons - l.centre.y + 28
		var gap := minf(66, (_safe.size.x - 60) / 4.4)
		for k in [["shuffle", -2, 48], ["back", -1, 52], ["play", 0, 60], ["forward", 1, 52], ["repeat", 2, 48]]:
			b[k[0]] = at.call(w / 2 + k[1] * gap - k[2] / 2.0, by2 - k[2] / 2.0, k[2], k[2])
		b.dots = at.call(w / 2 - 24, by2 + 32, 48, 44)
		b.note = at.call(w / 2 - 140, by2 + 74, 280, 16)
		b.card = Rect2(corner + Vector2(-8, top - 8), Vector2(w + 16, -2 * top + 16))
	else:
		var k := l.s
		var at := func(x: float, y: float, w: float, h: float) -> Rect2: return Rect2(o + Vector2(x, y) * k, Vector2(w, h) * k)
		var c: Rect2 = N.CARD_COVER if cover else N.CARD_CHARACTER
		var small := func(size_: float) -> float: return maxf(size_, 11 / k)
		b.card = at.call(c.position.x, c.position.y, c.size.x, c.size.y)
		if cover:
			b.pic = at.call(-180, -101, 124, 127)
		elif k < 0.6:
			b.pic = at.call(-198, -106, 108, 108)
		else:
			b.pic = at.call(-199, -107, 146, 146)
		# On a short screen the letters are larger beside the rest: a smaller character leaves them more of the card.
		var left := -78.0 if k < 0.6 and not cover else -37.0
		var three: bool = not String(content.get("third", "")).is_empty()
		# Whole size, the lines have air between them; a short screen's larger letters have none to spare.
		var airy := k > 0.75
		var pitch: Array = [28.0, 24.0, 22.0] if airy else [small.call(20.5) * 1.2, small.call(16.0) * 1.2, small.call(14.0) * 1.2]
		var text: float = pitch[0] + pitch[1] + (pitch[2] if three else 0.0)
		var first := -107.0 if airy else -105.0
		var wide := (146.0 if touch else (183.0 if cover else 196.0)) - left
		var y := first
		for i in 3:
			var part: String = ["title", "sub", "third"][i]
			var room := (146.0 if cover else 156.0) - left if i == 0 else wide
			var fit := _fit(content.get(part, ""), Kit.Weight.MEDIUM if i == 0 else Kit.Weight.REGULAR, small.call([20.5, 16.0, 14.0][i]) * k, room * k, 11.0)
			fonts[part] = fit
			b[part] = at.call(left, y, room, pitch[i])
			y += pitch[i]
		var top := maxf(N.WAVE.position.y + N.CARD_CHARACTER.position.y, first + text + (6 if airy else 4))
		b.wave = at.call(N.WAVE.position.x + N.CARD_CHARACTER.position.x, top, N.WAVE.size.x, 42 - top)
		var x0 := -177.5 if cover else -184.5
		var bw := 357.0 if cover else 370.0
		b.bar = at.call(x0, 47, bw, 4)
		var tt: float = small.call(12.5)
		b.elapsed = at.call(x0, 57, 90, tt)
		b.left = at.call(x0 + bw - 90, 57, 90, tt)
		fonts.time = tt * k
		fonts.note = maxf(13 * k, 11)
		var by := 92.0 if k < 0.6 else 87.0
		var out := 101.0 if k < 0.6 else 120.0
		var near := 54.0 if k < 0.6 else 66.5
		for q in [["shuffle", -out, 44, 44], ["back", -near, 52, 44], ["play", 0.5, 46.6, 46.6], ["forward", near, 52, 44], ["repeat", out + 0.5, 44, 44]]:
			b[q[0]] = at.call(q[1] - q[2] / 2.0, by - q[3] / 2.0, q[2], q[3])
		b.dots = at.call(146 if cover else 153, -88 if touch and not cover else -113, 44, 44)
		b.note = at.call(-150, 130, 300, small.call(13.0) * 1.2)
		b.meter = at.call(N.METER.position.x + N.CARD_CHARACTER.position.x - (6 if cover else 0), N.METER.position.y + N.CARD_CHARACTER.position.y, N.METER.size.x, N.METER.size.y)
	b.close = Rect2(_safe.end.x - 52, _safe.position.y + 8, 44, 44)
	painter.box = b
	painter.fonts = fonts
	painter.placed(cover)
	_place_readers()
	_draw_picture()
	if not menu_rows.is_empty():
		_place_menu()


## A long name is set smaller before it is cut, never under the smallest size: [the text drawn, its size].
func _fit(text: String, weight: int, size_: float, room: float, least: float) -> Array:
	text = Kit.clean(text)
	var f := Kit.font_for(weight, text)
	var wide := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 100).x / 100.0
	var floor_ := maxf(least, size_ * 0.72)
	var s := size_
	if wide * s > room:
		s = maxf(floor_, room / wide)
	if wide * s > room + 0.01:
		var whole := roundi(s * _pixels)
		text = Kit.fit(text, f, whole, room * _pixels)
	return [text, s]


# ---- what sits on the ring ----

func _read_lists() -> void:
	var engine = player.engine
	if _lists_seen == player.lists_version:
		return
	_lists_seen = player.lists_version
	var rows: Array = []
	for s in engine.stations:
		rows.append({"key": Programme.station(s.id), "kind": "station", "name": Kit.clean(s.name), "sub": Kit.clean(s.genre), "cover": null, "id": s.id,
			"mark": s.get("mark"), "sponsor": engine.sponsor_of(s.id)})
	for s in engine.playlists:
		var sub: String = Kit.WORDS.one_track if int(s.track_count) == 1 else str(int(s.track_count)) + Kit.WORDS.tracks
		rows.append({"key": Programme.playlist(s.id), "kind": "playlist", "name": Kit.clean(s.name), "sub": sub, "cover": s.get("cover"), "id": s.id, "mark": null, "sponsor": null})
	for s in engine.shows:
		rows.append({"key": Programme.show(s.id), "kind": "show", "name": Kit.clean(s.name), "sub": Kit.clean(s.genre_line), "cover": s.get("cover"), "id": s.id, "mark": null, "sponsor": null})
	var same := rows.size() == _items.size()
	for i in rows.size():
		same = same and rows[i].key == _items[i].key
	var target := target_item()
	var was: String = target.get("key", "")
	var was_at := _index_of(was)
	var places := {}
	if not same and not _items.is_empty():
		var here := _places(now())
		for i in here.size():
			places[_spot_keys[i]] = here[i].f
	_items = rows
	for r in rows:
		_load_mark(r)
	if not same:
		var first := _state == null
		# The light stays with what it was on, if that is still there; else it goes where that was.
		var i := _index_of(was)
		if i < 0 and was_at >= 0 and not rows.is_empty():
			i = mini(was_at, rows.size() - 1)
			_pending = false
			_release(0)
		_state = _state_at(i, Motion.LONG_AGO) if i >= 0 else null
		_window_at = -(1 << 30)
		_layout_now()
		if not first:
			_glide_from = places
			_glide_at = now()
		_name_readers()
	_refaces(true)


func _index_of(key: String) -> int:
	for i in _items.size():
		if _items[i].key == key:
			return i
	return -1


func _state_at(i: int, on: float) -> Motion.State:
	_base = i
	_landed = on == Motion.LONG_AGO
	return Motion.at(i % N.SPOTS, _spots(), calm(), on)


## How many spots the ring has now: one for each item, up to 20.
func _spots() -> int:
	return mini(_items.size(), N.SPOTS)


func _by_count(count: int) -> Dictionary:
	return _items[posmod(_base + count, _items.size())]


## What a spot holds at a time.
func item_at(spot: int, t: float) -> Dictionary:
	if _items.size() <= N.SPOTS or _state == null:
		return _items[spot] if spot < _items.size() else {}
	# The ring is a window on the list that moves with the light: ten ahead of it, nine behind.
	var v := Motion.visit_at(_state, t)
	var d := posmod(spot - v.spot, N.SPOTS)
	if d > N.SPOTS / 2:
		d -= N.SPOTS
	return _by_count(v.count + d)


## What the light is on, or on its way to.
func target_item() -> Dictionary:
	if _state == null or _items.is_empty():
		return {}
	var v := Motion.target(_state)
	if _items.size() <= N.SPOTS:
		return _items[v.spot] if v.spot < _items.size() else {}
	return _by_count(v.count)


func _refaces(force := false) -> void:
	var t := now()
	var at := Motion.visit_at(_state, t).count if _state != null and _items.size() > N.SPOTS else 0
	if not force and at == _window_at:
		return
	_window_at = at
	_spot_keys = []
	for i in _spots():
		var it := item_at(i, t)
		_spot_keys.append(it.key)
		var mark = _marks.get(_mark_key(it))
		var face := {"name": it.name}
		if mark != null:
			face.mark = mark
		painter.set_face(i, face, {"name": it.name} if _faded.has(it.key) else null)
	if force:
		_name_readers()


static func _mark_key(it: Dictionary) -> String:
	if typeof(it.get("mark")) != TYPE_DICTIONARY:
		return ""
	var a = it.mark.get("addresses", [])
	# Which logo it is: its path, as the host and the signature change from one session to the next.
	return "mark:%s:%d" % [it.id, String(a[0]).get_slice("?", 0).get_slice("://", 1).trim_prefix(String(a[0]).get_slice("://", 1).get_slice("/", 0)).hash()] \
		if typeof(a) == TYPE_ARRAY and not a.is_empty() else ""


func _load_mark(it: Dictionary) -> void:
	var key := _mark_key(it)
	if key.is_empty() or _marks.has(key) or _asked.has(key):
		return
	_asked[key] = true
	var asked: bool = player.covers.get_cover(key, {"small": it.mark}, false, func(tex):
		_asked.erase(key)
		if tex == null or player.engine == null:
			return
		_marks[key] = tex
		if is_open:
			_faded[it.key] = now()
			_refaces(true))
	if not asked:
		_asked.erase(key)


## Each spot's place on the ring now, how far it has come in, and how much of its face before is left.
func _places(t: float) -> Array:
	var n := _spots()
	var g := clampf((t - _glide_at) / N.GLIDE, 0, 1)
	var e := Motion.ease_out(g)
	var out := []
	for i in n:
		var to := float(i) / n
		var p := {"f": to, "alpha": 1.0, "left": 0.0}
		var key: String = _spot_keys[i] if i < _spot_keys.size() else ""
		if g < 1:
			if not _glide_from.has(key) or (calm() and _glide_from[key] != to):
				p.alpha = e
			else:
				p.f = lerpf(_glide_from[key], to, e)
		if _faded.has(key):
			p.left = 1 - clampf((t - _faded[key]) / N.GLIDE, 0, 1)
		out.append(p)
	return out


# ---- moving the light ----

## How far, and which way, from the light's own place to an item. dir 0: a tap's way, clockwise.
func _way(i: int, dir: int) -> Array:
	var v := Motion.visit_at(_state, now())
	var n := _items.size()
	if n > N.SPOTS:
		var on := posmod(i - posmod(_base + v.count, n), n)
		if dir == 1 or (dir == 0 and on <= n - on):
			return [on, 1]
		return [0 if on == 0 else n - on, -1]
	var d := dir if dir != 0 else 1
	return [Motion.steps(v.spot, i, d, n), d]


func _move(i: int, dir: int, heard := true, pace := -1.0) -> void:
	var t := now()
	if _state == null:
		_state = _state_at(i, t)
	var w := _way(i, dir)
	sounds.drop(t)
	var before := {}
	for v in _state.visits:
		before[v.on] = true
	_state.calm = calm()
	_state = Motion.go(_state, t, w[0], w[1], pace)
	_landed = false
	if heard:
		var last := Motion.target(_state)
		for v in _state.visits:
			if v != last and v.on >= t and not before.has(v.on):
				sounds.play("click", v.on)
		if w[0] > 0:
			sounds.play("click" if pace >= 0 else ("bell" if w[0] <= 2 else "thud"), Motion.lands_at(_state))
	_close_menu()


## The listener chose: the music dips, and the choice is asked for `settle` ms later, while the light still runs.
func _send_light(i: int, dir: int, settle: float, pace := -1.0) -> void:
	if i < 0 or i >= _items.size():
		return
	player.engine.report_input()
	_pending = true
	_tell = true
	_ask_at = INF
	_move(i, dir, true, pace)
	if not player.add_to_queue_mode:
		_dip(DIP, 60)
	if settle >= 0:
		_ask_at = now() + settle


func light_spot(spot: int) -> void:
	var it := item_at(spot, now())
	if not it.is_empty():
		_send_light(_index_of(it.key), 0, SETTLE)


func step_by(dir: int, settle: float) -> void:
	var cur := target_item()
	if cur.is_empty() or _items.size() < 2:
		return
	_send_light(posmod(_index_of(cur.key) + dir, _items.size()), dir, settle)


func _shuffle() -> void:
	if Programme.kind_of(_active()) == Programme.PLAYLIST:
		player.shuffle_tapped()
		return
	var cur: String = target_item().get("key", "")
	var others := []
	for i in _items.size():
		if _items[i].kind == "station" and _items[i].key != cur:
			others.append(i)
	if not others.is_empty():
		_send_light(others[randi() % others.size()], 1, SETTLE)


func _settle(after: float) -> void:
	if _pending and _state != null:
		_ask_at = now() + after


func _dip(level: float, ms: float) -> void:
	_dipped = level < 1
	_dip_ends = INF
	player.engine.dip(level, ms / 1000.0)


func _release(ms: float) -> void:
	if _dipped:
		_dip(1.0, ms)


## What plays, or what was asked for and is on its way.
func _active() -> String:
	var e = player.engine
	if not String(e.pending).is_empty():
		return e.pending
	return e.programme if _lined_up().is_empty() else e.playing_from()


## What starts when the song playing ends, or "". A lined-up item's list is the radio's own once it is there, while the
## song before it still plays.
func _lined_up() -> String:
	var e = player.engine
	if not String(e.waiting).is_empty():
		return e.waiting
	var from: String = e.playing_from()
	if String(e.pending).is_empty() and not from.is_empty() and from != e.programme and not e.giving_way() and _index_of(from) >= 0:
		return e.programme
	return ""


## What is due now: the landing, asking for the item, and the music's return.
func _due(t: float) -> void:
	var engine = player.engine
	if _state != null and not _landed and t >= Motion.lands_at(_state):
		_landed = true
		var it := target_item()
		if not it.is_empty() and _tell:
			_say(it.name)
		_tell = false
	if _state != null and _pending and t >= _ask_at:
		_pending = false
		_ask_at = INF
		var it := target_item()
		var landing := maxf(0, Motion.lands_at(_state) - t)
		if it.is_empty():
			return
		if player.add_to_queue_mode:
			player.row_tapped(it.key)
			_lists_seen = player.lists_version
			_back_at = t + landing + REST
		elif it.key == _lined_up() and engine.programme == it.key:
			_awaiting = true
			_asked_at = t
			engine.start_lined_up(landing / 1000.0)
		elif it.key != _active():
			# What plays goes on, low, until the new one can be heard: no sooner than the landing.
			_awaiting = not engine.ad_playing()
			_asked_at = t
			engine.tune(it.key, landing / 1000.0)
			if engine.programme == it.key and String(engine.pending).is_empty():
				_awaiting = false # back before the change went ahead: what played plays on
				_dip_ends = t + landing
		elif not _awaiting:
			_dip_ends = t + landing
	if t >= _dip_ends:
		_dip(1.0, 300)
	if _awaiting and t - _asked_at > 900 and String(engine.pending).is_empty() and not engine.giving_way() and engine.current != null:
		_awaiting = false
		_release(300)


var _back_at := -INF


## The radio plays something else than the light shows (it began, a choice was refused, or a row was only lined up): the
## light goes there.
func _follow(t: float) -> void:
	if _pending or _down.get("on", false) or _items.is_empty() or t < _back_at:
		return
	var i := _index_of(_active())
	if i < 0 or target_item().get("key", "") == _active():
		return
	if _state == null:
		_state = _state_at(i, Motion.LONG_AGO if content.is_empty() else t)
		_refaces(true)
		return
	_move(i, 0, false)


# ---- the listener's hands ----

func _gui_input(e: InputEvent) -> void:
	if not is_open:
		return
	accept_event()
	if e.device == InputEvent.DEVICE_ID_EMULATION:
		return # a finger's own events count, not the mouse made of them (or the other way round)
	if e is InputEventMouseButton:
		if e.button_index == MOUSE_BUTTON_LEFT:
			if e.pressed:
				_on_down(e.position, -1)
			else:
				_on_up(e.position, -1)
		elif e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT]:
			_on_wheel(-48.0 * maxf(e.factor, 0.05))
		elif e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_RIGHT]:
			_on_wheel(48.0 * maxf(e.factor, 0.05))
	elif e is InputEventPanGesture:
		_on_wheel(12.0 * (e.delta.y if absf(e.delta.y) >= absf(e.delta.x) else e.delta.x))
	elif e is InputEventScreenTouch:
		if e.pressed:
			_on_down(e.position, e.index)
		elif e.canceled:
			_on_cancel()
		else:
			_on_up(e.position, e.index)
	elif e is InputEventScreenDrag:
		_on_move(e.position, e.index)
	elif e is InputEventMouseMotion:
		_hover = painter.box.card.has_point(e.position)
		for r in menu_rows:
			var hot: bool = r.box.has_point(e.position)
			if hot != r.hot:
				r.hot = hot
				painter.menu.queue_redraw()
		_on_move(e.position, -1)


## What is under a point: "menu:<n>", a button's name, "spot:<n>", "third", "card", or "" for outside.
func hit(p: Vector2) -> String:
	for i in menu_rows.size():
		if menu_rows[i].box.has_point(p):
			return "menu:%d" % i
	if not menu_rows.is_empty() and painter.box.menu.has_point(p):
		return "menu"
	if painter.box.close.has_point(p):
		return "close"
	var spot := _spot_near(p, false)
	if spot >= 0:
		return "spot:%d" % spot
	for b in BUTTONS:
		var r: Rect2 = painter.box[b]
		# At least 44 points of touch, never drawn any bigger.
		if r.grow_individual(maxf(0, 22 - r.size.x / 2), maxf(0, 22 - r.size.y / 2), maxf(0, 22 - r.size.x / 2), maxf(0, 22 - r.size.y / 2)).has_point(p) \
				and _nearest_button(p) == b:
			return b
	if content.get("acts", false) and painter.box.third.grow(8).has_point(p):
		return "third"
	if painter.box.card.has_point(p):
		return "card"
	if l.up and p.y > _safe.position.y + l.buttons and absf(p.x - _safe.get_center().x) < 170 and p.y < painter.box.dots.end.y:
		return "card" # between the buttons
	return ""


func _nearest_button(p: Vector2) -> String:
	var best := ""
	var near := INF
	for b in BUTTONS:
		var d: float = painter.box[b].get_center().distance_to(p)
		if d < near:
			near = d
			best = b
	return best


## The spot under a point: the nearest, where touch areas overlap. any: the way round counts, not how near the ring.
func _spot_near(p: Vector2, any: bool) -> int:
	var d := p - _safe.position - l.centre
	var best := -1
	var near := INF if any else l.touch * 0.72
	for i in l.at.size():
		var off := absf(l.at[i].angle_to(d)) if any else l.at[i].distance_to(d)
		if off < near:
			near = off
			best = i
	return best


func _on_down(p: Vector2, id: int) -> void:
	if _down.get("on", false) and _down.id != id:
		return # a second finger: the light is in the first one's hand
	var what := hit(p)
	_down = {"id": id, "at": p, "what": what, "on": false}
	if not menu_rows.is_empty() and not what.begins_with("menu") and what != "dots":
		_close_menu()
		_down.what = "menu"
		return
	_pressed = what if what in BUTTONS and can(what) else ""


func _on_move(p: Vector2, id: int) -> void:
	if _down.is_empty() or _down.id != id or not String(_down.what).begins_with("spot:"):
		return
	if not _down.on and p.distance_to(_down.at) < DRAG:
		return
	_down.on = true
	_steer(_spot_near(p, true))


## The hand is at a spot: the light follows, the shorter way round.
func _steer(spot: int) -> void:
	if spot < 0 or _state == null:
		return
	var it := item_at(spot, now())
	if it.is_empty() or it.key == target_item().get("key", ""):
		return
	var from := Motion.visit_at(_state, now()).spot
	_send_light(_index_of(it.key), 1 if Motion.steps(from, spot, 1, _spots()) <= _spots() / 2 else -1, -1, N.FAST)


func _on_up(p: Vector2, id: int) -> void:
	if _down.is_empty() or _down.id != id:
		return
	var d := _down
	_down = {}
	_pressed = ""
	if d.on:
		_settle(0)
		return
	if hit(p) != d.what:
		return
	act(d.what)


func _on_cancel() -> void:
	var on: bool = _down.get("on", false)
	_down = {}
	_pressed = ""
	if on:
		_settle(0)


## Does what a press on a thing does.
func act(what: String) -> void:
	if what.begins_with("spot:"):
		light_spot(int(what.get_slice(":", 1)))
		return
	if what.begins_with("menu:"):
		var row: Dictionary = menu_rows[int(what.get_slice(":", 1))]
		if row.on and not row.act.is_empty():
			_close_menu()
			_menu_act(row.act)
		return
	if what in BUTTONS and not can(what):
		return
	match what:
		"":
			player.close_tapped()
		"close":
			player.close_tapped()
		"back":
			step_by(-1, SETTLE)
		"forward":
			step_by(1, SETTLE)
		"play":
			player.play_pause_tapped()
		"shuffle":
			_shuffle()
		"dots":
			if menu_rows.is_empty():
				_open_menu()
			else:
				_close_menu()
		"third":
			player.ad_link_tapped()


func can(button: String) -> bool:
	match button:
		"back", "forward":
			return _items.size() > 1
		"repeat":
			return false # what plays goes round again by itself: shown on, with nothing to press
		"shuffle":
			if Programme.kind_of(_active()) == Programme.PLAYLIST:
				return player.engine.can_shuffle()
			return Programme.kind_of(_active()) == Programme.STATION and _items.filter(func(x): return x.kind == "station").size() > 1
	return true


## How large a pressed button is drawn.
func pressed(button: String) -> float:
	return 1.0 - 0.06 * float(_press.get(button, 0.0))


func dots_shown() -> bool:
	return l.up or touch or _hover or not playing or not menu_rows.is_empty()


## The level meter gives its place to the dots, except where they have one of their own.
func meter_shown() -> bool:
	return not dots_shown() or (touch and not content.get("cover", false))


func _on_wheel(by: float) -> void:
	if signf(by) != signf(_wheel):
		_wheel = 0
	_wheel += by
	if absf(_wheel) < 47.9:
		if _pending:
			_settle(REST)
		return
	var dir := 1 if _wheel > 0 else -1
	_wheel = 0
	step_by(dir, REST)


## A key or a controller's button while the ring is open. True when it is the ring's: the game doesn't get it.
func handle(e: InputEvent) -> bool:
	if not is_open:
		return false
	var dir := 0
	var main := false
	if e is InputEventKey:
		if e.pressed and (e.alt_pressed or e.ctrl_pressed or e.meta_pressed):
			return false # the game's own shortcut
		match e.keycode if e.keycode != 0 else e.physical_keycode:
			KEY_RIGHT, KEY_DOWN:
				dir = 1
			KEY_LEFT, KEY_UP:
				dir = -1
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				main = true
			_:
				return false
	elif e is InputEventJoypadButton:
		match e.button_index:
			JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_DOWN:
				dir = 1
			JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_UP:
				dir = -1
			JOY_BUTTON_A:
				main = true
			_:
				return false
	else:
		return false
	if not e.is_pressed():
		return false
	if not menu_rows.is_empty():
		_menu_key(dir, main)
	elif dir != 0:
		step_by(dir, REST)
	elif main:
		_settle(0)
	return true


## The left stick points at a spot; letting go tunes in.
func _sticks() -> void:
	if _stick_for_tests:
		return
	var at := Vector2.ZERO
	for d in Input.get_connected_joypads():
		var s := Vector2(Input.get_joy_axis(d, JOY_AXIS_LEFT_X), Input.get_joy_axis(d, JOY_AXIS_LEFT_Y))
		if s.length() > at.length():
			at = s
	stick(at)


func stick(at: Vector2) -> void:
	if at.length() > 0.6 and _state != null:
		_stick_away = true
		if _items.size() <= N.SPOTS:
			_steer(_spot_near(_safe.position + l.centre + at, true))
		elif _landed:
			# With a longer list the ring slides under the light, so the stick steps along it instead.
			step_by(1 if at.x + at.y > 0 else -1, REST)
	elif at.length() < 0.3 and _stick_away:
		_stick_away = false
		_settle(SETTLE)


# ---- the menu ----

func _open_menu() -> void:
	var e = player.engine
	var rows := []
	var add := func(act_: String, words: String, on := true, gold := false) -> void:
		rows.append({"act": act_, "words": words, "on": on, "gold": gold, "hot": false, "box": Rect2()})
	if player.np != null and player.np.is_ad:
		if player.offers_about():
			add.call("about", Kit.WORDS.about_ad)
	else:
		var key: String = player._like_key()
		var song: bool = not key.is_empty() and not player._ident_playing()
		add.call("like", WORDS.liked if song and e.is_liked(key) else WORDS.like, song)
		if not e.kids_mode():
			add.call("share", Kit.WORDS.share, e.share_available())
	add.call("queue", Kit.WORDS.add_to_queue, true, _queueing())
	if not e.kids_mode():
		add.call("link", WORDS.linked if e.hub_linked() else WORDS.link)
	if e.is_test:
		add.call("", WORDS.test, false)
	menu_rows = rows
	_place_menu()
	_still_drawn = 0


func _place_menu() -> void:
	var wide := 190.0
	var tall := 12.0
	for r in menu_rows:
		wide = maxf(wide, Kit.width(r.words, Kit.font(Kit.Weight.MEDIUM), 15) + 40)
		tall += 44.0 if not r.act.is_empty() else 28.0
	var d: Rect2 = painter.box.dots
	var y := d.end.y + 4
	if y + tall > _safe.end.y - 8:
		y = maxf(_safe.position.y + 8, d.position.y - tall - 4)
	var x := clampf(d.get_center().x - wide / 2 if l.up else d.end.x - wide, _safe.position.x + 8, _safe.end.x - wide - 8)
	painter.box.menu = Rect2(x, y, wide, tall)
	y += 6
	for r in menu_rows:
		var h := 44.0 if not r.act.is_empty() else 28.0
		r.box = Rect2(x + 6, y, wide - 12, h)
		y += h
	painter.menu.queue_redraw()
	painter.wave.queue_redraw()
	_place_menu_readers()


func _close_menu() -> void:
	if menu_rows.is_empty():
		return
	menu_rows = []
	_place_menu_readers()
	painter.menu.queue_redraw()
	painter.buttons.queue_redraw()


func _menu_key(dir: int, main: bool) -> void:
	var on: Array = menu_rows.filter(func(r): return r.on)
	if on.is_empty():
		return
	var at := -1
	for i in on.size():
		if on[i].hot:
			at = i
	if main:
		if at >= 0:
			act("menu:%d" % menu_rows.find(on[at]))
		return
	for r in menu_rows:
		r.hot = false
	on[posmod(at + dir, on.size()) if at >= 0 else (0 if dir > 0 else on.size() - 1)].hot = true
	painter.menu.queue_redraw()


func _menu_act(what: String) -> void:
	match what:
		"like":
			player.like_tapped()
		"share":
			player.share_tapped()
		"link":
			player.link_tapped()
		"about":
			player.open_about()
		"queue":
			player.engine.report_input()
			if _queueing():
				player.add_to_queue_mode = false
				if String(player.engine.waiting).is_empty() and not _lined_up().is_empty():
					player.engine.queue_next(_active()) # its list is there already: what plays goes on after its song instead
				else:
					player.engine.cancel_queue_next()
			else:
				player.add_to_queue_mode = true


## Add to Queue waits for a choice, or a choice waits for the song's end.
func _queueing() -> bool:
	return player.add_to_queue_mode or not _lined_up().is_empty()


## The way back closes the menu first. True when it did.
func close_menu_first() -> bool:
	if menu_rows.is_empty():
		return false
	_close_menu()
	return true


# ---- the card ----

## The card's words now: the item while the light has just landed there, then the song; an ad always as an ad.
func _wanted() -> Dictionary:
	var e = player.engine
	var it := target_item()
	var info: Dictionary = player.item_info()
	if info.ad:
		var next := ""
		var pending: int = _index_of(e.pending) if not String(e.pending).is_empty() else -1
		if pending >= 0:
			next = WORDS.after_ad % _items[pending].name
		var live: bool = player._ad_live() and not String(info.ad_link).is_empty()
		return {"cover": false, "title": info.title, "sub": Kit.WORDS.ad, "gold": false, "third": next if not next.is_empty() else (Kit.WORDS.shop_now if live else ""),
			"acts": next.is_empty() and live, "art": ""}
	var has_song: bool = not String(info.title).is_empty()
	if not has_song and it.is_empty():
		return {"cover": false, "title": WORDS.radio, "sub": WORDS.starting, "gold": false, "third": "", "acts": false, "art": ""}
	var active := _active()
	var other: bool = not it.is_empty() and it.key != active and not (_index_of(active) < 0 and not _pending)
	# Asked for while the light still runs, it isn't in the card before the light is there.
	if has_song and not content.is_empty() and not _landed and (_awaiting or other):
		return _change.get("to", content)
	if not it.is_empty() and (_awaiting or not has_song or (other and _landed)):
		var sponsor = it.sponsor
		return _with_picture({"title": it.name, "sub": it.sub, "gold": false, "acts": false,
			"third": WORDS.powered % (Kit.clean(sponsor.name) if sponsor != null else "Synxed")}, it, "")
	return _with_picture({"title": info.title, "sub": info.artist, "gold": true, "acts": false,
		"third": WORDS.powered % (info.sponsor if not String(info.sponsor).is_empty() else "Synxed")}, it, CoverLoader.song_key(info.item_key) if info.cover != null else "")


## A playlist or a show has its cover; without one, or with one that can't be had, the character, as a station has.
func _with_picture(c: Dictionary, it: Dictionary, song_key: String) -> Dictionary:
	c.art = ""
	if not it.is_empty() and it.kind != "station":
		if not song_key.is_empty() and player._large.has(song_key):
			c.art = song_key
			_pictures[song_key] = player._large[song_key]
		elif not song_key.is_empty() and content.get("cover", false) and now() - _cover_went < COVER_WAIT:
			c.art = content.art # the last song's stays for the next one's, so the card doesn't change twice
		else:
			var key := "ring:" + String(it.key)
			_load_picture(key, it)
			if _pictures.has(key):
				c.art = key
	c.cover = not c.art.is_empty()
	return c


func _load_picture(key: String, it: Dictionary) -> void:
	if _pictures.has(key) or _asked.has(key) or it.cover == null:
		return
	_asked[key] = true
	var asked: bool = player.covers.get_cover(CoverLoader.playlist_key(it.id) if it.kind == "playlist" else CoverLoader.show_key(it.id), it.cover, true, func(tex):
		if tex != null:
			_asked.erase(key)
			_pictures[key] = tex)
	if not asked:
		_asked.erase(key)


func _refresh(t: float) -> void:
	var c := _wanted()
	if content.is_empty():
		_show_content(c)
	elif c != _change.get("to", content):
		_change = {"at": t, "from": _alpha, "to": c, "whole": c.cover != content.cover or c.art != content.art or _change.get("whole", false)}
	if not _change.is_empty():
		var a := Motion.card_at(t - _change.at, _change.from, _change.whole)
		if a[1] and content != _change.to:
			_show_content(_change.to)
		_alpha = a[0]
		if _alpha >= 1 and a[1]:
			_change = {}
	painter.words.modulate.a = _alpha
	painter.pic.modulate.a = _alpha
	painter.wave.modulate.a = _alpha


func _show_content(c: Dictionary) -> void:
	content = c
	_drawn_picture = ""
	_place_card()
	# Only what the ring still shows is kept.
	for k in _pictures.keys():
		if _pictures.size() > 6 and k != c.art:
			_pictures.erase(k)


func _draw_picture() -> void:
	if content.is_empty():
		return
	if content.cover:
		painter.set_picture(_pictures.get(content.art), true, false)
	elif player._avatar != null:
		painter.set_picture(player._avatar, false, false)
	else:
		painter.set_picture(load("res://addons/synxed/assets/ring-avatar.webp"), false, true)


# ---- what the radio tells it ----

## A song or an ad can be heard now.
func now_playing(item) -> void:
	if not is_open or item == null:
		return
	if _shown_np != null and not _shown_np.is_ad:
		_cover_went = now()
	_shown_np = item
	_awaiting = false
	if not _pending:
		_release(0 if item.is_ad else N.CROSS)
	if not item.is_ad:
		_song_at = now()
		_burst_from = float(Motion.target(_state).spot) / _state.n if _state != null else 0.0


## A sponsor's ident sounds alone, at its own level.
func ident_playing() -> void:
	if is_open and not _pending:
		_awaiting = false
		_release(0)


# ---- every frame ----

func step() -> void:
	if not is_open or player.engine == null:
		return
	var t := now()
	var frame_ms := clampf(t - _last_step, 0, 100)
	_last_step = t
	if not is_equal_approx(_pixels_now(), _pixels):
		_layout_now()
	if player.look.accent.to_html() != _accent:
		_accent = player.look.accent.to_html()
		painter.set_accent(player.look.accent)
	if player.engine.kids_mode() != _kids:
		_kids = player.engine.kids_mode()
		_close_menu()
	_read_lists()
	_sticks()
	_due(t)
	_follow(t)
	_refaces()
	_controls(t)
	_refresh(t)
	var engine = player.engine
	var sounding: bool = playing and engine.current != null and not (_awaiting and _landed)
	sounds.step(t, frame_ms)
	sounds.read(t, sounding, engine.dipped(), _raw)
	_shape()
	var since := t - _song_at
	var still := calm()
	var out := 0.0 if still else Motion.burst_at(since)
	if out > 0:
		for i in N.RING_BARS:
			# Loudest in the middle, thinning out to a dotted line at both ends.
			var from := absf(float(i) / (N.RING_BARS - 1) - 0.5) * 2
			_ring_heights[i] = _raw[mini(_raw.size() - 1, int(from * _raw.size() * 0.8) + i % 3)] * out * pow(1 - from, 2)
	var bars := 0.0
	if since >= 0 and since < N.BURST + 200 and not still:
		bars = minf(1, since / 80) * (1 - maxf(0, (since - N.BURST + 150) / 350)) * (1.0 if _landed else 0.4)
	for k in _faded.keys():
		if t - _faded[k] >= N.GLIDE:
			_faded.erase(k)
			_refaces(true)
	var f := Motion.ring_at(_state, _spots(), t)
	painter.show(f, _places(t), _ring_heights, clampf(bars, 0, 1), _burst_from)
	var wait := _lined_up()
	for i in _spots():
		var on: bool = not wait.is_empty() and _spot_keys[i] == wait
		if painter.spots[i].queued.visible != on:
			painter.spots[i].queued.visible = on
	_wave(t)
	painter.over.material.set_shader_parameter("amount", clampf((t - _opened_at) / OPEN_MS, 0, 1))
	painter.over.material.set_shader_parameter("linear_light", Blend.linear)
	# Nothing moves and nothing sounds: the picture is left as it is.
	var quiet := not f.moving and not sounding and _change.is_empty() and heights[0] < 0.005 and heights[12] < 0.005 and _press.is_empty() and t - _glide_at > N.GLIDE
	_still_drawn = _still_drawn + 1 if quiet else 0
	painter.picture.render_target_update_mode = SubViewport.UPDATE_ONCE if _still_drawn < 20 or _still_drawn % 15 == 0 else SubViewport.UPDATE_DISABLED


## The card's bars from the sound's: a station's low notes in the middle and high ones out to both sides.
func _shape() -> void:
	var n := heights.size()
	var mid := (n - 1) / 2.0
	var kind := Programme.kind_of(_active())
	wave_kind = "playlist" if kind == Programme.PLAYLIST else ("show" if kind == Programme.SHOW else "station")
	for i in n:
		var at := float(i) / n * _raw.size() * 0.9 if wave_kind != "station" else absf(i - mid) / mid * _raw.size() * 0.75 + (1 if i > mid else 0)
		heights[i] = _raw[mini(_raw.size() - 1, int(at))]


func _wave(t: float) -> void:
	if wave_kind == "show":
		if _line_from < 0:
			_line_from = t
		wave_line = clampf((t - _line_from - 600) / 1400, 0, 1)
	else:
		_line_from = -1
		wave_line = 0
	var flat := true
	for h in heights:
		flat = flat and h < 0.02
	for i in 4:
		meter[i] = 0.2 if flat else minf(1, 0.3 + 0.2 * i + 0.3 * _raw[i * 3])
	painter.wave.queue_redraw()


## The buttons, the progress and the line under the card.
func _controls(t: float) -> void:
	var e = player.engine
	var on: bool = not e.shows_play()
	var gold: bool = Programme.kind_of(_active()) != Programme.PLAYLIST or e.shuffle()
	var key := [on, gold, can("shuffle"), can("back"), dots_shown()]
	if key != _control_key:
		_control_key = key
		playing = on
		shuffle_gold = gold
		painter.buttons.queue_redraw()
		painter.wave.queue_redraw()
		_name_readers()
	for b in BUTTONS:
		var to := 1.0 if _pressed == b else 0.0
		var was := float(_press.get(b, 0.0))
		if was != to:
			var v := move_toward(was, to, clampf(t - _pressed_at, 0, 50) / PRESS_MS)
			if v > 0 or to > 0:
				_press[b] = v
			else:
				_press.erase(b)
			painter.buttons.queue_redraw()
			painter.close.queue_redraw()
	_pressed_at = t
	var pos := 0.0
	var dur := 0.0
	var item = e.current
	if item != null and item.playback != null and player.np != null:
		pos = item.playback.position()
		dur = item.playback.duration() if item.playback.duration() > 0 else float(player.np.duration_seconds)
	elif player.held_song != null:
		dur = int(player.held_song.duration_ms) / 1000.0
	elif player.np != null:
		dur = float(player.np.duration_seconds)
	var f := clampf(pos / dur, 0, 1) if dur > 0 else 0.0
	var a := _clock(pos)
	var b2 := "-" + _clock(dur - pos) if dur > 0 else ""
	if absf(f - progress) * painter.box.bar.size.x * _pixels > 0.25 or a != time_now or b2 != time_left:
		progress = f
		time_now = a
		time_left = b2
		painter.bar.queue_redraw()
	var line := ""
	if player.now() < player._toast_until:
		line = Kit.WORDS.link_copied
	elif player.add_to_queue_mode:
		line = WORDS.choose_next
	if line != note:
		note = line
		note_gold = player.add_to_queue_mode
		painter.note.queue_redraw()


var _control_key := []
var _pressed_at := 0.0


static func _clock(seconds: float) -> String:
	var s := maxi(0, roundi(seconds))
	return "%d:%02d" % [s / 60, s % 60]


# ---- the screen reader ----

func _make_readers() -> void:
	var list := Reader.new("list", AccessibilityServer.ROLE_LIST_BOX, Callable())
	list.words = WORDS.stations
	add_child(list)
	_readers.list = list
	for i in N.SPOTS:
		var r := Reader.new("item-%d" % i, AccessibilityServer.ROLE_LIST_BOX_OPTION, light_spot.bind(i))
		list.add_child(r)
		_readers["spot:%d" % i] = r
	for b in BUTTONS:
		var r := Reader.new(b, AccessibilityServer.ROLE_BUTTON, act.bind(b))
		add_child(r)
		_readers[b] = r
	for w in ["title", "sub", "third"]:
		var r := Reader.new(w, AccessibilityServer.ROLE_STATIC_TEXT, Callable())
		add_child(r)
		_readers[w] = r
	for i in MENU_ROWS:
		var r := Reader.new("menu-%d" % i, AccessibilityServer.ROLE_MENU_ITEM, act.bind("menu:%d" % i))
		r.visible = false
		add_child(r)
		_readers["menu:%d" % i] = r
	var said := Reader.new("announce", AccessibilityServer.ROLE_STATIC_TEXT, Callable())
	said.accessibility_live = AccessibilityServer.LIVE_POLITE
	add_child(said)
	_readers.said = said


func _place_readers() -> void:
	if _readers.is_empty():
		return
	for i in N.SPOTS:
		var r: Control = _readers["spot:%d" % i]
		r.visible = i < l.at.size()
		if r.visible:
			r.size = Vector2(l.touch, l.touch)
			r.position = _safe.position + l.centre + l.at[i] - r.size / 2
	for b in BUTTONS:
		_readers[b].position = painter.box[b].position
		_readers[b].size = painter.box[b].size
	for w in ["title", "sub", "third"]:
		var r: Reader = _readers[w]
		r.position = painter.box[w].position
		r.size = painter.box[w].size
		r.words = content.get(w, "")
		r.visible = not r.words.is_empty()
	_readers.third.pressed_by(act.bind("third") if content.get("acts", false) else Callable())
	_place_menu_readers()


func _place_menu_readers() -> void:
	if _readers.is_empty():
		return
	for i in MENU_ROWS:
		var r: Reader = _readers["menu:%d" % i]
		r.visible = i < menu_rows.size()
		if r.visible:
			var row: Dictionary = menu_rows[i]
			r.position = row.box.position
			r.size = row.box.size
			r.words = row.words
			r.pressed_by(act.bind("menu:%d" % i) if row.on and not row.act.is_empty() else Callable())


func _name_readers() -> void:
	if _readers.is_empty():
		return
	var lit := _active()
	for i in _spot_keys.size():
		var it := item_at(i, now())
		var r = _readers["spot:%d" % i]
		r.words = it.name if String(it.sub).is_empty() else "%s, %s" % [it.name, it.sub]
		r.selected = it.key == lit
	for b in BUTTONS:
		_readers[b].words = WORDS[b]
	_readers.play.words = WORDS.pause if playing else WORDS.play


func _say(words: String) -> void:
	# The same name again is said again.
	_readers.said.words = words + (" " if _readers.said.words == words else "")
