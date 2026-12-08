@tool
extends VBoxContainer
## Base of Crowdy Studio's pages: a status line, sections to put fields in, and sending platform
## calls with their errors shown. A page loads its data in [method _load], which runs when the
## page is shown after the sign-in or the app changed, and on Refresh.

const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")
const AccountGates := preload("res://addons/crowdy_sdk/editor/ui/account_gates.gd")
const CheckList := preload("res://addons/crowdy_sdk/editor/ui/check_list.gd")
const Dialogs := preload("res://addons/crowdy_sdk/editor/ui/dialogs.gd")
const StudioForm := preload("res://addons/crowdy_sdk/editor/ui/studio_form.gd")
const StudioTable := preload("res://addons/crowdy_sdk/editor/ui/studio_table.gd")

const _GATES := ["AGE_REQUIRED", "LEGAL_ACCEPTANCE_REQUIRED"]

## What a page needs before it can load; until then it says what is missing.
enum Needs { NOTHING, SIGN_IN, APP }

signal _answered

var session: StudioSession
var gates: AccountGates

var _needs: Needs
var _status := Label.new()
var _content := VBoxContainer.new()
var _scroll := ScrollContainer.new()
var _stale := true
var _loading := false


func _init(studio_session: StudioSession, account_gates: AccountGates, needs: Needs) -> void:
	session = studio_session
	gates = account_gates
	_needs = needs
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL

	var top := add_row(self)
	_status.size_flags_horizontal = SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	top.add_child(_status)
	add_button(top, "Refresh", refresh)

	_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(_scroll)
	_content.size_flags_horizontal = SIZE_EXPAND_FILL
	_content.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.add_child(_content)

	session.sign_in_changed.connect(_start_over.bind(Needs.SIGN_IN))
	session.app_changed.connect(_start_over.bind(Needs.APP))
	visibility_changed.connect(_refresh_if_stale)


## Loads the page. While it is loading already, it loads again after that instead, so that what
## it shows last is never the answer to an earlier question.
func refresh() -> void:
	_stale = true
	if _loading:
		return
	_loading = true
	while _stale:
		_stale = false
		var missing := _missing()
		show_status(missing)
		_scroll.visible = missing.is_empty() and await _load()
	_loading = false


## Reads what the page shows and answers whether there is something to show. Pages override it.
func _load() -> bool:
	return true


# --- Building the page ----------------------------------------------------------------------

## A titled part of the page.
func add_section(title: String) -> VBoxContainer:
	var section := VBoxContainer.new()
	section.size_flags_horizontal = SIZE_EXPAND_FILL
	var heading := Label.new()
	heading.text = title
	heading.theme_type_variation = &"HeaderSmall"
	section.add_child(heading)
	_content.add_child(section)
	return section


func add_form(parent: Control) -> StudioForm:
	var form := StudioForm.new()
	parent.add_child(form)
	return form


func add_table(parent: Control, titles: PackedStringArray) -> StudioTable:
	var table := StudioTable.new(titles)
	parent.size_flags_vertical = SIZE_EXPAND_FILL
	parent.add_child(table)
	return table


## Things to check, under [param title].
func add_check_list(parent: Control, title: String) -> CheckList:
	var list := CheckList.new(title)
	parent.add_child(list)
	return list


## Tabs with [param titles], to put fields in.
func add_tabs(parent: Control, titles: PackedStringArray) -> Array[VBoxContainer]:
	var tabs := TabContainer.new()
	tabs.size_flags_vertical = SIZE_EXPAND_FILL
	parent.size_flags_vertical = SIZE_EXPAND_FILL
	parent.add_child(tabs)
	var contents: Array[VBoxContainer] = []
	for title in titles:
		var content := VBoxContainer.new()
		content.name = title
		tabs.add_child(content)
		contents.append(content)
	return contents


func add_row(parent: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	parent.add_child(row)
	return row


func add_button(parent: Control, text: String, pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(pressed)
	parent.add_child(button)
	return button


func add_note(parent: Control, text := "") -> Label:
	var note := Label.new()
	note.text = text
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(note)
	return note


# --- Talking to the platform ----------------------------------------------------------------

func show_status(text: String) -> void:
	_status.text = text


## Runs [param operation], a coroutine that answers a [CrowdyResult], and shows its error. When the
## account has to accept documents or give its age first, it asks and sends the call again.
func send(operation: Callable) -> CrowdyResult:
	show_status("Working...")
	var result: CrowdyResult = await operation.call()
	if result.error_code in _GATES and await gates.pass_gate(self, result):
		result = await operation.call()
	show_status("" if result.ok else "%s (%s)" % [result.error_message, result.error_code])
	return result


## [method send] for several reads that do not need each other's answers. They are sent together, so
## they take as long as the slowest one. Its data is an array with the data of each, in order; it
## fails as the first of them that failed.
func send_all(operations: Array[Callable]) -> CrowdyResult:
	return await send(_call_all.bind(operations))


## [method send] for a change: says [param done] and reloads the page when it succeeded.
func change(operation: Callable, done: String) -> CrowdyResult:
	var result := await send(operation)
	if result.ok:
		await refresh()
		if _status.text.is_empty():
			show_status(done)
	return result


func confirm(title: String, text: String, action: String) -> bool:
	return await Dialogs.confirm(self, title, text, action)


func _call_all(operations: Array[Callable]) -> CrowdyResult:
	var results: Array[CrowdyResult] = []
	results.resize(operations.size())
	var keep_result := func(index: int) -> void:
		results[index] = await operations[index].call()
		_answered.emit()
	for i in operations.size():
		keep_result.call(i)
	while null in results:
		await _answered
	for result in results:
		if not result.ok:
			return result
	return CrowdyResult.success(results.map(func(result: CrowdyResult) -> Variant: return result.data))


func _missing() -> String:
	if _needs != Needs.NOTHING and not session.is_signed_in():
		return "Sign in on the Setup page first."
	if _needs == Needs.APP and session.app_id.is_empty():
		return "Choose an app on the Apps page first."
	return ""


## The sign-in or the app changed. What the page shows may belong to the earlier one, so it is
## hidden until it has loaded again.
func _start_over(changed: Needs) -> void:
	if _needs >= changed:
		_scroll.visible = false
	_stale = true
	_refresh_if_stale()


func _refresh_if_stale() -> void:
	if _stale and is_visible_in_tree():
		refresh()
