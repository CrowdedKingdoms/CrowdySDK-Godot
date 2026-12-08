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

var directory: String
var starters: Array = []
var types := {}
var seeded: Array = []
var root := ""
## Why hubs.json could not be read; empty when it could, or there is none.
var error := ""


static func of_open_project() -> RefCounted:
	return new(ProjectSettings.get_setting(SETTING_DIRECTORY, DEFAULT_DIRECTORY))


func _init(hubs_directory: String) -> void:
	directory = hubs_directory
	var path := directory.path_join(FILE_NAME)
	if not FileAccess.file_exists(path):
		return
	var settings := ManifestJson.parse(FileAccess.get_file_as_string(path))
	if settings.is_empty():
		error = "%s is not a JSON object." % path
		return
	starters = settings.get("starters", [])
	types = settings.get("types", {})
	seeded = settings.get("seeded", [])
	root = settings.get("root", "")


func has_crate(crate: String) -> bool:
	return FileAccess.file_exists(directory.path_join(crate).path_join("Cargo.toml"))


## A crate's files as the platform builds them: Cargo.toml and the Rust sources under src/.
func crate_files(crate: String) -> Array[Dictionary]:
	var crate_directory := directory.path_join(crate)
	var files: Array[Dictionary] = []
	for path in PackedStringArray(["Cargo.toml"]) + _sources_in(crate_directory, "src"):
		files.append({"path": path, "content": FileAccess.get_file_as_string(crate_directory.path_join(path))})
	return files


func _sources_in(crate_directory: String, folder: String) -> PackedStringArray:
	var paths := PackedStringArray()
	for file in DirAccess.get_files_at(crate_directory.path_join(folder)):
		if file.get_extension() == "rs":
			paths.append(folder.path_join(file))
	for subfolder in DirAccess.get_directories_at(crate_directory.path_join(folder)):
		paths.append_array(_sources_in(crate_directory, folder.path_join(subfolder)))
	return paths
