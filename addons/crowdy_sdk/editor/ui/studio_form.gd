@tool
extends GridContainer
## A two-column form: labels on the left, the fields it makes on the right.


func _init() -> void:
	columns = 2
	size_flags_horizontal = SIZE_EXPAND_FILL


func add_text(label: String, placeholder := "", secret := false) -> LineEdit:
	var field := LineEdit.new()
	field.placeholder_text = placeholder
	field.secret = secret
	return _add(label, field)


## A list to choose one of [param values] from, shown as [param names] or as they are.
func add_choice(label: String, values: Array = [], names: Array = []) -> OptionButton:
	var field := OptionButton.new()
	fill_choice(field, values, names)
	return _add(label, field)


func add_check(label: String, checked := false) -> CheckBox:
	var field := CheckBox.new()
	field.button_pressed = checked
	return _add(label, field)


func add_number(label: String, minimum: int, maximum: int) -> SpinBox:
	var field := SpinBox.new()
	field.min_value = minimum
	field.max_value = maximum
	return _add(label, field)


## Text the user reads and can select, not edit.
func add_value(label: String) -> LineEdit:
	var field := add_text(label)
	field.editable = false
	return field


## Replaces what [param field] offers, keeping the chosen value when it is still offered.
static func fill_choice(field: OptionButton, values: Array, names: Array = []) -> void:
	var chosen: Variant = choice(field)
	field.clear()
	for i in values.size():
		field.add_item(str(names[i] if i < names.size() else values[i]))
		field.set_item_metadata(i, values[i])
	if chosen != null:
		choose(field, chosen)


## The chosen value; null when there is none.
static func choice(field: OptionButton) -> Variant:
	return field.get_selected_metadata() if field.selected >= 0 else null


static func choose(field: OptionButton, value: Variant) -> void:
	for i in field.item_count:
		if field.get_item_metadata(i) == value:
			field.select(i)


## The comma-separated entries of [param text], without empty ones.
static func list_of(text: String) -> Array:
	var entries := []
	for entry in text.split(",", false):
		if not entry.strip_edges().is_empty():
			entries.append(entry.strip_edges())
	return entries


func _add(label: String, field: Control) -> Control:
	var caption := Label.new()
	caption.text = label
	add_child(caption)
	field.size_flags_horizontal = SIZE_EXPAND_FILL
	add_child(field)
	return field
