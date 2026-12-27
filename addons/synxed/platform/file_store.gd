## The add-on's small files in the game's user-data folder (user://synxed/state).
extends "../core/store.gd"

var _dir := ""


func _init(dir: String) -> void:
	_dir = dir
	DirAccess.make_dir_recursive_absolute(_dir)


func read(name: String) -> String:
	var path := _dir.path_join(name)
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func write(name: String, contents: String) -> void:
	var path := _dir.path_join(name)
	# Its own temporary file: a save on the worker and one at quit may overlap.
	var tmp := "%s.%d.tmp" % [path, randi()]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(contents)
	f.close()
	DirAccess.rename_absolute(tmp, path)
