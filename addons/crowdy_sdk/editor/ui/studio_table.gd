@tool
extends Tree
## A list of platform objects, one row each.

signal row_chosen(row: Dictionary)

var _titles: PackedStringArray


func _init(titles: PackedStringArray) -> void:
	_titles = titles
	columns = titles.size()
	column_titles_visible = true
	hide_root = true
	select_mode = SELECT_ROW
	size_flags_vertical = SIZE_EXPAND_FILL
	custom_minimum_size.y = 160
	for i in titles.size():
		set_column_title(i, titles[i])
		set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
	item_selected.connect(func() -> void: row_chosen.emit(chosen()))


## Shows [param rows]; [param cells_of] answers the texts of one row, a column each.
func show_rows(rows: Array, cells_of: Callable) -> void:
	clear()
	var root := create_item()
	for row: Dictionary in rows:
		var item := create_item(root)
		item.set_metadata(0, row)
		var cells: Array = cells_of.call(row)
		for i in cells.size():
			item.set_text(i, text_of(cells[i]))
			item.set_tooltip_text(i, text_of(cells[i]))


## The selected row; empty when none is.
func chosen() -> Dictionary:
	var item := get_selected()
	return item.get_metadata(0) if item else {}


## Puts a checkbox before every row, checked where [param is_checked] answers true for it.
func add_checks(is_checked: Callable) -> void:
	for item in _items():
		# Changing the kind of a cell empties it.
		var text := item.get_text(0)
		item.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		item.set_text(0, text)
		item.set_editable(0, true)
		item.set_checked(0, is_checked.call(item.get_metadata(0)))


## The rows whose checkbox is checked.
func checked() -> Array:
	return _items().filter(func(item: TreeItem) -> bool: return item.is_checked(0)) \
			.map(func(item: TreeItem) -> Dictionary: return item.get_metadata(0))


## Selects the row whose [param field] is [param value], without [signal row_chosen].
func choose(field: String, value: Variant) -> void:
	for item in _items():
		if item.get_metadata(0).get(field) == value:
			set_block_signals(true)
			item.select(0)
			set_block_signals(false)
			scroll_to_item(item)


## How a platform value reads in a cell: nothing for null, and lists with commas.
static func text_of(value: Variant) -> String:
	if value == null:
		return ""
	if value is Array or value is PackedStringArray:
		return ", ".join(value)
	return str(value)


## How a platform date and time reads in a cell, in UTC as the platform sends it.
static func time_of(value: Variant) -> String:
	return text_of(value).left(19).replace("T", " ")


func _items() -> Array[TreeItem]:
	var items: Array[TreeItem] = []
	if get_root():
		items = get_root().get_children()
	return items
