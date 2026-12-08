@tool
extends RefCounted
## What a deploy consists of: the chosen node types, from the platform's starter pack and from
## the project, with the crates to build and the manifest to deploy them by.

const HubProject := preload("res://addons/crowdy_sdk/editor/platform/hub_project.gd")
const ManifestJson := preload("res://addons/crowdy_sdk/editor/platform/manifest_json.gd")

const _SEED_BYTES := 32

var _project: HubProject
var _pack_manifest: Dictionary
## Starter crate name to its files.
var _starter_crates := {}
var _descriptions := {}


## [param pack] is the answer of ComputeApi.starters.
func _init(pack: Dictionary, project: HubProject) -> void:
	_project = project
	_pack_manifest = ManifestJson.parse(pack.manifestJson)
	for starter: Dictionary in pack.starters:
		# A crate that serves two types is listed for each.
		_starter_crates[starter.crate] = starter.files
		_descriptions[starter.nodeType] = starter.description


## Every type that can be deployed: [code]{name, source, description}[/code]. A type of the project
## replaces the starter of the same name.
func available_types() -> Array[Dictionary]:
	var available: Array[Dictionary] = []
	for type: String in _project.types:
		available.append({"name": type, "source": _project.directory, "description": "Crate %s" % _entry(type).get("crate", "")})
	for type: String in _pack_manifest.types:
		if not _project.types.has(type):
			available.append({"name": type, "source": "Starter", "description": _descriptions.get(type, "")})
	return available


## The types the project's hubs.json deploys. Without one, the starters of
## [param live_types], the types that run now, so that deploying changes none by accident.
func default_types(live_types: Array) -> Array:
	if _project.types.is_empty() and _project.starters.is_empty():
		return _pack_manifest.types.keys().filter(func(type: String) -> bool: return type in live_types)
	return _project.types.keys() + _project.starters.filter(func(type: String) -> bool: return not _project.types.has(type))


## Why [param types] cannot be deployed; empty when they can.
func problem_with(types: Array) -> String:
	if not _project.error.is_empty():
		return _project.error
	for type: String in _project.seeded:
		# Mistyped, the type meant would run without a seed, on numbers players can guess.
		if _entry(type).is_empty():
			return "%s seeds %s, which is not a type." % [HubProject.FILE_NAME, type]
	if types.is_empty():
		return "Choose at least one type."
	for type: String in types:
		var entry := _entry(type)
		if entry.is_empty():
			return "There is no type %s in the starters or the project." % type
		if not _project.has_crate(entry.get("crate", "")) and not _starter_crates.has(entry.get("crate", "")):
			return "The crate of %s is missing: %s." % [type, entry.get("crate", "none is named")]
		if type != _root() and entry.get("parent") not in types:
			return "%s needs its parent, %s." % [type, entry.get("parent", "none is named")]
	if _root() not in types:
		return "The root type %s has to be included." % _root()
	return ""


## The crates to build for [param types], each once. A crate in the project's folder is taken
## before a starter of the same name, so a starter can be copied there and changed.
func crates(types: Array) -> Array[Dictionary]:
	var found := {}
	for type: String in types:
		var crate: String = _entry(type).crate
		if not found.has(crate):
			found[crate] = {"name": crate, "files": _project.crate_files(crate) if _project.has_crate(crate) else _starter_crates[crate]}
	var list: Array[Dictionary] = []
	list.assign(found.values())
	return list


## The manifest of [param types]. Its secret seeds are new on every call and exist only in what
## it returns: send it, and keep it nowhere.
func manifest(types: Array) -> Dictionary:
	var entries := {}
	for type: String in types:
		entries[type] = _entry(type).duplicate(true)
		if type in _project.seeded:
			entries[type]["seed_b64"] = Marshalls.raw_to_base64(Crypto.new().generate_random_bytes(_SEED_BYTES))
	var result := _pack_manifest.duplicate()
	result["root"] = _root()
	result["types"] = entries
	return result


func _entry(type: String) -> Dictionary:
	return _project.types.get(type, _pack_manifest.types.get(type, {}))


func _root() -> String:
	return _pack_manifest.root if _project.root.is_empty() else _project.root
