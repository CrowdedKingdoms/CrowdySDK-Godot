@tool
extends RefCounted
## The games running from the editor, and asking them for a snapshot of their Crowdy state. The
## debugger link fills it, so that a page needs no editor to show it.

## A game started or stopped.
signal changed
## A game answered [method request_snapshot].
signal snapshot_received(id: int, snapshot: Dictionary)
## Somebody asked for a snapshot of a game.
signal snapshot_requested(id: int)

## The games' ids, oldest first: the numbers of the editor's debugger sessions.
var ids: Array[int] = []


func add(id: int) -> void:
	if id not in ids:
		ids.append(id)
		changed.emit()


func remove(id: int) -> void:
	if id in ids:
		ids.erase(id)
		changed.emit()


func request_snapshot(id: int) -> void:
	snapshot_requested.emit(id)
