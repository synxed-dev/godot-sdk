@tool
## Puts the add-on's licence and third-party notices into every export of the game, beside the
## add-on's other files (res://addons/synxed/LICENSE and THIRD-PARTY-NOTICES). Godot exports only
## resources, so without this they would stay in the project and never reach players. On an iOS
## export it also warns when the audio session mixes with other apps' music.
extends EditorExportPlugin

const FILES := ["res://addons/synxed/LICENSE", "res://addons/synxed/THIRD-PARTY-NOTICES"]


func _get_name() -> String:
	return "SynxedNotices"


func _export_begin(features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
	# On iOS the radio replaces another app's music through the audio session's category.
	if "ios" in features:
		var category := int(ProjectSettings.get_setting("audio/general/ios/session_category", 0))
		var mixes := bool(ProjectSettings.get_setting("audio/general/ios/mix_with_others", false))
		if category in [0, 1] or mixes: # Ambient and Multi Route mix with other apps
			push_warning("Synxed: this iOS export's audio session mixes with other apps' music, so the radio plays over it. If that isn't your game's choice, set audio/general/ios/session_category to Playback and mix_with_others off.")
	for f in FILES:
		var bytes := FileAccess.get_file_as_bytes(f)
		if bytes.is_empty():
			push_error("Synxed: %s is missing from the add-on; the export carries no licence notices" % f)
			continue
		add_file(f, bytes, false)
