## Notices a fault inside the add-on. GDScript has no exceptions: a script error ends the
## function it happens in and the game carries on. Godot reports it to every Logger, from any
## thread, so this one only notes that a script of the add-on's own had one; the main thread reads
## the note and the game hears `internal` once. Nothing else is kept, and nothing is logged.
## Godot reports script errors only in debug builds: a release export never calls this.
extends Logger

const ADDON_DIR := "res://addons/synxed/"

var _lock := Mutex.new()
var _seen := false


func _log_error(_function: String, file: String, _line: int, _code: String, _rationale: String, _editor_notify: bool,
		error_type: int, _script_backtrace: Array[ScriptBacktrace]) -> void:
	if error_type != ERROR_TYPE_SCRIPT or not file.begins_with(ADDON_DIR):
		return
	_lock.lock()
	_seen = true
	_lock.unlock()


func _log_message(_message: String, _error: bool) -> void:
	pass


## True when a fault was seen since the last call.
func take() -> bool:
	_lock.lock()
	var seen := _seen
	_seen = false
	_lock.unlock()
	return seen
