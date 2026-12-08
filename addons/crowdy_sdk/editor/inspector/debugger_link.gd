@tool
extends EditorDebuggerPlugin
## Connects the games the editor runs to [member games], over the editor's debugger.

const InspectorReporter := preload("res://addons/crowdy_sdk/inspector_reporter.gd")
const RunningGames := preload("res://addons/crowdy_sdk/editor/inspector/running_games.gd")

var games := RunningGames.new()


func _init() -> void:
	games.snapshot_requested.connect(_on_snapshot_requested)


func _setup_session(session_id: int) -> void:
	var session := get_session(session_id)
	session.started.connect(games.add.bind(session_id))
	session.stopped.connect(games.remove.bind(session_id))


func _has_capture(capture: String) -> bool:
	return capture == InspectorReporter.CAPTURE


func _capture(message: String, data: Array, session_id: int) -> bool:
	if message != "%s:%s" % [InspectorReporter.CAPTURE, InspectorReporter.SNAPSHOT]:
		return false
	games.snapshot_received.emit(session_id, data[0])
	return true


func _on_snapshot_requested(session_id: int) -> void:
	get_session(session_id).send_message("%s:%s" % [InspectorReporter.CAPTURE, InspectorReporter.REQUEST])
