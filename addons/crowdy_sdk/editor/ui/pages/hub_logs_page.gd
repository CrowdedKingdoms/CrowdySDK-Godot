@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## What the app's hubs logged in the last day, newest first.

const ComputeApi := preload("res://addons/crowdy_sdk/editor/platform/compute_api.gd")

const _ALL := ""

var _compute: ComputeApi
var _type: OptionButton
var _level: OptionButton
var _lines: StudioTable


func _init(studio_session: StudioSession, account_gates: AccountGates) -> void:
	super(studio_session, account_gates, Needs.APP)
	_compute = ComputeApi.new(session)
	var logs := add_section("Hub logs")
	var filters := add_form(logs)
	_type = filters.add_choice("Type", [_ALL], ["All"])
	_level = filters.add_choice("Level", range(ComputeApi.LOG_LEVELS.size()),
			["Errors", "Warnings and errors", "Info and above", "Everything"])
	_level.select(_level.item_count - 1)
	_type.item_selected.connect(func(_index: int) -> void: refresh())
	_level.item_selected.connect(func(_index: int) -> void: refresh())
	_lines = add_table(logs, ["Time (UTC)", "Level", "Type", "Key", "Line"])
	_lines.set_column_expand_ratio(_lines.columns - 1, 4)


func _load() -> bool:
	var type: String = StudioForm.choice(_type)
	var answers := await send_all([
		_compute.versions.bind(session.app_id),
		_compute.logs.bind(session.app_id, type, StudioForm.choice(_level)),
	])
	if not answers.ok:
		return false
	var types := ComputeApi.types_of(ComputeApi.active_of(answers.data[0])).keys()
	StudioForm.fill_choice(_type, [_ALL] + types, ["All"] + types)
	if StudioForm.choice(_type) != type:
		# The app has no such type now, so all are chosen and these lines are not theirs.
		refresh()
	_lines.show_rows(answers.data[1], func(line: Dictionary) -> Array:
		return [StudioTable.time_of(line.at), ComputeApi.LOG_LEVELS[line.level], line.nodeType, line.key, line.text])
	return true
