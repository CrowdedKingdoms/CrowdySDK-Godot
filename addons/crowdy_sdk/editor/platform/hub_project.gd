@tool
extends RefCounted
## The hubs a project has of its own: a folder with a Rust crate per subfolder and
## [code]hubs.json[/code], which says how they are deployed:
## [codeblock lang=text]
## {
##     "starters": ["world"],            The platform's starter types deployed beside them.
##     "types": {"rating": {...}},       Manifest entries of the project's own types, by name.
##     "seeded": ["room"],               The types that get a new secret seed on every deploy.
##     "root": "world"                   The root type. Left out, it is the starters' root.
## }
## [/codeblock]
## A project without the file deploys starters only.

const ManifestJson := preload("res://addons/crowdy_sdk/editor/platform/manifest_json.gd")

## The project setting with the hubs' folder.
const SETTING_DIRECTORY := "crowdy/hubs_dir"
const DEFAULT_DIRECTORY := "res://hubs"
const FILE_NAME := "hubs.json"

const _FIELD_TYPES := {"starters": TYPE_ARRAY, "types": TYPE_DICTIONARY, "seeded": TYPE_ARRAY, "root": TYPE_STRING}

var directory: String
var starters: Array = []
var types := {}
var seeded: Array = []
var root := ""
## What is wrong with hubs.json; empty when nothing is, or there is none.
var error := ""


static func of_open_project() -> RefCounted:
	return new(ProjectSettings.get_setting(SETTING_DIRECTORY, DEFAULT_DIRECTORY))


func _init(hubs_directory: String) -> void:
	directory = hubs_directory
	var path := directory.path_join(FILE_NAME)
	if not FileAccess.file_exists(path):
		return
	var settings := ManifestJson.parse(FileAccess.get_file_as_string(path))
	error = _problem_with(settings, path)
	if not error.is_empty():
		return
	starters = settings.get("starters", [])
	types = settings.get("types", {})
	seeded = settings.get("seeded", [])
	root = settings.get("root", "")


func has_crate(crate: String) -> bool:
	return not crate.is_empty() and FileAccess.file_exists(directory.path_join(crate).path_join("Cargo.toml"))


## A crate's files as the platform builds them: Cargo.toml and the Rust sources under src/.
func crate_files(crate: String) -> Array[Dictionary]:
	var crate_directory := directory.path_join(crate)
	var files: Array[Dictionary] = []
	for path in PackedStringArray(["Cargo.toml"]) + _sources_in(crate_directory, "src"):
		files.append({"path": path, "content": FileAccess.get_file_as_string(crate_directory.path_join(path))})
	return files


## The file is written by hand, so its mistakes are named instead of failing later.
func _problem_with(settings: Dictionary, path: String) -> String:
	if settings.is_empty():
		return "%s is empty or not a JSON object." % path
	for field: String in settings:
		if not _FIELD_TYPES.has(field):
			return "%s has an unknown field, %s." % [path, field]
		if typeof(settings[field]) != _FIELD_TYPES[field]:
			return "%s in %s has to be %s." % [field, path, {
				TYPE_ARRAY: "a list", TYPE_DICTIONARY: "an object", TYPE_STRING: "a text"}[_FIELD_TYPES[field]]]
	for type: String in settings.get("types", {}):
		if settings.types[type] is not Dictionary:
			return "The type %s in %s has to be an object." % [type, path]
	return ""


func _sources_in(crate_directory: String, folder: String) -> PackedStringArray:
	var paths := PackedStringArray()
	for file in DirAccess.get_files_at(crate_directory.path_join(folder)):
		if file.get_extension() == "rs":
			paths.append(folder.path_join(file))
	for subfolder in DirAccess.get_directories_at(crate_directory.path_join(folder)):
		paths.append_array(_sources_in(crate_directory, folder.path_join(subfolder)))
	return paths
