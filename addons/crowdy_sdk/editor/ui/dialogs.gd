@tool
extends RefCounted
## Asking the developer something and waiting for the answer.


## Shows [param dialog] over [param parent] and answers whether it was confirmed. The dialog is
## then removed from the tree; the caller may still read its fields, and frees it.
static func ask(parent: Node, dialog: AcceptDialog) -> bool:
	var answer := {"confirmed": false}
	dialog.confirmed.connect(func() -> void: answer.confirmed = true)
	parent.add_child(dialog)
	dialog.popup_centered()
	while dialog.visible:
		await dialog.visibility_changed
	# Godot hides the dialog first and says whether it was confirmed after that.
	await parent.get_tree().process_frame
	parent.remove_child(dialog)
	return answer.confirmed


## Asks to confirm something that changes the platform. [param action] labels the button.
static func confirm(parent: Node, title: String, text: String, action: String) -> bool:
	var dialog := ConfirmationDialog.new()
	dialog.title = title
	dialog.dialog_text = text
	dialog.dialog_autowrap = true
	dialog.min_size = Vector2i(480, 0)
	dialog.ok_button_text = action
	var confirmed := await ask(parent, dialog)
	dialog.queue_free()
	return confirmed
