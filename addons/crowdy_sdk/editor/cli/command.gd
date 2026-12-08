@tool
extends RefCounted
## One operation of the command line.

## The options it must be given, and those it also takes.
var needs: Array
var takes: Array
## What it changes, as a sentence that follows "This would", with the options in braces. Empty
## for an operation that only reads.
var effect: String
## Takes the options, a Dictionary of Strings, and is a coroutine that answers a [CrowdyResult].
var run: Callable


func _init(runs: Callable, needed: Array = [], also_takes: Array = [], changes := "") -> void:
	run = runs
	needs = needed
	takes = also_takes
	effect = changes
