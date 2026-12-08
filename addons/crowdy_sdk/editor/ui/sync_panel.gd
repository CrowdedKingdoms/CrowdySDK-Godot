@tool
extends VBoxContainer
## Config Sync: shows what would change in the project's settings for the app and environment
## Studio works on, and writes it.

const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")
const ConfigSync := preload("res://addons/crowdy_sdk/editor/platform/config_sync.gd")

var _session: StudioSession
var _summary := Label.new()
var _sync := Button.new()


func _init(session: StudioSession) -> void:
	_session = session
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_summary)
	_sync.text = "Sync to project"
	_sync.size_flags_horizontal = SIZE_SHRINK_BEGIN
	_sync.pressed.connect(_on_sync_pressed)
	add_child(_sync)
	session.app_changed.connect(refresh)
	session.sign_in_changed.connect(refresh)
	visibility_changed.connect(refresh)
	refresh()


func refresh() -> void:
	_sync.disabled = true
	if _session.app_id.is_empty():
		_summary.text = "Choose an app first."
		return
	var changes := ConfigSync.changes(_session.api_url, _session.app_id)
	if changes.is_empty():
		_summary.text = "In sync: the project plays app %s." % _session.app_id
		return
	_sync.disabled = false
	var lines := changes.map(func(change: Dictionary) -> String:
		return "%s: %s (was %s)" % [change.setting, change.to, "empty" if change.from.is_empty() else change.from])
	_summary.text = "\n".join(lines)


func _on_sync_pressed() -> void:
	ConfigSync.apply(ConfigSync.changes(_session.api_url, _session.app_id))
	var error := ProjectSettings.save()
	refresh()
	if error != OK:
		_summary.text = "project.godot could not be saved: %s" % error_string(error)
