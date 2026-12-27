## What a screen reader finds of the ring: a thing's name, what it is, whether it's the one playing, and its press.
## Nothing is drawn, and no touch is taken: the ring takes those itself.
extends Control

var role := 0
var words := "":
	set(v):
		if words != v:
			words = v
			_changed()
var selected := false:
	set(v):
		if selected != v:
			selected = v
			_changed()
var _press: Callable


func _init(name_: String, role_: int, press: Callable) -> void:
	name = name_
	role = role_
	_press = press
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout_direction = Control.LAYOUT_DIRECTION_LTR


func _changed() -> void:
	if is_inside_tree():
		queue_accessibility_update()


## What a press does; none: only words.
func pressed_by(press_: Callable) -> void:
	if _press != press_:
		_press = press_
		_changed()


func press() -> void:
	if _press.is_valid():
		_press.call()


func _notification(what: int) -> void:
	if what != NOTIFICATION_ACCESSIBILITY_UPDATE:
		return
	var ae: RID = get_accessibility_element()
	if not ae.is_valid():
		return
	AccessibilityServer.update_set_role(ae, AccessibilityServer.ROLE_BUTTON if role == AccessibilityServer.ROLE_STATIC_TEXT and _press.is_valid() else role)
	AccessibilityServer.update_set_name(ae, words)
	if role == AccessibilityServer.ROLE_LIST_BOX_OPTION:
		AccessibilityServer.update_set_list_item_selected(ae, selected)
	if _press.is_valid():
		AccessibilityServer.update_add_action(ae, AccessibilityServer.ACTION_CLICK, func(_v): press())
