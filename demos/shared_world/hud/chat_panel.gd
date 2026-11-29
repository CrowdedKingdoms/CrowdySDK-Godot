class_name ChatPanel
extends Control
## The chat box: the recent messages, and an input line that Enter opens. It only shows and takes
## text; the world sends and receives it.

## The player sent a line (never empty).
signal message_submitted(text: String)
## The input line opened or closed. While it is open, typed keys belong to it.
signal typing_changed(typing: bool)

## Messages kept in the list; older ones are dropped.
const MAX_MESSAGES := 50
const NOTICE_COLOR := Color(1.0, 0.8, 0.4)

@onready var messages: RichTextLabel = %Messages
@onready var input_line: LineEdit = %Input


func _ready() -> void:
	input_line.hide()
	input_line.text_submitted.connect(_on_input_submitted)


func is_typing() -> bool:
	return input_line.visible


## Adds a message from [param sender].
func add_message(sender: String, text: String) -> void:
	messages.push_bold()
	messages.add_text(sender)
	messages.pop()
	messages.add_text(": " + text)
	_end_line()


## Adds a line from the game itself, such as a refused send.
func add_notice(text: String) -> void:
	messages.push_color(NOTICE_COLOR)
	messages.add_text(text)
	messages.pop()
	_end_line()


func _unhandled_key_input(event: InputEvent) -> void:
	# Enter opens the input line; the line itself takes the Enter that sends.
	if not is_typing() and _is_key(event, [KEY_ENTER, KEY_KP_ENTER]):
		_set_typing(true)
		get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	# Esc closes the input line before the player's Esc (back to the menu) sees it.
	if is_typing() and _is_key(event, [KEY_ESCAPE]):
		input_line.clear()
		_set_typing(false)
		get_viewport().set_input_as_handled()


func _on_input_submitted(text: String) -> void:
	input_line.clear()
	_set_typing(false)
	if not text.strip_edges().is_empty():
		message_submitted.emit(text.strip_edges())


func _set_typing(typing: bool) -> void:
	input_line.visible = typing
	if typing:
		input_line.grab_focus()
	else:
		input_line.release_focus()
	typing_changed.emit(typing)


func _end_line() -> void:
	messages.newline()
	while messages.get_paragraph_count() > MAX_MESSAGES + 1:
		messages.remove_paragraph(0)


static func _is_key(event: InputEvent, keycodes: Array[Key]) -> bool:
	var key := event as InputEventKey
	return key != null and key.pressed and not key.echo and key.keycode in keycodes
