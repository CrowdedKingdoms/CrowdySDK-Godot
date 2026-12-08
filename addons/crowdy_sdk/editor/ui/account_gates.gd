@tool
extends RefCounted
## What the platform asks of an account before it may manage or enter apps: its age, the
## developer documents, and the documents of the app's players. Each is asked for when a call is
## refused for it; nothing is accepted without the developer ticking the box.

const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")
const AppsApi := preload("res://addons/crowdy_sdk/editor/platform/apps_api.gd")
const Dialogs := preload("res://addons/crowdy_sdk/editor/ui/dialogs.gd")
const StudioForm := preload("res://addons/crowdy_sdk/editor/ui/studio_form.gd")

const ADULT_AGE := 18

var _session: StudioSession
var _apps: AppsApi
## A dialog is open. Another page refused for the same reason does not open a second one.
var _asking := false


func _init(session: StudioSession) -> void:
	_session = session
	_apps = AppsApi.new(session)


## Asks the developer for what [param refused] was missing. True when it was given, so the call
## is worth sending again.
func pass_gate(parent: Node, refused: CrowdyResult) -> bool:
	if _asking:
		return false
	_asking = true
	var passed := false
	match refused.error_code:
		"AGE_REQUIRED":
			passed = await _ask_age(parent)
		"LEGAL_ACCEPTANCE_REQUIRED":
			var accepted := await _apps.has_accepted_developer_documents()
			if accepted.ok:
				passed = await _ask_app_documents(parent) if accepted.data else await _ask_developer_documents(parent)
	_asking = false
	return passed


func _ask_developer_documents(parent: Node) -> bool:
	var documents := await _apps.developer_documents()
	if not documents.ok:
		return false
	if not await _ask_documents(parent, "Developer terms", "Creating and managing apps needs these accepted.", documents.data):
		return false
	var recorded := await _apps.accept_developer_documents()
	if recorded.error_code == "AGE_REQUIRED" and await _ask_age(parent):
		recorded = await _apps.accept_developer_documents()
	return await _report(parent, recorded)


func _ask_app_documents(parent: Node) -> bool:
	var documents: CrowdyResult = await _session.identity.fetch_legal_documents(_session.app_id).completed
	if not documents.ok:
		return false
	if not await _ask_documents(parent, "Player terms", "Studio enters the app as your account, which needs these accepted.", documents.data):
		return false
	return await _report(parent, await _session.identity.accept_legal_documents(_session.app_id).completed)


func _ask_documents(parent: Node, title: String, reason: String, documents: Array) -> bool:
	var dialog := _make_dialog(title, "Accept")
	var content: VBoxContainer = dialog.get_child(0)
	_add_text(content, reason)
	for document: Dictionary in documents:
		var link := LinkButton.new()
		link.text = document.title
		link.uri = document.url
		content.add_child(link)
	var agreed := CheckBox.new()
	agreed.text = "I have read and accept these documents."
	content.add_child(agreed)
	dialog.get_ok_button().disabled = true
	agreed.toggled.connect(func(on: bool) -> void: dialog.get_ok_button().disabled = not on)
	var accepted := await Dialogs.ask(parent, dialog)
	dialog.queue_free()
	return accepted


func _ask_age(parent: Node) -> bool:
	var dialog := _make_dialog("About you", "Save")
	var content: VBoxContainer = dialog.get_child(0)
	_add_text(content, "The platform needs the month you were born and the country you live in. This cannot be changed later, so check it before saving. Developers must be %d or older." % ADULT_AGE)
	var today := Time.get_date_dict_from_system()
	var form := StudioForm.new()
	content.add_child(form)
	var year := form.add_number("Year of birth", today.year - 120, today.year)
	year.value = today.year
	var month := form.add_number("Month of birth", 1, 12)
	var country := form.add_text("Country", "Two letters, such as US")
	country.max_length = 2
	# The platform deletes the account of a child: a year left wrong must not get that far.
	var check := func(_changed: Variant = null) -> void:
		var months: int = (today.year - int(year.value)) * 12 + int(today.month) - int(month.value)
		dialog.get_ok_button().disabled = months <= ADULT_AGE * 12 or country.text.strip_edges().length() != 2
	year.value_changed.connect(check)
	month.value_changed.connect(check)
	country.text_changed.connect(check)
	check.call()

	var saved := await Dialogs.ask(parent, dialog)
	var birth_date := "%04d-%02d-01" % [year.value, month.value]
	var country_code := country.text
	dialog.queue_free()
	return saved and await _report(parent, await _session.identity.record_player_age(birth_date, country_code).completed)


func _make_dialog(title: String, action: String) -> ConfirmationDialog:
	var dialog := ConfirmationDialog.new()
	dialog.title = title
	dialog.ok_button_text = action
	dialog.min_size = Vector2i(480, 0)
	var content := VBoxContainer.new()
	dialog.add_child(content)
	dialog.move_child(content, 0)
	return dialog


func _add_text(parent: Control, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 440
	parent.add_child(label)


func _report(parent: Node, result: CrowdyResult) -> bool:
	if not result.ok:
		var dialog := AcceptDialog.new()
		dialog.title = "Crowdy Studio"
		dialog.dialog_text = "%s\n(%s)" % [result.error_message, result.error_code]
		await Dialogs.ask(parent, dialog)
		dialog.queue_free()
	return result.ok
