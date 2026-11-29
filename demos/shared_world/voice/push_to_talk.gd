class_name PushToTalk
extends Node
## Sends the microphone to the players nearby while the push_to_talk action is held. The
## microphone is open only while talking: it plays into a muted bus, where an AudioEffectCapture
## hands its samples to [method CrowdyGameSession.send_voice].

## Talking started or stopped.
signal talking_changed(talking: bool)

const BUS_NAME := &"Microphone"

## False after the server refused the player's voice; see [method refuse].
var allowed := true

var _capture: AudioEffectCapture
var _microphone: AudioStreamPlayer
var _talking := false


func _ready() -> void:
	var bus := AudioServer.get_bus_index(BUS_NAME)
	if bus == -1:
		bus = AudioServer.bus_count
		AudioServer.add_bus(bus)
		AudioServer.set_bus_name(bus, BUS_NAME)
		AudioServer.add_bus_effect(bus, AudioEffectCapture.new())
	# Muted, so the player does not hear themself; the capture still sees the samples.
	AudioServer.set_bus_mute(bus, true)
	_capture = AudioServer.get_bus_effect(bus, 0)
	_microphone = AudioStreamPlayer.new()
	_microphone.stream = AudioStreamMicrophone.new()
	_microphone.bus = BUS_NAME
	add_child(_microphone)


func is_talking() -> bool:
	return _talking


## Stops talking, for when the player stops being able to (the chat line opened).
func stop() -> void:
	if not _talking:
		return
	_talking = false
	_microphone.stop()
	Crowdy.session.end_voice()
	talking_changed.emit(false)


## The server refused the player's voice: stop and do not offer it again this visit.
func refuse() -> void:
	allowed = false
	stop()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"push_to_talk", false, true) and _can_talk():
		_talking = true
		_capture.clear_buffer()
		_microphone.play()
		talking_changed.emit(true)
	elif event.is_action_released(&"push_to_talk", true):
		stop()


func _can_talk() -> bool:
	return allowed and not _talking and Crowdy.session.get_state() == CrowdyGameSession.STATE_CONNECTED


func _process(_delta: float) -> void:
	if not _talking:
		return
	var samples := _capture.get_buffer(_capture.get_frames_available())
	if Crowdy.session.send_voice(samples, AudioServer.get_mix_rate()) != OK:
		# The session stopped or is reconnecting: there is no one to talk to.
		stop()
