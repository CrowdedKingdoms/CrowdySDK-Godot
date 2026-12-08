@tool
extends RefCounted
## Server Compute (ck-exec): the app's hubs, their versions and switches. Every method is a
## coroutine that answers a [CrowdyResult] whose data is what the platform sends.

const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")
const ManifestJson := preload("res://addons/crowdy_sdk/editor/platform/manifest_json.gd")

## The levels of [method logs], by number.
const LOG_LEVELS := ["Error", "Warning", "Info", "Debug"]

const _FINISHED := ["succeeded", "failed"]

## How long to wait between two looks at a running build.
var build_poll_seconds := 5.0

var _session: StudioSession


func _init(session: StudioSession) -> void:
	_session = session


## The node types of a version, as in its manifest, by name.
static func types_of(version: Dictionary) -> Dictionary:
	var manifest: Variant = version.get("manifestJson")
	return ManifestJson.parse(manifest).get("types", {}) if manifest else {}


## The active one of [param versions] (data of [method versions]); empty before the first deploy.
static func active_of(versions: Array) -> Dictionary:
	for version: Dictionary in versions:
		if version.active:
			return version
	return {}


func status(app_id: String) -> CrowdyResult:
	return await _session.request("ExecAppStatus", {"appId": app_id})


## Every deployed version: [code]{version, createdBy, createdAt, types, active, manifestJson}[/code].
func versions(app_id: String) -> CrowdyResult:
	return await _session.request("ExecVersions", {"appId": app_id})


## Makes an earlier or later version the running one.
func activate(app_id: String, version: int) -> CrowdyResult:
	return await _session.request("ExecActivateVersion", {"appId": app_id, "version": version})


## Switches all of the app's hubs on or off, or only [param node_type].
func set_enabled(app_id: String, enabled: bool, node_type := "") -> CrowdyResult:
	var variables := {"appId": app_id, "enabled": enabled}
	if not node_type.is_empty():
		variables["nodeType"] = node_type
	return await _session.request("ExecSetEnabled", variables)


## Saves and stops the running instances of a type; each starts again at its next call.
func restart(app_id: String, node_type: String) -> CrowdyResult:
	return await _session.request("ExecRestartType", {"appId": app_id, "nodeType": node_type})


func instances(app_id: String) -> CrowdyResult:
	return await _session.request("ExecInstances", {"appId": app_id})


## The newest lines hubs logged in the last day, down to [param max_level], an index in
## [constant LOG_LEVELS].
func logs(app_id: String, node_type := "", max_level := 3) -> CrowdyResult:
	var variables := {"appId": app_id, "maxLevel": max_level}
	if not node_type.is_empty():
		variables["nodeType"] = node_type
	return await _session.request("ExecLogs", variables)


## The platform's starter hubs, with their sources and a manifest that deploys them.
func starters(app_id: String) -> CrowdyResult:
	return await _session.request("ExecStarters", {"appId": app_id})


## Builds [param crates] and waits until it is done, which takes about a minute. Nothing goes live.
## [param progress] is called with every state of the build, the last one with the compiler's
## log. Fails with BUILD_FAILED when the crates do not compile.
func build(app_id: String, crates: Array, progress: Callable) -> CrowdyResult:
	var result := await _session.request("ExecBuild", {"input": {"appId": app_id, "crates": crates}})
	while result.ok:
		progress.call(result.data)
		if result.data.status in _FINISHED:
			break
		await (Engine.get_main_loop() as SceneTree).create_timer(build_poll_seconds).timeout
		result = await _session.request("ExecBuildStatus", {"appId": app_id, "buildId": result.data.buildId})
	if result.ok and result.data.status == "failed":
		return CrowdyResult.failure("BUILD_FAILED", "The hubs do not compile: see the build log.")
	return result


## Puts a finished build live as the app's next version, for every player at once.
func deploy(app_id: String, build_id: String, manifest: Dictionary) -> CrowdyResult:
	return await _session.request("ExecDeploy", {"input": {
		"appId": app_id, "buildId": build_id, "manifestJson": JSON.stringify(manifest),
	}})
