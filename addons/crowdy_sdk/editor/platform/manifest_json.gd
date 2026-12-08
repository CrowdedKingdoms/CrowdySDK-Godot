@tool
extends RefCounted
## Reads the JSON of ck-exec manifests.


## The object in [param text]; empty when it is not one. Whole numbers are ints: Godot reads every
## JSON number as a float and would write a limit of 64 back as 64.0, which is another type to
## the platform.
static func parse(text: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(text) != OK or json.data is not Dictionary:
		return {}
	return _with_whole_numbers(json.data)


static func _with_whole_numbers(value: Variant) -> Variant:
	if value is float and value == floorf(value):
		return int(value)
	if value is Array:
		return value.map(_with_whole_numbers)
	if value is Dictionary:
		var converted := {}
		for key: String in value:
			converted[key] = _with_whole_numbers(value[key])
		return converted
	return value
