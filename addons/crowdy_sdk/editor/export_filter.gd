@tool
extends EditorExportPlugin
## Leaves Crowdy Studio out of exported games, also when the export preset takes every file.

const _EDITOR_ONLY := ["res://addons/crowdy_sdk/editor/", "res://addons/crowdy_sdk/plugin."]


func _get_name() -> String:
	return "CrowdyStudioExportFilter"


func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
	for prefix: String in _EDITOR_ONLY:
		if path.begins_with(prefix):
			skip()
