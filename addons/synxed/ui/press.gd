## Where a control takes presses: at least 44×44 points round its centre without drawing
## anything bigger, cut at the halfway line where a neighbour's centre is closer than 44
## points. A pressed control is drawn at 70% opacity. It acts on a release over it.
extends Control

signal tapped

## What is drawn at 70% while pressed, and at its rest opacity otherwise.
var visual: CanvasItem
var rest_alpha := 1.0
var enabled := true
## An extra test for where a press may land, in this control's coordinates (the wheel's scrim).
var accept: Callable
## Where the control is at all, in its coordinates (state B's capsule and ring): a press elsewhere
## in its box isn't taken and goes on to the game.
var hit: Callable
## A screen reader's name for it: with one, it's a button a screen reader can press. Without, it's left to
## the text it covers.
var reader_name := "":
	set(v):
		if reader_name != v:
			reader_name = v
			_reader_changed()
## Further actions a screen reader offers on it: [words, callable] each, in order.
var reader_actions: Array = []:
	set(v):
		reader_actions = v
		_reader_changed()
## Takes a drag's or a wheel's movement (in this control's points, positive downward): the control is
## inside something that scrolls. A drag past DRAG_SLOP screen points is a scroll, not a press.
var scroll: Callable
## Inside something that scrolls: brings this control into view when a screen reader moves to it.
var into_view: Callable
const DRAG_SLOP := 10.0
var _down := false
var _pointer := -2
var _down_at := Vector2.ZERO
var _dragging := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	layout_direction = Control.LAYOUT_DIRECTION_LTR # never mirrored, even placed before it's in the tree


func _has_point(point: Vector2) -> bool:
	return Rect2(Vector2.ZERO, size).has_point(point) and (not hit.is_valid() or hit.call(point))


func _gui_input(event: InputEvent) -> void:
	var pressed := false
	var released := false
	var index := -1
	var pos := Vector2.ZERO
	if scroll.is_valid() and _scrolled(event):
		accept_event()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		pressed = event.pressed
		released = not event.pressed
		pos = event.position
	elif event is InputEventScreenTouch:
		pressed = event.pressed
		released = not event.pressed
		index = event.index
		pos = event.position
	else:
		return
	accept_event()
	if pressed:
		if accept.is_valid() and not accept.call(pos):
			return
		_down = true
		_pointer = index
		_down_at = pos
		_dragging = false
		_show_down(true)
	elif released and _down and index == _pointer:
		_down = false
		_show_down(false)
		if Rect2(Vector2.ZERO, size).has_point(pos) and enabled and not _dragging:
			tapped.emit()
		_dragging = false


## A wheel turn, or a finger or mouse dragged past the slop, scrolls; true when it did.
func _scrolled(event: InputEvent) -> bool:
	if event is InputEventMouseButton and event.pressed and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		scroll.call((-40.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 40.0) * maxf(event.factor, 1.0))
		return true
	var drag: bool = event is InputEventScreenDrag or (event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0)
	if not drag or not _down:
		return false
	# The slop on the screen, whatever the player's scale: a finger's wobble on a choice stays a tap.
	var on_screen: float = event.position.distance_to(_down_at) * absf(get_global_transform().get_scale().x)
	if not _dragging and on_screen <= DRAG_SLOP:
		return false
	if not _dragging:
		_dragging = true
		_show_down(false)
	# Content follows the finger: dragged up, it scrolls down.
	scroll.call(-event.relative.y)
	return true


func _reader_changed() -> void:
	if is_inside_tree():
		queue_accessibility_update()


## Godot's accessibility tree: with a name, a button whose press is the tap, and any further actions.
func _reader_update() -> void:
	var ae: RID = get_accessibility_element()
	if not ae.is_valid():
		return
	if not reader_name.is_empty():
		DisplayServer.accessibility_update_set_role(ae, DisplayServer.ROLE_BUTTON)
		DisplayServer.accessibility_update_set_name(ae, reader_name)
		DisplayServer.accessibility_update_add_action(ae, DisplayServer.ACTION_CLICK, func(_v): _press_for_tests())
	if into_view.is_valid():
		DisplayServer.accessibility_update_add_action(ae, DisplayServer.ACTION_SCROLL_INTO_VIEW, func(_v): into_view.call())
		DisplayServer.accessibility_update_add_action(ae, DisplayServer.ACTION_FOCUS, func(_v): into_view.call())
	if not reader_actions.is_empty():
		for i in reader_actions.size():
			DisplayServer.accessibility_update_add_custom_action(ae, i, reader_actions[i][0])
		DisplayServer.accessibility_update_add_action(ae, DisplayServer.ACTION_CUSTOM, func(id): reader_action(int(id)))


## A screen reader's further action, by its place in reader_actions.
func reader_action(i: int) -> void:
	if i >= 0 and i < reader_actions.size():
		reader_actions[i][1].call()


func _notification(what: int) -> void:
	if what == NOTIFICATION_ACCESSIBILITY_UPDATE:
		_reader_update()
	if what == NOTIFICATION_MOUSE_EXIT and _down:
		_down = false
		_show_down(false)


func _show_down(down: bool) -> void:
	if visual != null:
		visual.modulate.a = rest_alpha * (0.7 if down and enabled else 1.0)


## Drawn at this opacity at rest; does nothing when not enabled.
func set_rest(alpha: float, on: bool) -> void:
	enabled = on
	if is_equal_approx(rest_alpha, alpha):
		return
	rest_alpha = alpha
	if visual != null and not _down:
		visual.modulate.a = alpha


## Tests: a press as if a finger landed and lifted at its centre.
func _press_for_tests() -> bool:
	if not enabled or not is_visible_in_tree():
		return false
	tapped.emit()
	return true
