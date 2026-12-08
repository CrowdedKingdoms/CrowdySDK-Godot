extends RefCounted
## The game's side of Crowdy Studio's Inspector page: answers the editor with what the
## [code]Crowdy[/code] autoload knows now. It runs only in a game started from the editor, and never
## sends a token.

## The editor asks with REQUEST and gets SNAPSHOT, each prefixed with the capture's name.
const CAPTURE := "crowdy"
const REQUEST := "request_snapshot"
const SNAPSHOT := "snapshot"

## The [code]Crowdy[/code] autoload.
var _crowdy: Node


func _init(crowdy: Node) -> void:
	_crowdy = crowdy


## Starts answering the editor.
func listen() -> void:
	EngineDebugger.register_message_capture(CAPTURE, _on_message)


func stop_listening() -> void:
	EngineDebugger.unregister_message_capture(CAPTURE)


## What the editor is answered: a part of the SDK to its values, and the other players' actors.
func snapshot() -> Dictionary:
	var session: CrowdyGameSession = _crowdy.session
	var state: String = ClassDB.class_get_enum_constants("CrowdyGameSession", "State")[session.get_state()]
	return {
		"identity": {"signed in": _crowdy.identity.is_signed_in()},
		"session": {
			"app": _crowdy.played_app_id,
			"state": state.trim_prefix("STATE_").to_lower(),
			"actor": session.get_actor_id(),
			"joined": session.has_joined(),
			"is host": session.is_host(),
			"host's user id": session.get_host_user_id(),
		},
		"kit": {"started": _crowdy.kit.is_started(), "player id": _crowdy.kit.get_player_id()},
		"safety": {"started": _crowdy.safety.is_started()},
		"traffic": session.get_stats(),
		"actors": session.get_remote_actors(),
	}


func _on_message(message: String, _data: Array) -> bool:
	if message != REQUEST:
		return false
	EngineDebugger.send_message("%s:%s" % [CAPTURE, SNAPSHOT], [snapshot()])
	return true
