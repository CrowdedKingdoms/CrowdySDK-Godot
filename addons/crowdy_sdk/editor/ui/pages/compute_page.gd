@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## The app's hubs as they run now: their state, the switches, and going back to another version.

const ComputeApi := preload("res://addons/crowdy_sdk/editor/platform/compute_api.gd")

var _compute: ComputeApi
var _app_state: Label
var _switch_app: Button
var _types: StudioTable
var _switch_type: Button
var _restart_type: Button
var _versions: StudioTable
var _activate: Button
var _status_data := {}


func _init(studio_session: StudioSession, account_gates: AccountGates) -> void:
	super(studio_session, account_gates, Needs.APP)
	_compute = ComputeApi.new(session)

	var app := add_section("Hubs")
	_app_state = add_note(app)
	_types = add_table(app, ["Type", "Kind", "Parent", "Players can call it", "State"])
	_types.row_chosen.connect(func(_row: Dictionary) -> void: _update_buttons())
	var type_buttons := add_row(app)
	_switch_type = add_button(type_buttons, "Switch off", _on_switch_type_pressed)
	_restart_type = add_button(type_buttons, "Restart", _on_restart_pressed)
	_switch_app = add_button(type_buttons, "Switch all hubs off", _on_switch_app_pressed)

	var versions := add_section("Versions")
	_versions = add_table(versions, ["Version", "Deployed", "By", "Types", "State"])
	_versions.row_chosen.connect(func(_row: Dictionary) -> void: _update_buttons())
	_activate = add_button(add_row(versions), "Activate", _on_activate_pressed)


func _load() -> bool:
	var status := await send(_compute.status.bind(session.app_id))
	if not status.ok:
		return false
	var versions := await send(_compute.versions.bind(session.app_id))
	if not versions.ok:
		return false
	_status_data = status.data
	_app_state.text = _describe_app()
	var types := ComputeApi.types_of(ComputeApi.active_of(versions.data))
	_types.show_rows(types.keys().map(func(type: String) -> Dictionary: return {"name": type, "entry": types[type]}),
		func(row: Dictionary) -> Array:
			return [row.name, row.entry.get("kind"), row.entry.get("parent"),
					"Yes" if row.entry.get("client", false) else "No", "Off" if _is_off(row.name) else "On"])
	_versions.show_rows(versions.data, func(version: Dictionary) -> Array:
		return [version.version, StudioTable.time_of(version.createdAt), version.createdBy, version.types,
				"Active" if version.active else ""])
	_update_buttons()
	return true


func _describe_app() -> String:
	if _status_data.activeVersion == null:
		return "This app has no hubs yet. Deploy some on the Deploy hubs page."
	var parts := PackedStringArray(["Version %s is active." % _status_data.activeVersion])
	if _status_data.disabled:
		parts.append("All hubs are switched off.")
	if _status_data.budgetPaused:
		parts.append("Paused by the platform: %s." % StudioTable.text_of(_status_data.budgetPauseReason).replace("_", " "))
	if _status_data.instances != null:
		parts.append("%s instances run, using %s MB." % [_status_data.instances, StudioTable.text_of(_status_data.reservedMb)])
	return " ".join(parts)


func _update_buttons() -> void:
	var type := _types.chosen()
	_switch_type.disabled = type.is_empty()
	_restart_type.disabled = type.is_empty()
	_switch_type.text = "Switch on" if not type.is_empty() and _is_off(type.name) else "Switch off"
	_switch_app.disabled = _status_data.activeVersion == null
	_switch_app.text = "Switch all hubs on" if _status_data.disabled else "Switch all hubs off"
	_activate.disabled = _versions.chosen().is_empty() or _versions.chosen().active


func _is_off(type: String) -> bool:
	return type in _status_data.disabledTypes


func _on_switch_type_pressed() -> void:
	var type: String = _types.chosen().name
	await _switch(_is_off(type), type, "%s hubs" % type)


func _on_switch_app_pressed() -> void:
	await _switch(_status_data.disabled, "", "all hubs")


func _switch(on: bool, type: String, what: String) -> void:
	var app_id := session.app_id
	var action := "Switch on" if on else "Switch off"
	var effect := "Players can call them again." if on else "They stop for every player of app %s until switched on again." % app_id
	if await confirm("%s %s" % [action, what], effect, action):
		await change(_compute.set_enabled.bind(app_id, on, type), "Done.")


func _on_restart_pressed() -> void:
	var app_id := session.app_id
	var type: String = _types.chosen().name
	if await confirm("Restart %s" % type, "Saves and stops the running %s hubs of app %s. Each starts again at its next call; players may notice a pause." % [type, app_id], "Restart"):
		await change(_compute.restart.bind(app_id, type), "Restarted.")


func _on_activate_pressed() -> void:
	var app_id := session.app_id
	var version: int = _versions.chosen().version
	if await confirm("Activate version %d" % version, "Every player of app %s gets version %d of the hubs at once. Hubs whose type it does not have stop; their saved state is kept." % [app_id, version], "Activate"):
		await change(_compute.activate.bind(app_id, version), "Version %d is active." % version)
