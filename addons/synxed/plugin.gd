@tool
extends EditorPlugin

const _ExportNotices = preload("export_notices.gd")

## Godot's iOS audio session: its category (Ambient by default, which mixes with other apps' music
## and is silenced by the silent switch) and whether it mixes. The radio is a music player: Playback,
## not mixing, which stops another app's music and sounds through the silent switch, so every song
## counted as heard was audible.
const IOS_CATEGORY := "audio/general/ios/session_category"
const IOS_MIX := "audio/general/ios/mix_with_others"
## The category this add-on set, once. Its presence means the add-on has had its turn: whatever the
## project holds from then on is the game's own choice and is kept.
const IOS_SET_BY_ADDON := "synxed/ios/session_category_set"
const IOS_AMBIENT := 0
const IOS_PLAYBACK := 3
## A game's own choice: kept. Versions up to 0.1.19 set it too, but left no mark, so it can't be told
## from a game's own; the README tells those projects to choose Playback themselves.
const IOS_SOLO_AMBIENT := 5

var _notices: EditorExportPlugin


## Adds the `Synxed` autoload while the add-on is enabled.
func _enable_plugin() -> void:
	add_autoload_singleton("Synxed", "res://addons/synxed/synxed.gd")
	ios_audio_session(true)


func _disable_plugin() -> void:
	remove_autoload_singleton("Synxed")


## Every export carries the add-on's licence and notices.
func _enter_tree() -> void:
	_notices = _ExportNotices.new()
	add_export_plugin(_notices)
	# A project that enabled an earlier version still has its category: it is brought over once.
	ios_audio_session(true)


## Sets the iOS audio session so the radio replaces another app's music and sounds through the
## silent switch, when the game hasn't chosen a category of its own: Playback, not mixing. Done once
## per project, when the add-on is enabled or first loaded: a project with Godot's default (Ambient)
## is changed; any other category, Solo Ambient included, is the game's own and is kept, and so is
## whatever the game sets afterwards (an iOS export warns if it mixes). A game that turned mixing
## with other apps' music on chose to keep the player's own music playing: both settings are left as
## they are. save: write project.godot. Returns whether it changed the audio session.
static func ios_audio_session(save: bool) -> bool:
	if ProjectSettings.has_setting(IOS_SET_BY_ADDON):
		return false
	var category := int(ProjectSettings.get_setting(IOS_CATEGORY, IOS_AMBIENT))
	if category != IOS_AMBIENT:
		return false
	# Mixing is off by default, so on is always the game's own choice: it wins, and the add-on has had
	# its turn.
	if bool(ProjectSettings.get_setting(IOS_MIX, false)):
		ProjectSettings.set_setting(IOS_SET_BY_ADDON, category)
		if save:
			ProjectSettings.save()
		return false
	ProjectSettings.set_setting(IOS_CATEGORY, IOS_PLAYBACK)
	ProjectSettings.set_setting(IOS_MIX, false)
	ProjectSettings.set_setting(IOS_SET_BY_ADDON, IOS_PLAYBACK)
	if save:
		ProjectSettings.save()
	return true


func _exit_tree() -> void:
	if _notices != null:
		remove_export_plugin(_notices)
		_notices = null
