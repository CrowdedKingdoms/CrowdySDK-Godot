@tool
extends RefCounted
## The command line's operations on the app's hubs.

const CliArguments := preload("res://addons/crowdy_sdk/editor/cli/cli_arguments.gd")
const Command := preload("res://addons/crowdy_sdk/editor/cli/command.gd")
const ComputeApi := preload("res://addons/crowdy_sdk/editor/platform/compute_api.gd")
const HubPlan := preload("res://addons/crowdy_sdk/editor/platform/hub_plan.gd")
const HubProject := preload("res://addons/crowdy_sdk/editor/platform/hub_project.gd")
const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")

var _session: StudioSession
var _compute: ComputeApi
var _report: Callable


## [param report] is called with a line of text on every step of a build.
func _init(session: StudioSession, report: Callable) -> void:
	_session = session
	_compute = ComputeApi.new(session)
	_report = report


func commands() -> Dictionary:
	return {
		"status": Command.new(func(_options: Dictionary) -> CrowdyResult: return await _compute.status(_session.app_id), ["app"]),
		"versions": Command.new(_list_versions, ["app"]),
		"instances": Command.new(func(_options: Dictionary) -> CrowdyResult: return await _compute.instances(_session.app_id), ["app"]),
		"logs": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _compute.logs(_session.app_id, options.get("type", "")), ["app"], ["type"]),
		"starters": Command.new(_list_types, ["app"]),
		"build": Command.new(_build, ["app"], ["types"]),
		"deploy": Command.new(_deploy, ["app"], ["types"],
				"build the hubs and put them live for every player. The types are those in hubs.json unless --types names them; live types that are not among them stop"),
		"activate": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _compute.activate(_session.app_id, options.version.to_int()),
				["app", "version"], [], "make version {version} of the hubs the live one for every player"),
		"enable": Command.new(_switch.bind(true), ["app"], ["type"], "switch the app's hubs on, or only those of --type"),
		"disable": Command.new(_switch.bind(false), ["app"], ["type"], "switch the app's hubs off for every player, or only those of --type"),
		"restart": Command.new(func(options: Dictionary) -> CrowdyResult: return await _compute.restart(_session.app_id, options.type),
				["app", "type"], [], "save, stop and start again the running {type} hubs"),
	}


## The versions with the names of their types, instead of their whole manifests.
func _list_versions(_options: Dictionary) -> CrowdyResult:
	var result := await _compute.versions(_session.app_id)
	if not result.ok:
		return result
	return CrowdyResult.success(result.data.map(func(version: Dictionary) -> Dictionary:
		var summary := version.duplicate()
		summary.erase("manifestJson")
		summary["types"] = ComputeApi.types_of(version).keys()
		return summary))


func _list_types(_options: Dictionary) -> CrowdyResult:
	var pack := await _compute.starters(_session.app_id)
	return CrowdyResult.success(HubPlan.new(pack.data, HubProject.of_open_project()).available_types()) if pack.ok else pack


func _build(options: Dictionary) -> CrowdyResult:
	return await _build_and_then(options, func(_plan: HubPlan, types: Array, build: Dictionary) -> CrowdyResult:
		return CrowdyResult.success({"buildId": build.buildId, "types": types}))


func _deploy(options: Dictionary) -> CrowdyResult:
	return await _build_and_then(options, func(plan: HubPlan, types: Array, build: Dictionary) -> CrowdyResult:
		var deployed := await _compute.deploy(_session.app_id, build.buildId, plan.manifest(types))
		return CrowdyResult.success({"version": deployed.data.version, "types": types}) if deployed.ok else deployed)


## Builds the types of the options, and answers what [param finish] does with the build.
func _build_and_then(options: Dictionary, finish: Callable) -> CrowdyResult:
	var pack := await _compute.starters(_session.app_id)
	var versions := await _compute.versions(_session.app_id) if pack.ok else pack
	if not versions.ok:
		return versions
	var plan := HubPlan.new(pack.data, HubProject.of_open_project())
	var types := CliArguments.list_of(options.types) if options.has("types") \
			else plan.default_types(ComputeApi.types_of(ComputeApi.active_of(versions.data)).keys())
	var problem := plan.problem_with(types)
	if not problem.is_empty():
		return CrowdyResult.failure("INVALID_ARGUMENT", problem)
	_report.call("Building %s." % ", ".join(types))
	var build := await _compute.build(_session.app_id, plan.crates(types), _report_build)
	return await finish.call(plan, types, build.data) if build.ok else build


func _report_build(build: Dictionary) -> void:
	_report.call("The build is %s." % build.status)
	if build.status == "failed":
		_report.call(str(build.log))


func _switch(options: Dictionary, on: bool) -> CrowdyResult:
	return await _compute.set_enabled(_session.app_id, on, options.get("type", ""))
