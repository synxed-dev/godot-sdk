## Android's share sheet, through Godot's own Java bridge (JavaClassWrapper): no plugin and no
## Gradle build. Share opens the system's chooser with the song's link. Anywhere but
## Android, or if any part of the bridge fails, it says so and the player copies the link instead.
extends RefCounted


## Opens the share sheet with `text`. True when the chooser was asked for without an error.
static func share(text: String) -> bool:
	if OS.get_name() != "Android" or text.is_empty():
		return false
	if not Engine.has_singleton("AndroidRuntime"):
		return false
	var runtime = Engine.get_singleton("AndroidRuntime")
	var activity = runtime.getActivity() if runtime != null else null
	if activity == null:
		return false
	var intent_class = JavaClassWrapper.wrap("android.content.Intent")
	# Every call is checked to exist first: a call the bridge can't make stops the script, and the
	# player must copy the link instead.
	if intent_class == null or not intent_class.has_java_method("createChooser"):
		return false
	# A constructor, under the name the bridge lists it by.
	var ctor := ""
	for name in ["<init>", "Intent"]:
		if intent_class.has_java_method(name):
			ctor = name
			break
	if ctor.is_empty():
		return false
	_clear_exception()
	var intent = intent_class.call(ctor, "android.intent.action.SEND")
	if intent == null or _failed():
		return false
	intent.setType("text/plain")
	intent.putExtra("android.intent.extra.TEXT", text)
	if _failed():
		return false
	# An empty title: the system's own heading is shown. (A null title matches no overload.)
	var chooser = intent_class.createChooser(intent, "")
	if chooser == null or _failed():
		return false
	# A chooser started from the game's activity needs no new task; the activity's own thread is not
	# required for startActivity.
	activity.startActivity(chooser)
	return not _failed()


static func _clear_exception() -> void:
	if JavaClassWrapper.has_method("get_exception"):
		JavaClassWrapper.get_exception()


## Whether the last Java call threw (the bridge then returns null and keeps the exception).
static func _failed() -> bool:
	if not JavaClassWrapper.has_method("get_exception"):
		return false
	return JavaClassWrapper.get_exception() != null
