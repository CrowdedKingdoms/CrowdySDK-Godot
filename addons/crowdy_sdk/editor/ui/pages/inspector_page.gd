@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## What the Crowdy autoload of a game running from the editor knows now: its sign-in, session,
## traffic, kit, and the other players' actors around it.

const RunningGames := preload("res://addons/crowdy_sdk/editor/inspector/running_games.gd")

const _NEVER := 0

var _games: RunningGames
var _game: OptionButton
var _interval: OptionButton
var _timer := Timer.new()
var _state: StudioTable
var _actors: StudioTable


func _init(studio_session: StudioSession, account_gates: AccountGates, games: RunningGames) -> void:
	super(studio_session, account_gates, Needs.NOTHING)
	_games = games
	var running := add_section("Running game")
	var form := add_form(running)
	_game = form.add_choice("Game")
	_game.item_selected.connect(func(_index: int) -> void: refresh())
	_interval = form.add_choice("Refresh", [_NEVER, 1, 2, 5], ["By hand", "Every second", "Every 2 seconds", "Every 5 seconds"])
	_interval.select(1)
	_interval.item_selected.connect(func(_index: int) -> void: _update_timer())
	_state = add_table(running, ["Part", "What", "Value"])
	_actors = add_table(add_section("Other players' actors"), ["Actor", "Chunk", "State", "Server time"])

	add_child(_timer)
	_timer.timeout.connect(refresh)
	visibility_changed.connect(_update_timer)
	games.changed.connect(_on_games_changed)
	games.snapshot_received.connect(_on_snapshot_received)


func _ready() -> void:
	_update_timer()


func _load() -> bool:
	StudioForm.fill_choice(_game, _games.ids, _games.ids.map(func(id: int) -> String: return "Game %d" % (id + 1)))
	if _games.ids.is_empty():
		_state.clear()
		_actors.clear()
		show_status("No game is running. Start one from the editor; it needs the Crowdy autoload.")
	else:
		_games.request_snapshot(StudioForm.choice(_game))
	return true


func _on_games_changed() -> void:
	_update_timer()
	if is_visible_in_tree():
		refresh()


func _update_timer() -> void:
	var seconds: int = StudioForm.choice(_interval)
	if is_visible_in_tree() and not _games.ids.is_empty() and seconds != _NEVER:
		_timer.start(seconds)
	else:
		_timer.stop()


func _on_snapshot_received(id: int, snapshot: Dictionary) -> void:
	if id != StudioForm.choice(_game):
		return
	var rows := []
	for part: String in snapshot:
		if part != "actors":
			for what: String in snapshot[part]:
				rows.append({"part": part, "what": what, "value": snapshot[part][what]})
	_state.show_rows(rows, func(row: Dictionary) -> Array:
		return [row.part.capitalize(), row.what.replace("_", " ").capitalize(), _text_of(row.value)])
	_actors.show_rows(snapshot.actors, func(actor: Dictionary) -> Array:
		return [actor.actor_id, actor.chunk, "%d bytes: %s" % [actor.state.size(), actor.state.hex_encode()], actor.server_time_ms])


func _text_of(value: Variant) -> String:
	if value is bool:
		return "Yes" if value else "No"
	return StudioTable.text_of(value)
