## The add-on's own small files: state, likes and unsent events. In memory here, for the tests;
## platform/file_store.gd keeps them in the game's user-data folder.
extends RefCounted

var files := {}
var _lock := Mutex.new()


func read(name: String) -> String:
	_lock.lock()
	var s: String = files.get(name, "")
	_lock.unlock()
	return s


func write(name: String, contents: String) -> void:
	_lock.lock()
	files[name] = contents
	_lock.unlock()
