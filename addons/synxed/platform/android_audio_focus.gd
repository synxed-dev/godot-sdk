## Android's audio focus, through Godot's own Java bridge (JavaClassWrapper): no plugin and no
## Gradle build. When the radio starts to play it asks for lasting focus, so the music another app
## was playing stops, as a music app's does; another app taking the sound later tells the radio
## through the listener. Anywhere but Android, or if the bridge can't be reached, it does nothing.
extends RefCounted

## AudioManager's values.
const STREAM_MUSIC := 3
const AUDIOFOCUS_GAIN := 1
const AUDIOFOCUS_LOSS := -1
const AUDIOFOCUS_LOSS_TRANSIENT := -2
const AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK := -3
const AUDIOFOCUS_REQUEST_GRANTED := 1

var _audio_manager = null
var _listener = null
var _lock := Mutex.new()
## Focus changes from the listener, which Android calls on its own thread; read on the main thread.
var _changes: Array[int] = []


func _init() -> void:
	if OS.get_name() != "Android":
		return
	_connect()
	if _audio_manager == null:
		push_warning("Synxed: Android's audio focus couldn't be reached, so the radio plays beside other apps' music")


func _connect() -> void:
	if not Engine.has_singleton("AndroidRuntime"):
		return
	var runtime = Engine.get_singleton("AndroidRuntime")
	var activity = runtime.getActivity() if runtime != null else null
	if activity == null:
		return
	_audio_manager = activity.getSystemService("audio")
	if _audio_manager == null:
		return
	_listener = JavaClassWrapper.create_sam_callback("android.media.AudioManager$OnAudioFocusChangeListener", _on_change)
	if _listener == null:
		_audio_manager = null


func available() -> bool:
	return _audio_manager != null


## Asks for lasting focus for music. True when Android gave it.
func request() -> bool:
	if _audio_manager == null:
		return true
	var r = _audio_manager.requestAudioFocus(_listener, STREAM_MUSIC, AUDIOFOCUS_GAIN)
	# A Java call that failed gives null: taken as refused (asked again later), never a script error.
	return typeof(r) in [TYPE_INT, TYPE_FLOAT] and int(r) == AUDIOFOCUS_REQUEST_GRANTED


func abandon() -> void:
	if _audio_manager != null:
		_audio_manager.abandonAudioFocus(_listener)


## The focus changes since the last call, oldest first.
func take_changes() -> Array[int]:
	_lock.lock()
	var out := _changes
	_changes = []
	_lock.unlock()
	return out


func _on_change(...args: Array) -> void:
	var change = args[0] if not args.is_empty() else null
	if typeof(change) == TYPE_ARRAY and not change.is_empty():
		change = change[0]
	if typeof(change) not in [TYPE_INT, TYPE_FLOAT]:
		return
	_lock.lock()
	_changes.append(int(change))
	_lock.unlock()
