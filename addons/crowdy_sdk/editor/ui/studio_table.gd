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


## Selects the row whose [param field] is [param value], without [signal row_chosen].
func choose(field: String, value: Variant) -> void:
	for item in (get_root().get_children() if get_root() else []):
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
