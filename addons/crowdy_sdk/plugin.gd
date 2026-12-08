@tool
extends EditorPlugin
## Installs the SDK into a project (the Crowdy autoload and its project settings) and adds Crowdy
## Studio to the editor's main screens.

const AUTOLOAD_NAME := "Crowdy"
const AUTOLOAD_PATH := "res://addons/crowdy_sdk/crowdy.gd"
const CrowdyScript := preload("res://addons/crowdy_sdk/crowdy.gd")
const Backends := preload("res://addons/crowdy_sdk/editor/platform/backends.gd")
const HubProject := preload("res://addons/crowdy_sdk/editor/platform/hub_project.gd")
const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")
const DebuggerLink := preload("res://addons/crowdy_sdk/editor/inspector/debugger_link.gd")
const StudioMain := preload("res://addons/crowdy_sdk/editor/ui/studio_main.gd")
const ExportFilter := preload("res://addons/crowdy_sdk/editor/export_filter.gd")

## Where the editor remembers the environment Studio was left on, for this project and user.
const BACKEND_METADATA := ["crowdy_studio", "api_url"]

var _session: StudioSession
var _studio: StudioMain
var _export_filter: ExportFilter
var _debugger_link: DebuggerLink


func _enter_tree() -> void:
	# Property info and defaults are not saved with the project, so they are declared on every
	# editor start to show the settings in Project Settings.
	_declare_setting(CrowdyScript.SETTING_API_URL, "", TYPE_STRING)
	_declare_setting(CrowdyScript.SETTING_APP_ID, "", TYPE_STRING)
	_declare_setting(CrowdyScript.SETTING_PERSIST_SESSION, true, TYPE_BOOL)
	_declare_setting(HubProject.SETTING_DIRECTORY, HubProject.DEFAULT_DIRECTORY, TYPE_STRING)

	_export_filter = ExportFilter.new()
	add_export_plugin(_export_filter)
	_debugger_link = DebuggerLink.new()
	add_debugger_plugin(_debugger_link)
	_session = _open_session()
	_studio = StudioMain.new(_session, _debugger_link.games)
	# Hidden before it is added: a page loads once it is seen, and an editor start must send nothing.
	_make_visible(false)
	EditorInterface.get_editor_main_screen().add_child(_studio)


func _exit_tree() -> void:
	_studio.queue_free()
	remove_debugger_plugin(_debugger_link)
	remove_export_plugin(_export_filter)


func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)


func _disable_plugin() -> void:
	remove_autoload_singleton(AUTOLOAD_NAME)


func _has_main_screen() -> bool:
	return true


func _make_visible(visible: bool) -> void:
	if _studio:
		_studio.visible = visible


func _get_plugin_name() -> String:
	return "Crowdy Studio"


func _get_plugin_icon() -> Texture2D:
	return EditorInterface.get_editor_theme().get_icon(&"MultiplayerSpawner", &"EditorIcons")


## Studio starts on the environment it was left on, else on the one the project plays on.
func _open_session() -> StudioSession:
	var settings := EditorInterface.get_editor_settings()
	var project_url := Backends.resolve(ProjectSettings.get_setting(CrowdyScript.SETTING_API_URL, ""))
	var url: String = settings.get_project_metadata(BACKEND_METADATA[0], BACKEND_METADATA[1], project_url)
	var app_id: String = ProjectSettings.get_setting(CrowdyScript.SETTING_APP_ID, "")
	var session := StudioSession.new(url, app_id if url == project_url else "")
	session.sign_in_changed.connect(_remember_backend)
	return session


func _remember_backend() -> void:
	EditorInterface.get_editor_settings().set_project_metadata(BACKEND_METADATA[0], BACKEND_METADATA[1], _session.api_url)


func _declare_setting(setting_name: String, default_value: Variant, type: Variant.Type) -> void:
	if not ProjectSettings.has_setting(setting_name):
		ProjectSettings.set_setting(setting_name, default_value)
	ProjectSettings.set_initial_value(setting_name, default_value)
	ProjectSettings.add_property_info({"name": setting_name, "type": type})
