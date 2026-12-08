@tool
extends RefCounted
## What was typed after [code]--[/code] on the command line: [code]--op=name[/code], options as
## [code]--key=value[/code], and flags as [code]--key[/code].

const FLAG := "true"

## The options by name, without their dashes. A flag's value is [constant FLAG].
var options := {}
## What is not written as an option; empty when all is.
var error := ""


func _init(arguments: PackedStringArray) -> void:
	for argument in arguments:
		if not argument.begins_with("--") or argument.length() == 2:
			error = "%s is not an option. Write options as --name=value." % argument
			return
		var separator := argument.find("=")
		if separator < 0:
			options[argument.substr(2)] = FLAG
		else:
			options[argument.substr(2, separator - 2)] = argument.substr(separator + 1)


## Takes the option [param option_name] out of [member options].
func take(option_name: String, default := "") -> String:
	var value: String = options.get(option_name, default)
	options.erase(option_name)
	return value


## The comma-separated entries of [param text].
static func list_of(text: String) -> Array:
	return Array(text.split(",", false)).map(func(entry: String) -> String: return entry.strip_edges())
