@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_table.gd"
## A list to check any number of values in, such as permission keys.


func _init(title: String) -> void:
	super([title])


## Offers [param values], shown as [param names] or as they are, with those in [param checked_ones]
## checked. A checked value that is not offered is added, so that saving the list cannot lose it.
func offer(values: Array, checked_ones: Array, names: Array = []) -> void:
	var rows := []
	for i in values.size():
		rows.append({"value": values[i], "name": names[i] if i < names.size() else values[i]})
	for value: Variant in checked_ones:
		if value not in values:
			rows.append({"value": value, "name": value})
	show_rows(rows, func(row: Dictionary) -> Array: return [row.name])
	check(checked_ones)


## Checks [param values] and nothing else.
func check(values: Array) -> void:
	add_checks(func(row: Dictionary) -> bool: return row.value in values)


func checked_values() -> Array:
	return checked().map(func(row: Dictionary) -> Variant: return row.value)
