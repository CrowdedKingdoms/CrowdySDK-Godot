@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## Building hubs on the platform and putting them live: the platform's starters, and the
## project's own from the folder in the crowdy/hubs_dir setting.

const ComputeApi := preload("res://addons/crowdy_sdk/editor/platform/compute_api.gd")
const HubPlan := preload("res://addons/crowdy_sdk/editor/platform/hub_plan.gd")
const HubProject := preload("res://addons/crowdy_sdk/editor/platform/hub_project.gd")

const _LOG_HEIGHT := 200

var _compute: ComputeApi
var _plan: HubPlan
var _live_types: Array = []
## The finished build: [code]{app_id, build_id, types}[/code]. Empty until there is one.
var _built := {}

var _types: StudioTable
var _build: Button
var _deploy: Button
var _log := TextEdit.new()


func _init(studio_session: StudioSession, account_gates: AccountGates) -> void:
	super(studio_session, account_gates, Needs.APP)
	_compute = ComputeApi.new(session)

	var choose := add_section("1. Choose the hubs")
	add_note(choose, "A version has only the types it is deployed with: include the ones that should keep running.")
	_types = add_table(choose, ["Type", "From", "Live now", "About"])
	_types.item_edited.connect(_forget_build)

	var build := add_section("2. Build")
	add_note(build, "The platform compiles the sources. Nothing goes live yet.")
	_build = add_button(add_row(build), "Build", _on_build_pressed)
	_log.editable = false
	_log.placeholder_text = "The compiler's log appears here."
	_log.custom_minimum_size.y = _LOG_HEIGHT
	build.add_child(_log)

	var deploy := add_section("3. Deploy")
	_deploy = add_button(add_row(deploy), "Deploy", _on_deploy_pressed)


func _load() -> bool:
	_forget_build()
	_build.disabled = true
	_types.clear()
	var project: HubProject = HubProject.of_open_project()
	var pack := await send(_compute.starters.bind(session.app_id))
	if not pack.ok:
		return false
	var versions := await send(_compute.versions.bind(session.app_id))
	if not versions.ok:
		return false
	_plan = HubPlan.new(pack.data, project)
	_live_types = ComputeApi.types_of(ComputeApi.active_of(versions.data)).keys()
	_types.show_rows(_plan.available_types(), func(type: Dictionary) -> Array:
		return [type.name, type.source, "Yes" if type.name in _live_types else "", type.description])
	var wanted := _plan.default_types(_live_types)
	_types.add_checks(func(type: Dictionary) -> bool: return type.name in wanted)
	_build.disabled = false
	show_status(project.error)
	return true


func _chosen_types() -> Array:
	return _types.checked().map(func(type: Dictionary) -> String: return type.name)


func _forget_build() -> void:
	_built = {}
	_deploy.disabled = true


func _on_build_pressed() -> void:
	var types := _chosen_types()
	var problem := _plan.problem_with(types)
	if not problem.is_empty():
		show_status(problem)
		return
	var app_id := session.app_id
	_forget_build()
	_build.disabled = true
	_log.text = ""
	var result := await send(_compute.build.bind(app_id, _plan.crates(types), _show_build))
	_build.disabled = false
	# The choice may have changed while it built.
	if result.ok and session.app_id == app_id and _chosen_types() == types:
		_built = {"app_id": app_id, "build_id": result.data.buildId, "types": types}
		_deploy.disabled = false
		show_status("Built. Deploy to put it live.")


func _show_build(build: Dictionary) -> void:
	show_status("The build is %s." % build.status)
	if build.log != null:
		_log.text = build.log
		_log.scroll_vertical = _log.get_line_count()


func _on_deploy_pressed() -> void:
	var built := _built
	if not await confirm("Deploy hubs", _describe_deploy(built), "Deploy"):
		return
	# A second press while this one is sent would make a second version.
	_deploy.disabled = true
	var result := await send(_compute.deploy.bind(built.app_id, built.build_id, _plan.manifest(built.types)))
	_deploy.disabled = _built.is_empty()
	if result.ok:
		await refresh()
		show_status("Live: version %s." % result.data.version)


func _describe_deploy(built: Dictionary) -> String:
	var text := "Every player of app %s gets these hubs at once: %s." % [built.app_id, ", ".join(built.types)]
	var dropped := _live_types.filter(func(type: String) -> bool: return type not in built.types)
	if not dropped.is_empty():
		text += "\n\nThese run now and will stop: %s. Their saved state is kept." % ", ".join(dropped)
	return text + "\n\nThe Server Compute page goes back to an earlier version."
