## The Synxed player: everything it draws sits under this one CanvasLayer.
## A game may add the player scene (addons/synxed/player.tscn) to its own scene to place it;
## otherwise the Synxed singleton makes one. A game can place it, but not restyle it beyond the
## look from the server, nor rebuild it.
extends CanvasLayer

const B = preload("build.gd")
const Kit = preload("kit.gd")
const RimProfile = preload("rim_profile.gd")
const StateModel = preload("state_model.gd")
const Look = preload("look.gd")
const Capsule = preload("capsule.gd")
const Wheel = preload("wheel.gd")
const LinkScreen = preload("link_screen.gd")
const LinkedScreen = preload("linked_screen.gd")
const AboutScreen = preload("about_screen.gd")
const Ring = preload("ring/ring.gd")
const RadioEngine = preload("../core/radio_engine.gd")
const Press = preload("press.gd")
const Blend = preload("blend.gd")
const AndroidShare = preload("../platform/android_share.gd")
const CoverLoader = preload("../core/cover_loader.gd")
const Hairline = preload("hairline.gd")
const Programme = preload("../core/programme.gd")
const PlayItem = preload("../core/play_item.gd")
const UrlCheck = preload("../core/url_check.gd")

enum Placement { FROM_LOOK, TOP_LEFT, TOP_RIGHT, BOTTOM_LEFT, BOTTOM_RIGHT }

## A corner the game passes in its own code wins over the look's corner.
@export var corner: Placement = Placement.FROM_LOOK:
	set(v):
		corner = v
		_layout_dirty = true

## The menu button opens the radio ring.
const OPENS_RING := true

const MOBILE_SCALE := 0.55
const MOBILE_BELOW_POINTS := 600.0
const PILL_SWAP_SECONDS := 5.0
const TOAST_SECONDS := 2.0
# Margins at 55%, in points.
const ANCHOR_X := 37.4
const ANCHOR_BOTTOM_PORTRAIT := 52.65
const ANCHOR_TOP_LANDSCAPE := 36.85
const DASH_LEFT_PORTRAIT := 48.425
const DASH_TOP_PORTRAIT := 246.825
const DASH_LEFT_LANDSCAPE := 53.8
const DASH_TOP_LANDSCAPE := 20.15
const NARROW_PHONE := 375.0
const NARROW_MASTER := 682.0
const PANEL_HEIGHT := 642.0
## The panel is this much taller for "Link to Synxed Hub", whose text sits at 630 to 647; a
## kids-mode game has no link and keeps the drawn 642.
const HUB_ROOM := 24.0
const HUB_TOP := 630.0
## The check before "Linked to Synxed Hub" (Lucide's check at 14), and its gap to the words.
const HUB_CHECK := 14.0
const HUB_CHECK_GAP := 4.0
## State G's modal, 48.3 from the left in landscape (given at 55%).
const MODAL_LEFT_LANDSCAPE := 48.3
## The most the panel is ever cut: what the stations' list gives up before it reaches its 72 of rows (372 − 72).
## So the panel's floor is its full height less 300 (366 with the Hub link, 342 without), and the actions bar never
## rides over more of the lists than drawn.
const PANEL_CUT_MAX := 300.0
## How far the wheel reaches from the screen's centre: up and down to its top station's frame and bottom label (325),
## and sideways to the side stations' labels (334).
const WHEEL_REACH := 325.0
const WHEEL_REACH_X := 334.0
## The room kept between an open state and the screen's edge, beyond its safe area.
const EDGE := 8.0
const RING_IN_MIRRORED_B := 596.0 - 165.0
const WHEEL_STATIONS := 8
const MAX_SMALL_IMAGES := 96
# The three columns, their lists' boxes inside the panel and their fades.
const COLUMN_X := [29.0, 200.0, 371.0]
const LIST_HEIGHT := [372.0, 377.0, 462.0]
const COLUMN_NAMES := ["stations", "playlist", "djs"]
const FADES := [[Vector2(146.017, -17.2351), Vector2(298.558, 265.609)], [], [Vector2(150.833, 121.837), Vector2(190.289, 317.058)]]
# The thumbs' frames, clockwise from the top.
const THUMB_SLOTS := [Vector2(514, 146), Vector2(714, 222), Vector2(797, 417), Vector2(714, 607),
	Vector2(514, 700), Vector2(314, 607), Vector2(231, 417), Vector2(314, 222)]

var opens_ring := OPENS_RING
## The radio ring, made the first time it opens.
var ring

var engine
var covers
var model := StateModel.new()
var look = Look.new()
var _look_key := ""
var _clock_for_tests: Callable
var _clipboard_for_tests: Callable
## Stands in for the platform's share sheet in tests: called with the link, returns whether a sheet opened.
var _share_sheet_for_tests: Callable
var _open_url_for_tests: Callable
var _at_front_for_tests: Callable

var screen: Control
var scrim
var scrim_press
var state_a: Control
var state_b: Control
var state_c: Control
var state_d: Control
var panel
var wheel_ring
var rings: Array = []
var ring_b: Dictionary
var pill_now: Control
var pill_by: Control
var pill_song
var pill_sponsor
var _pill_sponsor_text := ""
var pill_logo
var cap_b
var cap_d
var wheel
var actions_bar: Control
var shuffle_icon
var shuffle_text
var shuffle_press
var queue_icon
var queue_text
var share_press
var columns: Array = []
var hub_row: Control
var hub_text
var hub_press
var hub_box: Control
var hub_check
var queue_press
var link
## State G while the radio says this install is linked: "Linked to Synxed Hub", no code asked for.
var linked
var showing_linked := false
## State G as "About this ad": the sheet for the ad drawn when it opened.
var about
var showing_about := false
## Ads reported while this player lives, by slot: one report each. And reports on their way, by slot, with their
## reason: a sheet closed and opened again on that ad shows "Sending…" with it, never a second send.
var _reported := {}
var _reports_sending := {}
## Where the sheet is drawn, for centring it again when its height changes.
var _about_scale := 1.0
var _about_x := 0.0
## State A's press: during an ad a screen reader offers "About this ad" on it.
var a_press
var _hub_kids := false
## The row reads "Linked to Synxed Hub" (with its check) now.
var hub_linked_shown := false
var thumbs: Array = []

var draw_scale := MOBILE_SCALE
var landscape := false
var screen_size := Vector2(390, 844)
var _safe := Rect2(0, 0, 390, 844)
var _layout_forced := false
var _layout_dirty := true
var _last_window := Vector2i.ZERO
var _last_safe := Rect2i()
var _last_ui_scale := 1.0
var _mirrored_b := false
var _panel_height := PANEL_HEIGHT
var _panel_full := PANEL_HEIGHT

var _shown_key := ""
var _ever_shown := false
var np = null
var held_song = null
var _pill_swap_at := 0.0
var pill_sponsor_shown := false
var _toast_until := 0.0
var add_to_queue_mode := false
var lists_version := 0
var _rendered_lists := -2
var _rendered_active := ""
var _rendered_playing := ""
var _rendered_thumbs := -2
var _thumbs_active := ""
var _actions_init := false
var _shuffle_shown := false
var _shuffle_live := true
var _queue_shown := false
var _kids_shown := false
## The last song drawn, which the player draws again when kids mode cuts the ad after it.
var _last_song_np = null
var _last_song_programme := ""
var _share_shown := true
var _presses: Array = []
var _neighbour_groups: Array = []
## True for the rest of the frame in which a back press closed something.
var _took_frame := -1

var _avatar: Texture2D
var _small := {}
var _large := {}
var _large_order: Array = []
var _cover_for := ""
var _cover_retry_at := INF
var _sponsor_logo: Texture2D
var _sponsor_logo_url := ""
var _avatar_retry := false
var _logo_retry := false
var _rows_retry := false
var _images_retry_at := 0.0


func _init() -> void:
	layer = 100
	name = "SynxedPlayer"


## Connects the player to the radio. Called by the Synxed singleton.
func attach(radio_engine) -> void:
	if engine != null:
		return
	engine = radio_engine
	covers = CoverLoader.new(engine)
	if screen == null:
		_build()
	# A new radio: nothing shown yet.
	model.hide()
	_ever_shown = false
	_shown_key = ""
	np = null
	held_song = null
	engine.now_playing_changed.connect(_on_now_playing)
	engine.session_changed.connect(_on_session)
	_on_session()
	if engine.now_playing != null:
		_on_now_playing(engine.now_playing)


func detach() -> void:
	if engine == null:
		return
	if engine.now_playing_changed.is_connected(_on_now_playing):
		engine.now_playing_changed.disconnect(_on_now_playing)
	if engine.session_changed.is_connected(_on_session):
		engine.session_changed.disconnect(_on_session)
	if ring != null:
		ring.close()
	engine = null
	# With no radio behind it, nothing of the last one stays drawn or takes a press.
	model.hide()
	np = null
	held_song = null
	_last_song_np = null
	_shown_key = ""
	_ever_shown = false
	if screen != null:
		B.show(screen, false)


func _exit_tree() -> void:
	_exit_tree_unregister()
	detach()


## The ring, the dashboard, the wheel or state G is open (or a back press closed one this frame).
func is_open() -> bool:
	return model.state == StateModel.View.C or model.state == StateModel.View.D or model.state == StateModel.View.G \
			or model.state == StateModel.View.R \
		or _took_frame == Engine.get_process_frames()


## The code screen is open.
func link_open() -> bool:
	return model.state == StateModel.View.G


func now() -> float:
	return _clock_for_tests.call() if _clock_for_tests.is_valid() else Time.get_ticks_usec() / 1000000.0


# ---- engine events ----

func _on_session() -> void:
	lists_version += 1
	# The stations' count decides which open state the scale fits (the wheel takes at most eight).
	_layout_dirty = true
	_apply_look()


func _on_now_playing(item) -> void:
	if item == null or item.is_ident:
		if item != null and ring != null:
			ring.ident_playing()
		return
	np = item
	if not item.is_ad:
		_last_song_np = item
		_last_song_programme = engine.programme
	elif _last_song_programme != engine.programme:
		_last_song_np = null # a song from another programme is never the one before this ad
	var was_held := held_song != null
	held_song = null
	# During a DJ mix each track of its list is its own item.
	var key: String = ("ad:%s%s" % [item.advertiser, item.duration_seconds]) if item.is_ad else (item.item_key if not String(item.item_key).is_empty() else item.track_id)
	if key != _shown_key:
		_shown_key = key
		# B when a song starts; D and C stay open, their details changed in place.
		model.song_started(now(), engine.settings.mini_player_seconds)
		_ever_shown = true
		_show_item()
	elif was_held:
		model.song_started(now(), engine.settings.mini_player_seconds) # the capsule's seconds count from the real start
	_apply_look()
	if ring != null:
		ring.now_playing(item)


# ---- every frame ----

func _process(_delta: float) -> void:
	step()


func step() -> void:
	if engine == null or screen == null:
		return
	# The game's viewport blends in linear light (HDR 2D in Forward+ or Mobile).
	var lin := Blend.active_for(get_viewport())
	if lin != Blend.linear:
		Blend.linear = lin
		_redraw_all(screen)
	var t := now()
	if not _layout_forced:
		var win := DisplayServer.window_get_size() if DisplayServer.get_name() != "headless" else Vector2i.ZERO
		var safe := DisplayServer.get_display_safe_area() if DisplayServer.get_name() != "headless" else Rect2i()
		# The game's own UI scale (a settings slider, say) grows or shrinks the player too.
		var ui := ui_scale()
		if _layout_dirty or win != _last_window or safe != _last_safe or ui != _last_ui_scale:
			_last_ui_scale = ui
			_last_window = win
			_last_safe = safe
			layout()
	elif _layout_dirty:
		_place(screen_size, _safe)
	model.tick(t, engine.settings.mini_player_seconds)
	_after_kids_cut()
	_update_visibility()
	if model.state == StateModel.View.HIDDEN:
		return
	_update_frame(t)


## Kids mode cut the ad drawn: the advertiser's line goes at once. The player draws the song before the ad
## again, or nothing until the next song (as at a session's start) when the ad was all that was drawn.
func _after_kids_cut() -> void:
	if np == null or not np.is_ad or not engine.kids_mode() or engine.ad_playing():
		return
	if _last_song_np != null:
		np = _last_song_np
		_shown_key = np.item_key if not String(np.item_key).is_empty() else np.track_id
		_show_item()
	else:
		np = null
		_shown_key = ""
		_ever_shown = false
		if model.state != StateModel.View.HIDDEN:
			model.hide()


func _update_visibility() -> void:
	# Nothing at all when the radio is off; nothing until the first song is ready.
	var on: bool = engine.visible()
	if on and not _ever_shown and engine.is_held() and engine.current == null:
		# A radio that starts quiet shows what it will play, paused, once it is ready.
		var nxt = engine.next_item
		var song = nxt.song if nxt != null and nxt.kind == PlayItem.Kind.SONG and nxt.is_ready() else null
		if song != null:
			held_song = song
			np = null
			_shown_key = PlayItem.key_of(song)
			_ever_shown = true
			model.song_started(now(), engine.settings.mini_player_seconds)
			_show_item()
	if not on or not _ever_shown:
		if model.state != StateModel.View.HIDDEN:
			model.hide()
		if not on:
			_ever_shown = false
			_shown_key = ""
			np = null
			held_song = null
			_last_song_np = null
	var s: int = model.state
	B.show(screen, s != StateModel.View.HIDDEN)
	B.show(state_a, s == StateModel.View.A)
	B.show(state_b, s == StateModel.View.B)
	B.show(state_c, s == StateModel.View.C)
	B.show(scrim, s == StateModel.View.C)
	B.show(state_d, s == StateModel.View.D)
	# Kids mode never offers the link (the panel keeps 642); an open code screen closes.
	var kids: bool = engine.kids_mode()
	if kids != _hub_kids:
		_hub_kids = kids
		B.show(hub_row, not kids)
		_layout_dirty = true
	if s == StateModel.View.G and kids:
		model.close_link(now(), engine.settings.mini_player_seconds) # not the player's input
		link.forget()
		linked.forget()
		about.forget()
		showing_about = false
		s = model.state
		B.show(state_b, s == StateModel.View.B)
		B.show(state_c, s == StateModel.View.C)
		B.show(scrim, s == StateModel.View.C)
		B.show(state_d, s == StateModel.View.D)
	# The code screen closed any way (hidden too): its code is forgotten, an answer on its way dropped.
	if s != StateModel.View.G and (link.phase != LinkScreen.Phase.ASKING or not link.code.is_empty()):
		link.forget()
	if s != StateModel.View.G:
		showing_linked = false
		if showing_about:
			showing_about = false
			about.forget()
	_render_hub_row()
	B.show(about.root, s == StateModel.View.G and showing_about)
	B.show(about.outside, s == StateModel.View.G and showing_about)
	B.show(link.root, s == StateModel.View.G and not showing_linked and not showing_about)
	B.show(link.outside, s == StateModel.View.G and not showing_linked and not showing_about)
	B.show(linked.root, s == StateModel.View.G and showing_linked)
	B.show(linked.outside, s == StateModel.View.G and showing_linked)
	if s == StateModel.View.R and ring == null:
		ring = Ring.new(self)
		screen.add_child(ring)
		ring.place(screen_size, _safe)
	if ring != null and ring.is_open != (s == StateModel.View.R):
		if ring.is_open:
			ring.close()
		else:
			ring.open()
	if s != StateModel.View.D and s != StateModel.View.R and add_to_queue_mode:
		add_to_queue_mode = false


func _update_frame(t: float) -> void:
	_retry_images(t)
	var ad: bool = np != null and np.is_ad
	# The pill in A swaps between the song and the sponsor every 5 seconds.
	if t >= _pill_swap_at:
		_pill_swap_at = t + PILL_SWAP_SECONDS
		pill_sponsor_shown = not pill_sponsor_shown and _has_sponsor_now() and not ad
	if model.state == StateModel.View.A:
		B.show(pill_now, not pill_sponsor_shown)
		B.show(pill_by, pill_sponsor_shown)
	# The progress and times show the position; nothing can be dragged or tapped.
	var pos := 0.0
	var dur := 0.0
	var playing = engine.current
	if playing != null and playing.playback != null and np != null:
		pos = playing.playback.position()
		dur = playing.playback.duration() if playing.playback.duration() > 0 else float(np.duration_seconds)
	elif held_song != null:
		dur = int(held_song.duration_ms) / 1000.0
	elif playing == null and np != null and not np.is_ad:
		dur = float(np.duration_seconds) # The next song, drawn at its start after a silent skip
	var f := clampf(pos / dur, 0, 1) if dur > 0 else 0.0
	var second := int(pos)
	var toast := t < _toast_until
	var held: bool = engine.shows_play() # the play icon while the game holds the radio
	var can_skip: bool = engine.can_skip()
	var like_key := _like_key()
	# A quiet start's song shown paused has no np yet; its heart follows its like all the same.
	var liked: bool = not ad and not like_key.is_empty() and engine.is_liked(like_key)
	# The drawn ad is still the one playing (not ended, not cut by kids mode).
	var ad_live: bool = ad and _ad_live()
	# During a sponsor's ident the heart is drawn at 20% and does nothing, as Share; it comes back with the next song.
	var heart_live: bool = not _ident_playing()
	match model.state:
		StateModel.View.B:
			cap_b.frame(f, second, toast, held, can_skip, liked, ad, ad_live, heart_live)
		StateModel.View.D:
			cap_d.frame(f, second, toast, held, can_skip, liked, ad, ad_live, heart_live)
			_update_dashboard()
		StateModel.View.C:
			wheel.frame(f, second, held, can_skip, liked, ad, heart_live)
			_update_wheel()
		StateModel.View.G:
			link.frame(t)
		StateModel.View.R:
			ring.step()


func _ident_playing() -> bool:
	return engine != null and engine.current != null and engine.current.kind == PlayItem.Kind.IDENT


func _like_key() -> String:
	if np == null:
		return PlayItem.key_of(held_song) if held_song != null else ""
	return np.item_key if not String(np.item_key).is_empty() else np.track_id


func _has_sponsor_now() -> bool:
	if engine.kids_mode():
		return false
	if np != null:
		return not String(np.sponsor_name).is_empty()
	# A quiet start's song shown paused: the station it will play on names its sponsor.
	return held_song != null and engine.sponsor_of_item(engine.station_id(), engine.show_id()) != null


# ---- what is shown ----

func _show_item() -> void:
	var info := item_info()
	cap_b.show(info)
	cap_d.show(info)
	wheel.show(info)
	_show_pill(info)
	# The folded ring has no room for the pill: a screen reader offers it as an action.
	a_press.reader_actions = [[Kit.WORDS.about_ad, open_about]] if info.ad and info.get("about", false) else []
	pill_sponsor_shown = false
	_pill_swap_at = now() + PILL_SWAP_SECONDS
	_load_cover(info)
	_load_sponsor_logo(info)


func item_info() -> Dictionary:
	var i := {"ad": false, "title": "", "artist": "", "brand": "", "sponsor": "", "ad_link": "", "track_id": "",
		"item_key": "", "sponsor_logo_url": "", "cover": null, "duration": 0.0, "test": engine.is_test}
	var label := String(engine.settings.brand_label)
	if label.is_empty():
		label = Kit.WORDS.default_brand
	# The brand label, upper case as drawn; with a test key it starts "TEST · ".
	i.brand = ((Kit.WORDS.test_prefix if engine.is_test else "") + Kit.clean(label)).to_upper()
	if np != null and np.is_ad:
		i.ad = true
		# An ad with an empty advertiser (the contract allows one) is "Ad" in A's pill, B's title and
		# for the screen reader, never an empty pill or a blank line.
		i.title = np.advertiser if not Kit.blank(np.advertiser) else Kit.WORDS.ad
		i.ad_link = np.ad_link
		i.duration = np.duration_seconds
		i.about = offers_about()
		return i
	var sponsor = null
	if np != null:
		i.title = np.title
		i.artist = np.artist
		i.track_id = np.track_id
		i.item_key = _like_key()
		i.cover = np.cover
		i.duration = np.duration_seconds
		sponsor = engine.sponsor_of_item(np.station_id, String(np.get("show_id", "")))
	elif held_song != null:
		i.title = held_song.title
		i.artist = held_song.artist
		i.track_id = held_song.track_id
		i.item_key = PlayItem.key_of(held_song)
		i.cover = held_song.get("cover")
		i.duration = int(held_song.duration_ms) / 1000.0
		sponsor = engine.sponsor_of_item(engine.station_id(), engine.show_id())
	if sponsor != null:
		i.sponsor = Kit.clean(sponsor.name)
		i.sponsor_logo_url = _small_logo(sponsor)
	return i


## The sponsor's logo in its small size, in a small place.
static func _small_logo(s: Dictionary) -> String:
	var art = s.get("artwork")
	if typeof(art) == TYPE_DICTIONARY:
		for size in ["small", "large"]:
			var f = art.get(size)
			if typeof(f) == TYPE_DICTIONARY:
				for a in f.get("addresses", []):
					if UrlCheck.is_plain_https(a):
						return a
	return s.artwork_url if UrlCheck.is_plain_https(s.get("artwork_url")) else ""


func _show_pill(info: Dictionary) -> void:
	var t: String = info.title if info.ad or String(info.artist).is_empty() else info.title + Kit.WORDS.song_artist_gap + info.artist
	pill_song.set_fitted(Kit.capitalize(Kit.clean(t)), 79)
	_pill_sponsor_text = Kit.capitalize(Kit.WORDS.powered_by + info.sponsor)
	_layout_pill_by()
	B.show(pill_by, false)
	B.show(pill_now, true)


## State A's "Powered by" pill: logo, gap 6, then the text. Without a logo (none, not loaded
## yet, or failed) the text starts at the pill's padding, as the capsule's badge closes up.
func _layout_pill_by() -> void:
	var logo: bool = pill_logo.texture != null
	var x := 40.0 if logo else 9.0
	var w := 48.0 if logo else 79.0
	B.place(pill_sponsor, x, 7, w, 15)
	pill_sponsor.set_fitted(_pill_sponsor_text, w)


# ---- presses ----

func tap_a() -> void:
	engine.report_input()
	if model.tap(now(), StateModel.View.A) == StateModel.Tap.LIKE:
		like_tapped()


func tap_b() -> void:
	engine.report_input()
	if model.tap(now(), StateModel.View.B) == StateModel.Tap.LIKE:
		like_tapped()


func like_tapped() -> void:
	# The song playing, or a quiet start's first song shown paused. Never during an ident.
	if (np == null and held_song == null) or (np != null and np.is_ad) or _ident_playing():
		return
	engine.like()


func play_pause_tapped() -> void:
	engine.toggle_play()


func skip_tapped() -> void:
	engine.skip()


func menu_tapped() -> void:
	engine.report_input()
	if opens_ring:
		model.open_ring()
	else:
		model.open_menu(opens_wheel(landscape))
	lists_version += 1


## The wheel is the open state in landscape when the look asks for it and there are at most eight stations; otherwise
## the dashboard is.
func opens_wheel(land: bool) -> bool:
	return look.stations_view == "wheel" and land and engine != null and engine.stations.size() <= WHEEL_STATIONS


## The platform's back press closes the ring (its own menu first), the dashboard, the wheel or state G. True when it did.
func close_by_back() -> bool:
	if engine == null:
		return false
	if model.state == StateModel.View.G:
		close_link()
		_took_frame = Engine.get_process_frames()
		return true
	if model.state == StateModel.View.R:
		if ring == null or not ring.close_menu_first():
			close_tapped()
		_took_frame = Engine.get_process_frames()
		return true
	if model.state != StateModel.View.D and model.state != StateModel.View.C:
		return false
	close_tapped()
	_took_frame = Engine.get_process_frames()
	return true


func ring_open() -> bool:
	return engine != null and model.state == StateModel.View.R and ring != null and ring.is_open


## A key or a controller's button while the ring is open. True when it is the ring's: the game doesn't get it.
func ring_input(event: InputEvent) -> bool:
	return ring_open() and ring.handle(event)


func close_tapped() -> void:
	engine.report_input()
	_ask_ring()
	add_to_queue_mode = false
	model.close(now(), engine.settings.mini_player_seconds)


## A choice made on the ring a moment before it closes still counts, as what it was made for.
func _ask_ring() -> void:
	if ring != null and ring.is_open:
		ring.ask_now()


## "Link to Synxed Hub": state G's code screen, and the code asked for at once.
func link_tapped() -> void:
	engine.report_input()
	if engine.kids_mode() or (model.state != StateModel.View.D and model.state != StateModel.View.R):
		return
	_ask_ring()
	add_to_queue_mode = false
	model.open_link()
	# Linked: the linked screen, and no code is asked for.
	showing_linked = engine.hub_linked()
	if showing_linked:
		linked.show()
	else:
		link.ask()


## The close button, Back or a tap outside: back to where state G opened (the dashboard for the Hub's screens),
## the code forgotten, and an unsent report dropped.
func close_link() -> void:
	engine.report_input()
	model.close_link(now(), engine.settings.mini_player_seconds)
	link.forget()
	linked.forget()
	about.forget()
	showing_linked = false
	showing_about = false


## "About this ad" is offered while an ad is drawn (through the ident after it), and not in kids mode.
func offers_about() -> bool:
	return np != null and np.is_ad and np.get("ad_ref") != null and engine != null and not engine.kids_mode()


## The pill, or state A's screen-reader action: the sheet for the ad drawn. It never touches the ad's audio and
## counts no click.
func open_about() -> void:
	engine.report_input()
	if not offers_about() or model.state == StateModel.View.HIDDEN:
		return
	var ref: Dictionary = np.ad_ref
	var slot := String(ref.slot_id)
	if model.state != StateModel.View.G:
		model.open_about()
	link.forget()
	linked.forget()
	showing_linked = false
	showing_about = true
	about.open(ref, String(_reports_sending.get(slot, "")), _reported.has(slot))


## The sheet's "Send report": once per ad, also if the sheet closes meanwhile; nothing is sent again or later.
func send_report(ref: Dictionary, reason: String) -> void:
	var slot := String(ref.slot_id)
	if _reports_sending.has(slot) or _reported.has(slot):
		return
	_reports_sending[slot] = reason
	about.report_sending()
	engine.report_ad(ref, reason, func(answer: int):
		_reports_sending.erase(slot)
		if answer == RadioEngine.ReportAnswer.SENT:
			_reported[slot] = true
		if about.is_open() and String(about.ad.slot_id) == slot:
			about.report_answered(answer))


## The sheet's height changed: centred again, top to bottom.
func about_resized() -> void:
	if about == null:
		return
	_put(about.root, _about_x, (screen_size.y - about.drawn_height * _about_scale) / 2, _about_scale)


## The code onto the clipboard (Godot has no share sheet).
func copy_text(text: String) -> void:
	if _clipboard_for_tests.is_valid():
		_clipboard_for_tests.call(text)
	else:
		DisplayServer.clipboard_set(text)


func _scrim_tapped() -> void:
	engine.report_input()
	model.close(now(), engine.settings.mini_player_seconds)


func _outside_ring(pos_in_scrim: Vector2) -> bool:
	var ring_centre: Vector2 = wheel_ring.get_global_transform() * (wheel_ring.size / 2)
	var p: Vector2 = scrim.get_global_transform() * pos_in_scrim
	var radius: float = wheel_ring.size.x / 2 * wheel_ring.get_global_transform().get_scale().x
	return p.distance_to(ring_centre) > radius


## State B's tap area: inside the ring's circle or the capsule's outline (mirrored with it).
func _on_b_shape(pos_in_tap: Vector2) -> bool:
	var tap: Control = state_b.get_node("tap")
	var p: Vector2 = tap.get_global_transform() * pos_in_tap
	var ring: Control = ring_b.root
	var ring_t := ring.get_global_transform()
	if p.distance_to(ring_t * (ring.size / 2)) <= ring.size.x / 2 * ring_t.get_scale().x:
		return true
	var shape = cap_b.bg_art if cap_b.bg_art.visible else cap_b.bg_plain
	return Geometry2D.is_point_in_polygon(shape.get_global_transform().affine_inverse() * p, shape.outline())


## An ad is playing now and kids mode is off: only then does "Shop now" open its link.
func _ad_live() -> bool:
	return engine.ad_playing() and not engine.kids_mode()


func ad_link_tapped() -> void:
	# With no ad playing (it ended, or kids mode cut it) a tap opens nothing and counts nothing.
	if not _ad_live():
		return
	var url: String = np.ad_link if np != null and np.is_ad else ""
	if not UrlCheck.is_plain_https(url):
		return
	engine.ad_link_opened()
	if _open_url_for_tests.is_valid():
		_open_url_for_tests.call(url)
	else:
		OS.shell_open(url)


## The Hub's link for a code: the Hub app where it is installed (a universal link on iOS, an App
## Link on Android), its website otherwise. Nothing asks which apps are installed. True when it opened.
func open_hub_link(url: String) -> bool:
	if not UrlCheck.is_plain_https(url):
		return false
	if _open_url_for_tests.is_valid():
		_open_url_for_tests.call(url)
		return true
	return OS.shell_open(url) == OK


## The game is at the front (always, headless).
func at_front() -> bool:
	if _at_front_for_tests.is_valid():
		return _at_front_for_tests.call()
	return DisplayServer.get_name() == "headless" or DisplayServer.window_is_focused()


## The game back at the front after the code screen opened its link: the screen closes, the radio
## as it was. Any other return leaves it.
## The same after the linked screen opened the Hub. Either way the radio is asked once whether this
## install is linked now, and the row follows its answer (a refusal keeps what it showed).
func _notification(what: int) -> void:
	if what != NOTIFICATION_APPLICATION_RESUMED or link == null or not link_open():
		return
	var back: bool = linked.came_to_front() if showing_linked else link.came_to_front()
	if back:
		close_link()
		if engine != null:
			engine.hub_link_check()


func share_tapped() -> void:
	if engine.kids_mode():
		return # none in a kids game
	var url: String = engine.share()
	if url.is_empty():
		return
	# The device's share sheet where there is one (Android). Elsewhere, or if it can't be opened,
	# the link is copied and the time pill says so.
	var sheet: bool = _share_sheet_for_tests.call(url) if _share_sheet_for_tests.is_valid() else AndroidShare.share(url)
	if sheet:
		return
	if _clipboard_for_tests.is_valid():
		_clipboard_for_tests.call(url)
	else:
		DisplayServer.clipboard_set(url)
	_toast_until = now() + TOAST_SECONDS


func add_to_queue_tapped() -> void:
	engine.report_input()
	add_to_queue_mode = not add_to_queue_mode
	if not add_to_queue_mode:
		engine.cancel_queue_next() # Tapped again before a row: nothing waits


func shuffle_tapped() -> void:
	engine.set_shuffle(not engine.shuffle())


func row_tapped(p: String) -> void:
	if add_to_queue_mode:
		add_to_queue_mode = false
		engine.queue_next(p)
	else:
		engine.tune(p)
	lists_version += 1


func thumb_tapped(t: Dictionary) -> void:
	if not String(t.programme).is_empty():
		engine.tune(t.programme)


# ---- building ----

func _build() -> void:
	screen = B.box("synxed-screen", self, 0, 0, 390, 844)
	# Nothing is mirrored for right-to-left languages. Every part of the player sits under this one Control, so
	# a game laid out right to left (its window, its locale, or its own UI the player is placed in) gets the player
	# as drawn. Text inside a part still reads in its own direction.
	screen.layout_direction = Control.LAYOUT_DIRECTION_LTR
	# C's dark layer covers the screen; a tap outside the ring closes the wheel.
	scrim = B.round_rect("wheel-scrim", screen, 0, 0, 10, 10, 0, Kit.SCRIM)
	scrim.glass = 3.4 # The design's 6.8, halved; over the game
	scrim_press = Press.new()
	scrim_press.name = "press"
	scrim_press.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim_press.accept = _outside_ring
	scrim_press.tapped.connect(_scrim_tapped)
	scrim.add_child(scrim_press)
	_build_a()
	_build_b()
	_build_c()
	_build_d()
	link = LinkScreen.new(self, screen)
	link.root.visible = false
	link.outside.visible = false
	linked = LinkedScreen.new(self, screen)
	linked.root.visible = false
	linked.outside.visible = false
	about = AboutScreen.new(self, screen)
	about.root.visible = false
	about.outside.visible = false
	layout()


func _build_a() -> void:
	state_a = B.box("state-a", screen, 0, 0, 165, 170)
	var container := B.box("avatar-container", state_a, 0, 0, 165, 170)
	var tap := Press.new()
	tap.name = "tap"
	tap.position = Vector2.ZERO
	tap.size = Vector2(165, 170)
	tap.visual = container
	tap.tapped.connect(tap_a)
	container.add_child(tap)
	a_press = tap
	rings.append(_build_ring("avatar-ring", container, 0, 0))
	# The pills, right-aligned with the ring, hanging 5 below it.
	pill_now = B.box("now-playing-pill", container, 68, 141, 97, 29)
	var now_bg = B.round_rect("bg", pill_now, 0, 0, 97, 29, 100, Kit.PILL_50)
	now_bg.add_rim(RimProfile.PILL)
	now_bg.glass = 2.0 # Pills, frost 4, halved
	pill_song = B.text("text", pill_now, 9, 6, 79, 15, Kit.Weight.MEDIUM, 12, Kit.WHITE)
	pill_by = B.box("powered-by-pill", container, 68, 141, 97, 29)
	var by_bg = B.round_rect("bg", pill_by, 0, 0, 97, 29, 100, Kit.PILL_50)
	by_bg.add_rim(RimProfile.PILL)
	by_bg.glass = 2.0
	pill_logo = B.icon("sponsor-logo", pill_by, 9, 10, 25, 9, "", Kit.WHITE)
	pill_sponsor = B.text("text", pill_by, 40, 7, 48, 15, Kit.Weight.MEDIUM, 12, Kit.WHITE)
	pill_by.visible = false


func _build_b() -> void:
	# The group: ring at 0, 0 and the capsule at 64, 31.
	state_b = B.box("state-b", screen, 0, 0, 596, 186)
	# The player never covers the game: the tap area is the capsule's shape and the ring's circle,
	# not the box round them; a press anywhere else in the box is the game's.
	var tap := Press.new()
	tap.name = "tap"
	tap.size = Vector2(596, 186)
	tap.hit = _on_b_shape
	tap.tapped.connect(tap_b)
	state_b.add_child(tap)
	cap_b = Capsule.new(self, state_b, 64, 31, false)
	cap_b.bg_plain.glass = 1.5 # Straight over the game here (in D it lies on the panel)
	ring_b = _build_ring("avatar-ring", state_b, 0, 0)
	rings.append(ring_b)


func _build_c() -> void:
	# The padded frame's coordinates (1090×941), so every thumb sits where the design has it.
	state_c = B.box("state-c", screen, 0, 0, 1090, 941)
	wheel_ring = B.shape("station-ring", state_c, 262, 188, 566, 566, look.station_ring())
	wheel_ring.set_circle(1)
	wheel_ring.surface = true
	for i in THUMB_SLOTS.size():
		var t := {"programme": "", "image_key": ""}
		t.root = B.box("station-thumb-%d" % i, state_c, THUMB_SLOTS[i].x, THUMB_SLOTS[i].y, 62, 95)
		t.cover = B.circle("station-cover", t.root, -5, 0, 72, _empty_cover())
		t.cover.on_game = true # Straight over the game, under nothing of the player's
		t.label = B.text("label", t.root, -19, 78, 100, 17, Kit.Weight.REGULAR, 13, Kit.TEXT_80, HORIZONTAL_ALIGNMENT_CENTER)
		t.label.on_game = true
		t.press = control(t.root, 62, 95, thumb_tapped.bind(t))
		t.root.visible = false
		thumbs.append(t)
	wheel = Wheel.new(self, state_c, 376, 331)


func _build_d() -> void:
	# The panel's corner is the container's origin; the ring hangs outside it.
	state_d = B.box("state-d", screen, 0, 0, 562, 642)
	panel = B.round_rect("dashboard-panel", state_d, 0, 0, 562, 642, 30, look.panel_fill())
	panel.add_rim(RimProfile.PANEL)
	panel.glass = 1.5 # Plain surfaces, frost 3, halved
	panel.mouse_filter = Control.MOUSE_FILTER_STOP # presses on the panel stay in it
	cap_d = Capsule.new(self, state_d, 15, 12, true)
	_build_lists()
	_build_actions()
	_build_hub_link()
	rings.append(_build_ring("avatar-ring", state_d, -45, -16))


func _build_ring(name_: String, parent: Node, x: float, y: float) -> Dictionary:
	var root := B.box(name_, parent, x, y, 165, 165)
	var image = B.circle("avatar-image", root, 6, 6, 153, Kit.WHITE)
	image.set_image(Kit.MASCOT, Rect2(0, 0, 153, 153))
	var stroke = B.shape("ring", root, 0, 0, 165, 165, look.accent)
	stroke.set_circle(3)
	return {"root": root, "image": image, "stroke": stroke}


func _build_lists() -> void:
	for c in 3:
		var col := {"rows": []}
		B.text(COLUMN_NAMES[c] + "-header", state_d, COLUMN_X[c], 192, 162, 23, Kit.Weight.REGULAR, 18, Kit.TEXT_50).text = Kit.WORDS[COLUMN_NAMES[c]]
		# The Stations and DJs lists fade out towards the bottom right, through a mask.
		var mask := B.box(COLUMN_NAMES[c] + "-list", state_d, COLUMN_X[c], 219, 162, LIST_HEIGHT[c])
		if not FADES[c].is_empty():
			# The gradient is worked out in points, as the design's mask is.
			var tex := _fade_texture(FADES[c][0], FADES[c][1], int(LIST_HEIGHT[c]))
			var m: Control = B.icon("fade", mask, 0, 0, 162, LIST_HEIGHT[c], "", Kit.WHITE)
			m.texture = tex
			m.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
			m.mask = true
			m.set_anchors_preset(Control.PRESET_FULL_RECT)
			col.fade = m
			col.holder = m
		else:
			col.holder = mask
		var scroll := ScrollContainer.new()
		scroll.layout_direction = Control.LAYOUT_DIRECTION_LTR # its scroll bar side and offsets never mirrored
		scroll.name = "scroll"
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
		# The active row's rim and soft edge reach a point past each side.
		scroll.offset_left = -1
		scroll.offset_right = 1
		col.holder.add_child(scroll)
		var content := Control.new()
		content.layout_direction = Control.LAYOUT_DIRECTION_LTR
		content.name = "content"
		content.mouse_filter = Control.MOUSE_FILTER_PASS
		content.custom_minimum_size = Vector2(164, LIST_HEIGHT[c])
		scroll.add_child(content)
		col.mask = mask
		col.scroll = scroll
		col.content = content
		columns.append(col)


static func _fade_texture(from: Vector2, to: Vector2, h: int) -> ImageTexture:
	var img := Image.create(162, h, false, Image.FORMAT_LA8)
	var dir := to - from
	var len2 := maxf(1e-5, dir.length_squared())
	for y in h:
		for x in 162:
			var t := clampf((Vector2(x + 0.5, y + 0.5) - from).dot(dir) / len2, 0, 1)
			img.set_pixel(x, y, Color(1, 1, 1, 1 - t))
	return ImageTexture.create_from_image(img)


func _build_actions() -> void:
	actions_bar = B.box("actions-bar", state_d, 0, 565, 562, 65)
	var r := _action_button("shuffle", 0, "icon-shuffle", Kit.WORDS.shuffle, shuffle_tapped)
	shuffle_icon = r[0]
	shuffle_text = r[1]
	shuffle_press = r[2]
	r = _action_button("add-to-queue", 194.667, "icon-list-plus", Kit.WORDS.add_to_queue, add_to_queue_tapped)
	queue_icon = r[0]
	queue_text = r[1]
	queue_press = r[2]
	r = _action_button("share", 389.333, "icon-share-2", Kit.WORDS.share, share_tapped)
	share_press = r[2]


## "Link to Synxed Hub", centred under the actions bar, in the style of 4.6's footer link
## (Onest Regular 13, #8E8E93, underlined), with a 44-point target. Never in kids mode.
## Once linked it reads "Linked to Synxed Hub", with Lucide's check (14, #8E8E93) before it.
func _build_hub_link() -> void:
	hub_row = B.box("hub-link", state_d, 0, HUB_TOP, 562, 17)
	var tw := Kit.width(Kit.WORDS.link_hub, Kit.font(Kit.Weight.REGULAR), 13)
	hub_box = B.box("link", hub_row, (562 - tw) / 2, 0, tw, 17)
	hub_check = B.icon("check", hub_box, 0, (17 - HUB_CHECK) / 2, HUB_CHECK, HUB_CHECK, "icon-check", Kit.SECONDARY)
	hub_check.visible = false
	hub_text = B.text("label", hub_box, 0, 0, tw, 17, Kit.Weight.REGULAR, 13, Kit.SECONDARY)
	hub_text.text = Kit.WORDS.link_hub
	hub_text.underline = true
	hub_press = control(hub_box, tw, 17, link_tapped)
	# The link and Add to Queue are 41 apart, so they share the line halfway between them.
	neighbours([queue_press, hub_press])


## The row's words follow what the radio last said: linked, or not (and not when it didn't say).
func _render_hub_row() -> void:
	var on: bool = engine != null and engine.hub_linked()
	if on == hub_linked_shown:
		return
	hub_linked_shown = on
	var words: String = Kit.WORDS.linked_hub if on else Kit.WORDS.link_hub
	var tw := Kit.width(words, Kit.font(Kit.Weight.REGULAR), 13)
	var lead := HUB_CHECK + HUB_CHECK_GAP if on else 0.0
	hub_text.text = words
	B.place(hub_text, lead, 0, tw, 17)
	hub_check.visible = on
	hub_box.position.x = (562 - lead - tw) / 2
	hub_box.size.x = lead + tw
	hub_press.set_meta("base", Vector2(lead + tw, 17))
	# Its touch area again, shared with Add to Queue and ending at the panel's edge.
	_resize_presses()


func _action_button(name_: String, x: float, icon_name: String, label: String, cb: Callable) -> Array:
	# Icon 21×21, gap 6, label; centred in a 172.667×21 button.
	var root := B.box(name_, actions_bar, x, 22, 172.667, 21)
	var t = B.text("label", root, 0, 3, 100, 15, Kit.Weight.MEDIUM, 12, Kit.WHITE)
	t.text = label
	var tw: float = t.text_width(label)
	var start := (172.667 - (21 + 6 + tw)) / 2
	var i = B.icon("icon", root, start, 0, 21, 21, icon_name, Kit.WHITE)
	B.place(t, start + 27, 3, tw, 15)
	var p = control(root, 172.667, 21, cb)
	return [i, t, p]


## A control's press area, over what it draws.
func control(root: Control, w: float, h: float, cb: Callable):
	var p := Press.new()
	p.name = "press"
	p.visual = root
	p.set_meta("base", Vector2(w, h))
	p.tapped.connect(cb)
	root.add_child(p)
	_presses.append(p)
	_size_press(p)
	return p


## Every pair of a capsule's or the wheel's controls is split at the halfway line where
## their centres are closer than 44 points.
func neighbours(group: Array) -> void:
	_neighbour_groups.append(group)
	_split_neighbours()


func _min_hit() -> float:
	return 44.0 / maxf(0.01, draw_scale)


func size_press(p) -> void:
	_size_press(p)


func _size_press(p) -> void:
	var base: Vector2 = p.get_meta("base")
	var root: Control = p.get_parent()
	var m := _min_hit()
	var s := Vector2(maxf(base.x, m), maxf(base.y, m))
	p.size = s
	p.position = root.size / 2 - s / 2


func _split_neighbours() -> void:
	var m := _min_hit()
	for group in _neighbour_groups:
		for i in group.size():
			for j in range(i + 1, group.size()):
				var a: Control = group[i]
				var b: Control = group[j]
				if not is_instance_valid(a) or not is_instance_valid(b):
					continue
				var ra: Control = a.get_parent()
				var rb: Control = b.get_parent()
				# A control not drawn (Shop now with no link, a pill not offered) takes no room from its neighbours.
				if not ra.visible or not rb.visible:
					continue
				# B's centre in A's units; nothing is scaled between two controls of one capsule or wheel.
				var ca: Vector2 = ra.get_global_transform() * (ra.size / 2)
				var cb: Vector2 = rb.get_global_transform() * (rb.size / 2)
				var delta := (cb - ca) / ra.get_global_transform().get_scale().x
				if delta.length() >= m:
					continue
				var axis := 0 if absf(delta.x) >= absf(delta.y) else 1
				_clip(a, axis, delta[axis] / 2)
				_clip(b, axis, -delta[axis] / 2)
	# The Hub link's touch area ends at the panel's edge; below it is the game's.
	if hub_press != null and is_instance_valid(hub_press):
		_clip(hub_press, 1, PANEL_HEIGHT + HUB_ROOM - HUB_TOP - 17.0 / 2)


## Cuts a press area at a line through its control's centre plus `line`, on the line's side.
static func _clip(p: Control, axis: int, line: float) -> void:
	var root: Control = p.get_parent()
	var centre: float = root.size[axis] / 2
	var lo: float = p.position[axis] - centre
	var hi: float = lo + p.size[axis]
	if line > 0:
		hi = minf(hi, line)
	else:
		lo = maxf(lo, line)
	var pos := p.position
	pos[axis] = centre + lo
	p.position = pos
	var sz := p.size
	sz[axis] = maxf(0, hi - lo)
	p.size = sz


## A control moved inside its capsule (the ad footer laid out for an ad): every press sized and split again.
func presses_moved() -> void:
	_resize_presses()


func _resize_presses() -> void:
	_presses = _presses.filter(func(p): return is_instance_valid(p))
	for p in _presses:
		_size_press(p)
	_split_neighbours()


# ---- the dashboard ----

func _update_dashboard() -> void:
	var active: String = engine.active()
	var playing: String = engine.playing_from() if String(engine.pending).is_empty() else ""
	if _rendered_lists != lists_version or active != _rendered_active or playing != _rendered_playing:
		_render_lists(active, playing)
	var shuffle: bool = engine.shuffle()
	var kids: bool = engine.kids_mode()
	# A switch spends one of the hour's skips: with none left Shuffle is drawn at 20% and does nothing, as skip.
	var can_shuffle: bool = engine.can_shuffle()
	if not _actions_init or can_shuffle != _shuffle_live:
		_shuffle_live = can_shuffle
		shuffle_press.set_rest(1.0 if can_shuffle else 0.2, can_shuffle)
	if not _actions_init or shuffle != _shuffle_shown:
		_shuffle_shown = shuffle
		# While Shuffle is on, its icon and label are in the accent colour.
		var c: Color = look.accent if shuffle else Kit.WHITE
		shuffle_icon.color = c
		shuffle_text.color = c
	if not _actions_init or add_to_queue_mode != _queue_shown:
		_queue_shown = add_to_queue_mode
		# While Add to Queue waits for a row, it is in the accent colour.
		var c: Color = look.accent if add_to_queue_mode else Kit.WHITE
		queue_icon.color = c
		queue_text.color = c
	var can_share: bool = engine.share_available()
	if not _actions_init or can_share != _share_shown:
		_share_shown = can_share
		# With nothing to share (a kids-mode game, an ad, a song with no share link) Share is drawn at
		# 20% and does nothing.
		share_press.set_rest(1.0 if can_share else 0.2, can_share)
	if not _actions_init or kids != _kids_shown:
		_kids_shown = kids
		# No link in a kids-mode game, and the panel keeps its drawn 642.
		B.show(hub_row, not kids)
		_layout_dirty = true
	_actions_init = true


func _render_lists(active: String, playing: String) -> void:
	_rendered_lists = lists_version
	_rendered_active = active
	_rendered_playing = playing
	var rows := []
	for s in engine.stations:
		var p := Programme.station(s.id)
		rows.append([s.name, s.genre, s.get("cover"), CoverLoader.station_key(s.id), p, p == active or p == playing])
	_rebuild(0, rows, _station_row)
	rows = []
	for s in engine.playlists:
		var p := Programme.playlist(s.id)
		var sub: String = Kit.WORDS.one_track if int(s.track_count) == 1 else str(int(s.track_count)) + Kit.WORDS.tracks
		rows.append([s.name, sub, s.get("cover"), CoverLoader.playlist_key(s.id), p, p == active or p == playing])
	_rebuild(1, rows, _playlist_row)
	rows = []
	for s in engine.shows:
		var p := Programme.show(s.id)
		rows.append([s.name, s.genre_line, s.get("cover"), CoverLoader.show_key(s.id), p, p == active or p == playing])
	_rebuild(2, rows, _dj_row)


func _rebuild(c: int, rows: Array, make: Callable) -> void:
	var col: Dictionary = columns[c]
	for r in col.rows:
		r.queue_free()
		r.get_parent().remove_child(r)
	col.rows.clear()
	var y := 0.0
	for r in rows:
		var made: Array = make.call(col, r)
		var row: Control = made[0]
		row.name = "%s-%d" % [row.name, col.rows.size()]
		row.position = Vector2(1, y)
		col.rows.append(row)
		y += made[1] + 6
	col.content.custom_minimum_size = Vector2(164, maxf(col.mask.size.y, y))


func _active_background(root: Control, h: float, r: float) -> void:
	B.round_rect("bg", root, 0, 0, 162, h, r, Kit.ROW_ACTIVE).add_rim(RimProfile.ACTIVE_ROW)


static func _row_content_top(content: float) -> float:
	return 6 + (72 - 6 - (content + 12)) / 2


func _station_row(col: Dictionary, r: Array) -> Array:
	var active: bool = r[5]
	var h := 60.0 if active else 72.0
	var root := B.box("station-row-active" if active else "station-row", col.content, 0, 0, 162, h)
	if active:
		_active_background(root, 60, 30)
	var top := 6.0 if active else _row_content_top(48)
	var img = B.circle("cover", root, 6, top, 48, _empty_cover())
	_row_texts(root, 66, top + 6, 90, r[0], r[1], 15, 19, active)
	if not active:
		_divider(root, 150, top + 48 + 12)
	control(root, 162, h, row_tapped.bind(r[4]))
	_load_row_cover(img, r[3], r[2], 48)
	return [root, h]


func _playlist_row(col: Dictionary, r: Array) -> Array:
	var active: bool = r[5]
	var h := 65.0 if active else 72.0
	var root := B.box("playlist-row-active" if active else "playlist-row", col.content, 0, 0, 162, h)
	if active:
		_active_background(root, 65, 18)
	var top := 6.0 if active else _row_content_top(53)
	var img = B.round_rect("cover", root, 6, top, 53, 53, 12, _empty_cover())
	_row_texts(root, 68, top + 9, 88, r[0], r[1], 14, 18, active)
	if not active:
		_divider(root, 150, top + 53 + 12)
	control(root, 162, h, row_tapped.bind(r[4]))
	_load_row_cover(img, r[3], r[2], 53)
	return [root, h]


func _dj_row(col: Dictionary, r: Array) -> Array:
	# No live shows; every DJ row is drawn like the plain dj-row.
	var active: bool = r[5]
	var h := 60.0 if active else 72.0
	var root := B.box("dj-row-active" if active else "dj-row", col.content, 0, 0, 162, h)
	if active:
		_active_background(root, 60, 30)
	var top := 6.0 if active else _row_content_top(48)
	var img = B.circle("cover", root, 6, top, 48, _empty_cover())
	_row_texts(root, 60, top + 6, 96, r[0], r[1], 15, 19, active)
	if not active:
		_divider(root, 150, top + 48 + 12)
	control(root, 162, h, row_tapped.bind(r[4]))
	_load_row_cover(img, r[3], r[2], 48)
	return [root, h]


func _row_texts(root: Control, x: float, y: float, w: float, name_: String, sub: String, size_: int, line_h: float, active: bool) -> void:
	# Inactive rows are drawn at layer opacity 0.8 (text-80).
	var n = B.text("name", root, x, y, w, line_h, Kit.Weight.MEDIUM, size_, Kit.WHITE if active else Kit.TEXT_80)
	n.set_fitted(name_, w)
	var s = B.text("subtitle", root, x, y + line_h + 2, w, 15, Kit.Weight.REGULAR, 12, Kit.SECONDARY)
	s.set_fitted(sub, w)


static func _divider(root: Control, w: float, y: float) -> void:
	# A 1-wide line, white at 25%, centred on y, on whole screen pixels.
	var d := Hairline.new()
	d.name = "divider"
	d.position = Vector2(6, y - 0.5)
	d.size = Vector2(w, 1)
	d.color = Kit.DIVIDER
	root.add_child(d)


# ---- the wheel ----

func _update_wheel() -> void:
	var active: String = engine.programme
	if _rendered_thumbs == lists_version and active == _thumbs_active:
		return
	_rendered_thumbs = lists_version
	_thumbs_active = active
	# The current station at the top, then the rest in the session's order, clockwise.
	var order := []
	for s in engine.stations:
		if Programme.station(s.id) == active:
			order.append(s)
	for s in engine.stations:
		if Programme.station(s.id) != active:
			order.append(s)
	for i in thumbs.size():
		var t: Dictionary = thumbs[i]
		var on := i < order.size()
		B.show(t.root, on)
		if not on:
			continue
		var s: Dictionary = order[i]
		t.programme = Programme.station(s.id)
		t.label.set_fitted(s.name, 100)
		var key := CoverLoader.station_key(s.id)
		if t.image_key != key:
			t.image_key = key
			t.cover.set_image(null, Rect2())
			t.cover.color = _empty_cover()
			_load_row_cover(t.cover, key, s.get("cover"), 72)


# ---- look ----

func _apply_look() -> void:
	if engine == null:
		return
	var sid: String = np.station_id if np != null and not np.is_ad else engine.station_id()
	# A show's sponsor skins the player as a station's does, resolved as the badge is.
	var show: String = String(np.get("show_id", "")) if np != null and not np.is_ad else engine.show_id()
	var sponsor = engine.sponsor_of_item(sid, show)
	var l = Look.new().resolve(engine.settings.get("look"), sponsor.get("skin") if sponsor != null else null)
	if l.key == _look_key:
		return
	var old_avatar: String = look.avatar_url(true)
	_look_key = l.key
	look = l
	_apply_colours()
	if l.avatar_url(true) != old_avatar or _avatar == null:
		_load_avatar()
	_layout_dirty = true


func _apply_colours() -> void:
	for r in rings:
		r.stroke.color = look.accent
	cap_b.set_colours(look)
	cap_d.set_colours(look)
	wheel.set_colours(look)
	# The panel at 80%; the station ring in the accent colour at 20%.
	panel.color = look.panel_fill()
	link.set_colours(look)
	linked.set_colours(look)
	if about != null:
		about.set_colours(look)
	wheel_ring.color = look.station_ring()
	# An empty cover takes the new look's surface. The wheel's thumbs keep their nodes; the rows are drawn again.
	for t in thumbs:
		if t.cover.texture == null:
			t.cover.color = _empty_cover()
	lists_version += 1


# ---- placement ----

## Pixels per point on this device.
static func pixels_per_point() -> float:
	if DisplayServer.get_name() == "headless":
		return 1.0
	var p := 1.0
	if OS.get_name() == "Android":
		var dpi := DisplayServer.screen_get_dpi()
		p = dpi / 160.0 if dpi > 0 else 1.0
	else:
		p = DisplayServer.screen_get_scale()
	return p if p > 0.5 and p < 8.0 else 1.0


func layout() -> void:
	if screen == null:
		return
	if _layout_forced:
		_place(screen_size, _safe)
		return
	var vp := get_viewport()
	var visible_size := vp.get_visible_rect().size if vp != null else Vector2(390, 844)
	var p := pixels_per_point()
	var win := Vector2(DisplayServer.window_get_size()) if DisplayServer.get_name() != "headless" else visible_size
	if win.x <= 0 or win.y <= 0:
		win = visible_size
	# The layer works in points: one point is p pixels, and a pixel is visible/window units.
	var units_per_point := p * visible_size.x / win.x
	var was := transform.get_scale().x
	transform = Transform2D(0, Vector2(units_per_point, units_per_point), 0, Vector2.ZERO)
	# Text is rasterised at the size it reaches the screen; a new scale redraws it.
	if not is_equal_approx(was, units_per_point):
		_redraw_all(screen)
	var size_points := win / p
	var safe := Rect2(Vector2.ZERO, size_points)
	if DisplayServer.get_name() != "headless" and OS.has_feature("mobile"):
		var sa := DisplayServer.get_display_safe_area()
		var wp := DisplayServer.window_get_position()
		if sa.size.x > 0:
			safe = Rect2(Vector2(sa.position - wp) / p, Vector2(sa.size) / p).intersection(safe)
	_place(size_points, safe)


## Tests: the screen size and safe area in points, as on a device.
func _layout_for_tests(size_points: Vector2, safe_points: Rect2) -> void:
	_layout_forced = true
	transform = Transform2D.IDENTITY
	_place(size_points, safe_points)


## The game's own UI scale: the root window's content scale factor (1 when the game sets none).
func ui_scale() -> float:
	var root: Window = get_tree().root if is_inside_tree() else null
	var f: float = root.content_scale_factor if root != null else 1.0
	return f if f >= 0.25 and f <= 8.0 else 1.0


## The player's scale on a screen of [size] points with [safe] its safe area:
## - 55% when the shorter side is under 600, else master size, grown by the game's own UI scale;
## - smaller by the screen's width over what state B needs (375 or 682), where it's narrower;
## - smaller still where the open state the player uses wouldn't fit the screen's height inside its safe area: the
##   wheel, or the dashboard at its floor (its full height less 300).
## The smallest of the three holds in every state, so nothing jumps as the player opens.
func scale_for(size: Vector2, safe := Rect2()) -> float:
	var phone := minf(size.x, size.y) < MOBILE_BELOW_POINTS
	var base := MOBILE_SCALE if phone else 1.0
	var need := NARROW_PHONE if phone else NARROW_MASTER
	var grown := base * ui_scale()
	if size.x <= 0 or size.y <= 0:
		return grown
	if safe.size == Vector2.ZERO:
		safe = Rect2(Vector2.ZERO, size)
	var narrow := base * size.x / need
	var l := safe.position.x
	var r := size.x - safe.end.x
	var t := safe.position.y
	var b := size.y - safe.end.y
	var land := size.x > size.y
	var tall: float
	if opens_wheel(land):
		tall = minf((size.y / 2 - maxf(t, b) - EDGE) / WHEEL_REACH, (size.x / 2 - maxf(l, r) - EDGE) / WHEEL_REACH_X)
	else:
		var shortest := panel_full() - PANEL_CUT_MAX
		var margin := DASH_TOP_LANDSCAPE if land else DASH_TOP_PORTRAIT
		# Under its top margin; or, where the safe area's top binds, 8 below it with the ring's 16 above the panel.
		tall = minf((size.y - b - EDGE) / (margin / MOBILE_SCALE + shortest), (size.y - t - b - 2 * EDGE) / (shortest + 16))
	return maxf(minf(grown, minf(narrow, tall)), 0.01)


## The panel's drawn height: 642, and 24 taller with the Hub link (none in a kids-mode game).
func panel_full() -> float:
	var kids: bool = engine != null and engine.kids_mode()
	return PANEL_HEIGHT if kids else PANEL_HEIGHT + HUB_ROOM


func _place(size: Vector2, safe: Rect2) -> void:
	_layout_dirty = false
	screen_size = size
	_safe = safe
	landscape = size.x > size.y
	# An open wheel that is no longer the open state (the screen turned to portrait, a ninth station, or the look
	# dropped the wheel) becomes the dashboard, so it's never drawn at the dashboard's size and cut off.
	if model.state == StateModel.View.C and not opens_wheel(landscape):
		model.open_menu(false)
		lists_version += 1
	# The same for the wheel that state G (opened from it) closes back to.
	if model.state == StateModel.View.G and model.g_return == StateModel.View.C and not opens_wheel(landscape):
		model.g_return = StateModel.View.D
		lists_version += 1
	var old_scale := draw_scale
	draw_scale = scale_for(size, safe)
	var k := draw_scale / MOBILE_SCALE # the margins are given at 55%; at master size divided by 0.55
	B.place(screen, 0, 0, size.x, size.y)
	# Never inside a notch, a rounded corner or the home indicator.
	var inset_l := safe.position.x + 8
	var inset_r := size.x - safe.end.x + 8
	var inset_t := safe.position.y + 8
	var inset_b := size.y - safe.end.y + 8
	var c := corner_now()
	var right := c.ends_with("right")
	var bottom := c.begins_with("bottom")
	var mx := ANCHOR_X * k
	var my := (ANCHOR_TOP_LANDSCAPE if landscape else ANCHOR_BOTTOM_PORTRAIT) * k
	var s := draw_scale
	# State A: the ring and pill, 165×170, in the corner.
	var aw := 165 * s
	var ah := 170 * s
	var ax := size.x - maxf(mx, inset_r) - aw if right else maxf(mx, inset_l)
	var ay := size.y - maxf(my, inset_b) - ah if bottom else maxf(my, inset_t)
	_put(state_a, ax, ay, s)
	# State B: the ring never moves. The capsule grows out to its right, or, in a right-hand
	# corner, to its left with its outline mirrored.
	_mirror_b(right)
	_put(state_b, ax - RING_IN_MIRRORED_B * s if right else ax, ay, s)
	# State D: the panel's place; the ring hangs 45, 16 outside it.
	var dl := (DASH_LEFT_LANDSCAPE if landscape else DASH_LEFT_PORTRAIT) * k
	var dt := (DASH_TOP_LANDSCAPE if landscape else DASH_TOP_PORTRAIT) * k
	var dx := maxf(dl, inset_l + 45 * s)
	var dy := maxf(dt, inset_t + 16 * s)
	# Where the panel would reach into the bottom safe area it is made shorter; it is not moved.
	var room := (size.y - inset_b - dy) / s
	var kids: bool = engine != null and engine.kids_mode()
	B.show(hub_row, not kids)
	var full := panel_full()
	# Never shorter than its floor: the player's scale already fits the floor (above), so the panel doesn't overflow.
	_set_panel_height(clampf(room, full - PANEL_CUT_MAX, full), full)
	_put(state_d, dx, dy, s)
	# State G: portrait, centred both ways; landscape, 48.3 from the left (at 55%) and centred
	# top to bottom. A tap outside it closes it.
	# The player's scale, or less where the modal would be taller than the room between the safe
	# area's 8-point gaps (the phone's panel on a short landscape screen): it is drawn whole. It is
	# centred on the screen, so the larger of the two insets binds on both sides; in portrait it is
	# centred at the size it is drawn.
	var room2 := maxf(0.0, size.y - 2.0 * maxf(inset_t, inset_b))
	var gs := minf(s, room2 / link.height)
	_put(link.root, _modal_x(size, landscape, k, inset_l, gs), (size.y - link.height * gs) / 2, gs)
	B.place(link.outside, 0, 0, size.x, size.y)
	# The linked screen: the same place and scale rule, at its own height.
	var ls := minf(s, room2 / linked.height)
	_put(linked.root, _modal_x(size, landscape, k, inset_l, ls), (size.y - linked.height * ls) / 2, ls)
	B.place(linked.outside, 0, 0, size.x, size.y)
	# "About this ad": the same place, always at the player's scale; where it's taller than the room it's cut to
	# the room and scrolls, so its choices never shrink under 44 points.
	_about_scale = s
	_about_x = _modal_x(size, landscape, k, inset_l, s)
	about.set_room(room2 / s, _min_hit())
	B.place(about.outside, 0, 0, size.x, size.y)
	about_resized()
	# State C: the ring's centre is the screen's centre, over the dark layer.
	B.place(scrim, 0, 0, size.x, size.y)
	_put(state_c, size.x / 2 - 545 * s, size.y / 2 - 471 * s, s)
	if ring != null:
		ring.place(size, safe)
	if not is_equal_approx(old_scale, draw_scale):
		_resize_presses()
		_redraw_all(screen)


func _redraw_all(n: Node) -> void:
	if n is CanvasItem:
		n.queue_redraw()
	if n.has_method("refresh_passes"):
		n.refresh_passes()
	for child in n.get_children():
		_redraw_all(child)


func _mirror_b(on: bool) -> void:
	if _mirrored_b == on:
		return
	_mirrored_b = on
	cap_b.set_mirrored(on)
	cap_b.root.position = Vector2(0 if on else 64, 31)
	ring_b.root.position = Vector2(RING_IN_MIRRORED_B if on else 0.0, 0)
	_split_neighbours()


## The panel at its full height (666 with the Hub link, 642 without), or shorter: the
## actions bar and the link move up with its bottom edge and each list loses the same height.
func _set_panel_height(h: float, full := PANEL_HEIGHT + HUB_ROOM) -> void:
	if is_equal_approx(h, _panel_height) and is_equal_approx(full, _panel_full):
		return
	_panel_height = h
	_panel_full = full
	var cut := full - h
	panel.size = Vector2(562, h)
	state_d.size = Vector2(562, h)
	actions_bar.position = Vector2(0, 565 - cut)
	hub_row.position = Vector2(0, HUB_TOP - cut)
	for c in columns.size():
		var lh := maxf(0, LIST_HEIGHT[c] - cut)
		columns[c].mask.size = Vector2(162, lh)


static func _put(c: Control, x: float, y: float, s: float) -> void:
	c.position = Vector2(x, y)
	c.scale = Vector2(s, s)


## Where state G's modal starts across: landscape, 48.3 from the left (at 55%) or the safe area's
## left; portrait, centred at the scale it is drawn.
static func _modal_x(size: Vector2, landscape: bool, k: float, inset_l: float, at: float) -> float:
	return maxf(MODAL_LEFT_LANDSCAPE * k, inset_l) if landscape else (size.x - LinkScreen.WIDTH * at) / 2


func corner_now() -> String:
	match corner:
		Placement.TOP_LEFT:
			return "top_left"
		Placement.TOP_RIGHT:
			return "top_right"
		Placement.BOTTOM_LEFT:
			return "bottom_left"
		Placement.BOTTOM_RIGHT:
			return "bottom_right"
	return look.corner_landscape if landscape else look.corner_portrait


# ---- images ----

func _load_avatar() -> void:
	# The ring is the avatar's large place, so its large image.
	var url: String = look.avatar_url(true)
	_set_avatar(null)
	if url.is_empty():
		return
	if not covers.get_url(url, func(tex): _on_avatar(url, tex)):
		_avatar_retry = true


func _on_avatar(url: String, tex: Texture2D) -> void:
	if look.avatar_url(true) != url or tex == null:
		return
	_avatar = tex
	_set_avatar(tex)


func _set_avatar(tex: Texture2D) -> void:
	var t: Texture2D = tex if tex != null else Kit.MASCOT
	for r in rings:
		r.image.set_image(t, _cover_rect(t, 153, 153))


static func _cover_rect(t: Texture2D, w: float, h: float) -> Rect2:
	if t == null or t.get_width() <= 0 or t.get_height() <= 0:
		return Rect2(0, 0, w, h)
	var s := maxf(w / t.get_width(), h / t.get_height())
	var iw := t.get_width() * s
	var ih := t.get_height() * s
	return Rect2((w - iw) / 2, (h - ih) / 2, iw, ih)


func _load_cover(info: Dictionary) -> void:
	# Keyed on the item, so each track of a mix gets its own cover.
	var key := "" if info.ad or String(info.item_key).is_empty() or info.cover == null else CoverLoader.song_key(info.item_key)
	_cover_for = key
	if key.is_empty() or not _large.has(key):
		_set_art(null)
	else:
		_set_art(_large[key])
		return
	if key.is_empty():
		return
	if not covers.get_cover(key, info.cover, true, func(tex): _on_cover(key, tex)):
		_cover_retry_at = now() + 3


func _on_cover(key: String, tex: Texture2D) -> void:
	if tex == null:
		return
	_large[key] = tex
	_large_order.erase(key)
	_large_order.append(key)
	while _large_order.size() > 4:
		var k: String = _large_order.pop_front()
		if k == _cover_for:
			_large_order.append(k)
			break
		_large.erase(k)
	if key == _cover_for:
		_set_art(tex)


func _set_art(tex: Texture2D) -> void:
	cap_b.set_art(tex)
	cap_d.set_art(tex)
	wheel.set_art(tex)


## A row's or a wheel thumb's cover (no longer the button grey), before its image
## draws, when it has none, and when it fails to load: an empty shape in the look's surface colour at the capsule's 60%,
## at the cover's own size and radius. No icon or mascot, and nothing moves.
func _empty_cover() -> Color:
	return look.capsule_fill()


func _load_row_cover(img, key: String, cover, size_: float) -> void:
	if cover == null:
		# The cover's own shape (a playlist's rounded square stays one), in the surface colour.
		img.set_image(null, Rect2())
		img.color = _empty_cover()
		return
	if _small.has(key):
		img.color = Kit.WHITE
		img.set_image(_small[key], _cover_rect(_small[key], size_, size_))
		return
	if _small.size() >= MAX_SMALL_IMAGES:
		_small.clear()
		lists_version += 1
		_rendered_thumbs = -2
	var asked: bool = covers.get_cover(key, cover, false, func(tex):
		if tex == null or not is_instance_valid(img):
			return
		_small[key] = tex
		img.color = Kit.WHITE
		img.set_image(tex, _cover_rect(tex, size_, size_)))
	if not asked:
		_rows_retry = true


func _load_sponsor_logo(info: Dictionary) -> void:
	var url: String = "" if info.ad else info.sponsor_logo_url
	if url == _sponsor_logo_url:
		_apply_sponsor_logo()
		return
	_sponsor_logo_url = url
	_sponsor_logo = null
	_apply_sponsor_logo()
	if url.is_empty():
		return
	var asked: bool = covers.get_url(url, func(tex):
		if _sponsor_logo_url != url:
			return
		_sponsor_logo = tex
		_apply_sponsor_logo())
	if not asked:
		_sponsor_logo_url = ""
		_logo_retry = true


func _apply_sponsor_logo() -> void:
	cap_b.set_sponsor_logo(_sponsor_logo)
	cap_d.set_sponsor_logo(_sponsor_logo)
	wheel.set_sponsor_logo(_sponsor_logo)
	pill_logo.texture = _sponsor_logo
	B.show(pill_logo, _sponsor_logo != null)
	_layout_pill_by()


## The next song's cover is fetched while the song before
## plays, so it is ready when its song is drawn and the plain capsule never flashes in between.
var _next_cover_for := ""


func _prefetch_next_cover() -> void:
	var nxt = engine.next_item
	if nxt == null or nxt.kind != PlayItem.Kind.SONG or nxt.song.get("cover") == null:
		return
	var key := CoverLoader.song_key(PlayItem.key_of(nxt.song))
	if key == _next_cover_for or _large.has(key) or not engine.may_download():
		return
	if covers.get_cover(key, nxt.song.cover, true, func(tex): _on_cover(key, tex)):
		_next_cover_for = key


func _retry_images(t: float) -> void:
	_prefetch_next_cover()
	if t >= _cover_retry_at:
		_cover_retry_at = INF
		if not _cover_for.is_empty() and not _large.has(_cover_for) and np != null and not np.is_ad and np.cover != null:
			var key := _cover_for
			if not covers.get_cover(key, np.cover, true, func(tex): _on_cover(key, tex)):
				_cover_retry_at = t + 3
	if (_avatar_retry or _logo_retry or _rows_retry) and t >= _images_retry_at and engine.may_download():
		_images_retry_at = t + 3
		if _avatar_retry:
			_avatar_retry = false
			_load_avatar()
		if _logo_retry and np != null:
			_logo_retry = false
			_load_sponsor_logo(item_info())
		if _rows_retry:
			_rows_retry = false
			lists_version += 1
			_rendered_thumbs = -2


# ---- tests ----

func _find(path: String) -> Node:
	return screen.get_node_or_null(path)


## Tests: presses a control by its path under the screen, as a finger would.
func _press(path: String) -> bool:
	var n := _find(path)
	if n == null:
		return false
	var p := n.get_node_or_null("press")
	if p == null:
		p = n.get_node_or_null("tap")
	return p != null and p._press_for_tests()


func _enter_tree() -> void:
	var s := get_node_or_null("/root/Synxed")
	if s != null and s.has_method("_register_player"):
		s._register_player(self)


func _exit_tree_unregister() -> void:
	var s := get_node_or_null("/root/Synxed")
	if s != null and s.has_method("_unregister_player"):
		s._unregister_player(self)
