## While the ring is open its keys and buttons are the player's (see the ring's handle()).
## Escape, a controller's B and Android's Back close the dashboard, the wheel or the Hub code screen, and
## the game doesn't receive that press. This node keeps itself the last child of the root, so it
## sees input before the game's own nodes. The player acts on a press once, when it starts; the
## press that closes the player is the player's to its end (its repeats and release are taken
## too); a press that began before the player opened is the game's to its end.
extends Node

## Every input event, for the idle check.
signal input_seen(event: InputEvent)

const RING_KEYS := [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN, KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]
const STICK := [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y]
## How far the stick is moved before it counts as held.
const STICK_HELD := 0.2
const RING_BUTTONS := [JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_A]

var player_ref: Callable
## Keys and buttons the player took, until they are released: "k<keycode>" "j<device>:<button>" or "s<device>:<axis>".
var _taken := {}
## Keys and buttons held when the player opened: the game's to their end.
var _game_held := {}
## Left sticks the game has heard go out.
var _game_sticks := {}
var _was_open := false
var _quit_on_go_back_saved := true
var _go_back_changed := false


func _init() -> void:
	name = "SynxedBackKey"
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	get_tree().node_added.connect(_on_node_added)
	Input.joy_connection_changed.connect(_on_joy_changed)


func _on_node_added(n: Node) -> void:
	if n.get_parent() == get_tree().root and n != self:
		_keep_last.call_deferred()


func _keep_last() -> void:
	var root := get_tree().root
	if get_parent() == root and get_index() != root.get_child_count() - 1:
		root.move_child(self, -1)


func _player():
	return player_ref.call() if player_ref.is_valid() else null


func _process(_delta: float) -> void:
	var p = _player()
	var open: bool = p != null and p.is_open()
	if open and not _was_open:
		_game_held = _held_now()
		for id in _taken: # pressed since the ring opened: the player's
			_game_held.erase(id)
	elif not open:
		_game_held.clear()
	_was_open = open
	# Android's Back quits a game by default: not while the player is open.
	var tree := get_tree()
	if open and not _go_back_changed:
		_quit_on_go_back_saved = tree.quit_on_go_back
		tree.quit_on_go_back = false
		_go_back_changed = true
	elif not open and _go_back_changed:
		tree.quit_on_go_back = _quit_on_go_back_saved
		_go_back_changed = false


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		var p = _player()
		if p != null and p.is_open():
			p.close_by_back()


static func _id(event: InputEvent) -> String:
	if event is InputEventKey:
		return "k%d" % event.physical_keycode if event.physical_keycode != 0 else "k%d" % event.keycode
	if event is InputEventJoypadButton:
		return "j%d:%d" % [event.device, event.button_index]
	return ""


static func is_back(event: InputEvent) -> bool:
	if event is InputEventKey:
		return event.keycode == KEY_ESCAPE or event.physical_keycode == KEY_ESCAPE or event.keycode == KEY_BACK
	if event is InputEventJoypadButton:
		return event.button_index == JOY_BUTTON_B
	return false


func _held_now() -> Dictionary:
	var held := {}
	if Input.is_physical_key_pressed(KEY_ESCAPE) or Input.is_key_pressed(KEY_ESCAPE):
		held["k%d" % KEY_ESCAPE] = true
	for device in Input.get_connected_joypads():
		if Input.is_joy_button_pressed(device, JOY_BUTTON_B):
			held["j%d:%d" % [device, JOY_BUTTON_B]] = true
		for b in RING_BUTTONS:
			if Input.is_joy_button_pressed(device, b):
				held["j%d:%d" % [device, b]] = true
	for k in RING_KEYS:
		if Input.is_physical_key_pressed(k):
			held["k%d" % k] = true
	return held


func _input(event: InputEvent) -> void:
	if event is InputEventKey or event is InputEventMouseButton or event is InputEventScreenTouch \
			or event is InputEventScreenDrag or event is InputEventJoypadButton or event is InputEventMouseMotion \
			or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.2):
		input_seen.emit(event)
	if handle(event):
		get_viewport().set_input_as_handled()


## True when the press is the player's: the game must not receive it.
func handle(event: InputEvent) -> bool:
	if event is InputEventJoypadMotion:
		return _stick(event)
	var id := _id(event)
	if id.is_empty():
		return false
	var down: bool = event.is_pressed()
	var echo: bool = event is InputEventKey and event.is_echo()
	# The rest of a press the player took: its repeats and its release.
	if _taken.has(id):
		if not down:
			_taken.erase(id)
		return true
	# A press that began before the player opened is the game's to its end.
	if _game_held.has(id):
		if not down:
			_game_held.erase(id)
		return false
	if not down or echo:
		return false
	var p = _player()
	if not is_back(event):
		if p != null and p.ring_input(event):
			_taken[id] = true
			return true
		return false
	if p != null and p.close_by_back():
		_taken[id] = true
		return true
	return false


## The left stick's moves are the open ring's, which reads the stick itself: the game's nodes and its focus don't get them.
## A stick the game heard go out is the game's until it is back, whatever opens meanwhile.
func _stick(event: InputEventJoypadMotion) -> bool:
	if not event.axis in STICK:
		return false
	var id := "s%d:%d" % [event.device, event.axis]
	var away := absf(event.axis_value) > STICK_HELD
	var p = _player()
	var ring: bool = p != null and p.ring_open()
	if _taken.has(id):
		if not away:
			_taken.erase(id)
		return ring or away
	if _game_sticks.has(id):
		if not away:
			_game_sticks.erase(id)
			if ring:
				event.axis_value = 0.0 # the last the game hears of it: all the way back
		return false
	if away:
		(_taken if ring else _game_sticks)[id] = true
	return ring


func _on_joy_changed(device: int, _connected: bool) -> void:
	for held in [_taken, _game_sticks]:
		for id in held.keys():
			if id.begins_with("s%d:" % device) or id.begins_with("j%d:" % device):
				held.erase(id)


## Tests: the keys held as the player opens.
func _game_held_for_tests(ids: Array) -> void:
	for i in ids:
		_game_held[i] = true
