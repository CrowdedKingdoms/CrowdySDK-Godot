extends Node3D
## The world: the local player, plus one RemotePlayer per actor of the Crowdy session, and
## proximity text and voice chat with them. Offline (no session started) it is just the local
## player.

const REMOTE_PLAYER_SCENE := preload("res://demos/shared_world/player/remote_player.tscn")
const SESSION_CONFIG := preload("res://demos/shared_world/session_config.tres")

@onready var local_player: LocalPlayer = $Player
@onready var chat: ChatPanel = $Hud/ChatPanel
@onready var talking_indicator: Label = $Hud/TalkingIndicator
@onready var push_to_talk: PushToTalk = $PushToTalk

## Actor id -> RemotePlayer.
var _remote_players := {}


func _ready() -> void:
	var session := Crowdy.session
	session.state_changed.connect(_on_session_state_changed)
	session.actor_joined.connect(_on_actor_joined)
	session.actor_updated.connect(_on_actor_updated)
	session.actor_left.connect(_on_actor_left)
	session.text_received.connect(_on_text_received)
	session.voice_received.connect(_on_voice_received)
	session.send_rejected.connect(_on_send_rejected)
	chat.message_submitted.connect(_on_chat_submitted)
	chat.typing_changed.connect(_on_chat_typing_changed)
	chat.add_notice("Press Enter to chat with the players near you, hold V to talk.")
	push_to_talk.talking_changed.connect(talking_indicator.set_visible)

	if session.get_state() == CrowdyGameSession.STATE_CONNECTED:
		_join()
	# Actors the session met before this scene was loaded.
	for actor in session.get_remote_actors():
		_on_actor_joined(actor.actor_id, actor.chunk, actor.state)
	_load_player_name()


func _physics_process(_delta: float) -> void:
	var session := Crowdy.session
	if not session.has_joined():
		return
	session.set_actor_state(local_player.encode_state())
	session.move_to_chunk(SESSION_CONFIG.world_to_chunk(local_player.global_position))


func _unhandled_input(_event: InputEvent) -> void:
	# The server releases a session after the app's idle timeout; the player's next input
	# brings it back.
	if Crowdy.session.get_state() == CrowdyGameSession.STATE_INACTIVE:
		Crowdy.session.reconnect()


func _join() -> void:
	Crowdy.session.join(SESSION_CONFIG.world_to_chunk(local_player.global_position), local_player.encode_state())


## Shows the player's gamertag to the others, when they have one.
func _load_player_name() -> void:
	if not Crowdy.identity.is_signed_in():
		return
	var profile: CrowdyResult = await Crowdy.identity.fetch_profile().completed
	if profile.ok:
		local_player.player_name = str(profile.data.gamertag)


## The name to show for [param actor_id]: its player's name, else the start of its id.
func _display_name(actor_id: String) -> String:
	var remote_player: RemotePlayer = _remote_players.get(actor_id)
	if remote_player and not remote_player.player_name.is_empty():
		return remote_player.player_name
	return actor_id.left(6)


func _on_chat_submitted(text: String) -> void:
	var sent := Crowdy.session.send_text(text)
	if sent == OK:
		# The server does not send the player's own message back.
		chat.add_message("You", text)
	elif sent == ERR_UNCONFIGURED:
		chat.add_notice("Not connected: play online to chat.")
	else:
		chat.add_notice("Could not send: %s." % error_string(sent))


func _on_chat_typing_changed(typing: bool) -> void:
	local_player.controls_enabled = not typing
	if typing:
		push_to_talk.stop()


func _on_text_received(sender_id: String, text: String) -> void:
	chat.add_message(_display_name(sender_id), text)


func _on_voice_received(sender_id: String, samples: PackedVector2Array) -> void:
	var remote_player: RemotePlayer = _remote_players.get(sender_id)
	if remote_player:
		remote_player.play_voice(samples)


func _on_send_rejected(error_code: String, send_kind: String) -> void:
	if send_kind == "text":
		chat.add_notice("Your message was refused (%s). This app may not allow text chat." % error_code)
	elif send_kind == "voice" and push_to_talk.allowed:
		# Every frame sent before the refusal arrived is refused too; tell the player once.
		push_to_talk.refuse()
		chat.add_notice("Your voice was refused (%s). Voice chat is off for this app or account." % error_code)


func _on_session_state_changed(state: CrowdyGameSession.State) -> void:
	if state == CrowdyGameSession.STATE_CONNECTED and not Crowdy.session.has_joined():
		_join()


func _on_actor_joined(actor_id: String, _chunk: Vector3i, state: PackedByteArray) -> void:
	if _remote_players.has(actor_id):
		return
	var remote_player: RemotePlayer = REMOTE_PLAYER_SCENE.instantiate()
	add_child(remote_player)
	_remote_players[actor_id] = remote_player
	remote_player.apply_state(state)


func _on_actor_updated(actor_id: String, _chunk: Vector3i, state: PackedByteArray, _server_time_ms: int) -> void:
	var remote_player: RemotePlayer = _remote_players.get(actor_id)
	if remote_player:
		remote_player.apply_state(state)


func _on_actor_left(actor_id: String) -> void:
	var remote_player: RemotePlayer = _remote_players.get(actor_id)
	if remote_player:
		remote_player.queue_free()
		_remote_players.erase(actor_id)
