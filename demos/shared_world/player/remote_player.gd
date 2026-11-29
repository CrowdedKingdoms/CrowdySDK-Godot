class_name RemotePlayer
extends Player
## Another player, driven by the states the realtime session receives. Updates arrive a few
## times a second, so the body eases toward the latest one instead of jumping to it. Their voice
## plays from their body, so it fades with distance.

## How quickly the body catches up with the latest received state.
const SMOOTHING := 15.0
## How long the talking icon stays after the last voice frame, in seconds.
const TALKING_ICON_HOLD := 0.3

var _target_position: Vector3
var _target_yaw: float
var _has_target := false

@onready var name_tag: Label3D = $NameTag
@onready var talking_icon: Label3D = $TalkingIcon
@onready var voice: AudioStreamPlayer3D = $Voice

var _voice_playback: AudioStreamGeneratorPlayback
var _talking_icon_left := 0.0


func _ready() -> void:
	voice.play()
	_voice_playback = voice.get_stream_playback()


## Plays one frame of this player's voice, as [signal CrowdyGameSession.voice_received] delivers
## it (the Voice stream's mix rate is [constant CrowdyGameSession.VOICE_SAMPLE_RATE]).
func play_voice(samples: PackedVector2Array) -> void:
	# A full buffer means playback fell behind; dropping the frame catches up.
	if _voice_playback.get_frames_available() >= samples.size():
		_voice_playback.push_buffer(samples)
	_talking_icon_left = TALKING_ICON_HOLD
	talking_icon.show()


func _process(delta: float) -> void:
	if talking_icon.visible:
		_talking_icon_left -= delta
		talking_icon.visible = _talking_icon_left > 0.0


func apply_state(bytes: PackedByteArray) -> void:
	var decoded := Player.decode_state(bytes)
	if decoded.is_empty():
		push_warning("Ignoring a remote player state of %d bytes." % bytes.size())
		return
	_target_position = decoded.position
	_target_yaw = decoded.yaw
	if not _has_target:
		_has_target = true
		global_position = _target_position
		rotation.y = _target_yaw
	state = decoded.state
	update_model_animation(0.0)
	if player_name != decoded.name:
		player_name = decoded.name
		name_tag.text = player_name


func _physics_process(delta: float) -> void:
	if not _has_target:
		return
	var weight := minf(1.0, SMOOTHING * delta)
	global_position = global_position.lerp(_target_position, weight)
	rotation.y = lerp_angle(rotation.y, _target_yaw, weight)
