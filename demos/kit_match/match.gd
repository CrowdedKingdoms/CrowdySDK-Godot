extends Control
## Kit Match: two players find each other in a matchmaking queue, meet in the game session the
## match names, ready up, and take turns scoring 0 to 3 points until the session hub names a
## winner. Everything shown comes from the hubs (the queue's place, the session's state), so
## both instances always agree on whose turn it is and who won.

## The matchmaker queue both instances join.
const QUEUE_NAME := "ranked"
## The most points one move scores (the session starter's rule).
const MAX_POINTS := 3

var _queue: CrowdyMatchQueue
## Whether the proposed match was accepted: the place stays "proposed" until the opponent
## accepts too, and the watch reports it again meanwhile.
var _accepted := false
## The session the match named; null until then.
var _session: CrowdyKitSession

@onready var _status: Label = %Status
@onready var _details: Label = %Details
@onready var _find_button: Button = %FindButton
@onready var _ready_button: Button = %ReadyButton
@onready var _start_button: Button = %StartButton
@onready var _points: HBoxContainer = %Points


func _ready() -> void:
	_queue = Crowdy.kit.queue(QUEUE_NAME)
	_queue.place_changed.connect(_on_place_changed)
	_queue.matched.connect(_on_matched)
	for points in MAX_POINTS + 1:
		var button := Button.new()
		button.text = "+%d" % points
		button.theme_type_variation = &"LargeButton"
		button.pressed.connect(_on_points_pressed.bind(points))
		_points.add_child(button)
	_status.text = "Press Find match. Start a second instance with another account to play."
	_show_state({})


func _on_find_button_pressed() -> void:
	_find_button.disabled = true
	_status.text = "Joining the queue..."
	var joined: CrowdyResult = await _queue.join().completed
	if not _report(joined, "Could not join the queue"):
		_find_button.disabled = false
		return
	# The queue never names its players on its topic, so a waiting player asks for its place.
	_queue.watch()


func _on_place_changed(place: Dictionary) -> void:
	match place.get("state", "idle"):
		"queued":
			_accepted = false
			_status.text = "Waiting for an opponent..."
		"proposed":
			if not _accepted:
				_accepted = true
				_status.text = "Opponent found. Waiting for them to accept..."
				_report(await _queue.accept().completed, "Could not accept the match")
		"idle":
			_accepted = false
			_find_button.disabled = false


func _on_matched(session_key: String) -> void:
	_queue.unwatch()
	_status.text = "Matched. Joining the game..."
	_session = Crowdy.kit.session(session_key)
	_session.state_changed.connect(_show_state)
	if not _report(await _session.watch().completed, "Could not watch the game"):
		return
	if _report(await _session.join().completed, "Could not join the game"):
		_status.text = "In the lobby. Press Ready."


func _on_ready_button_pressed() -> void:
	_report(await _session.ready(true).completed, "Could not ready up")


func _on_start_button_pressed() -> void:
	_report(await _session.start_game().completed, "Could not start the game")


func _on_points_pressed(points: int) -> void:
	_report(await _session.act({"points": points}).completed, "Move refused")


func _on_back_button_pressed() -> void:
	# Leave first, so the queue and the session do not keep a player who is gone.
	if _session:
		await _session.leave().completed
	elif _queue.get_place().get("state", "idle") != "idle":
		await _queue.leave().completed
	MainMenu.open(get_tree())


func _show_state(state: Dictionary) -> void:
	var phase: String = state.get("phase", "")
	var me := Crowdy.kit.get_player_id()
	var ready_players: Array = state.get("ready", [])
	_find_button.visible = _session == null
	_ready_button.visible = phase == "lobby" and not ready_players.has(me)
	_start_button.visible = phase == "lobby" and state.get("host") == me
	_points.visible = phase == "playing"
	for button: Button in _points.get_children():
		button.disabled = not _session.is_my_turn() if _session else true
	_details.text = _describe(state, me)
	if state.get("winner") != null:
		_status.text = "You won!" if state.winner == me else "You lost."
	elif phase == "playing":
		_status.text = "Your turn: score 0 to 3 points." if _session.is_my_turn() else "Opponent's turn..."


func _describe(state: Dictionary, me: int) -> String:
	if state.is_empty():
		return ""
	var lines := PackedStringArray(["Phase: %s   Round: %s" % [state.get("phase"), state.get("round", 0)]])
	var scores: Dictionary = state.get("scores", {})
	for player in state.get("players", []):
		var label := "You" if player == me else "Player %s" % player
		# Score keys are player ids, which arrive as text.
		lines.append("%s: %s points" % [label, scores.get(str(player), 0)])
	return "\n".join(lines)


## Shows a failed result as the status line; true when it succeeded.
func _report(result: CrowdyResult, action: String) -> bool:
	if not result.ok:
		_status.text = "%s: %s (%s)" % [action, result.error_message, result.error_code]
	return result.ok
