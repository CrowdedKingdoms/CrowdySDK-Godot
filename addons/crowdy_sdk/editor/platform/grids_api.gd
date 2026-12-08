@tool
extends RefCounted
## An app's grids: boxes of the world's chunks with their own permissions. They are calls on the
## app's own data, so they work on the session's app. Every method is a coroutine that answers a
## [CrowdyResult] whose data is what the platform sends.

const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")

const _NO_ERROR := "NO_ERROR"

var _session: StudioSession


## The chunk written as "x, y, z" in [param text]; null when it is not three whole numbers.
static func parse_chunk(text: String) -> Variant:
	var parts := Array(text.split(",")).map(func(part: String) -> String: return part.strip_edges())
	if parts.size() != 3 or not parts.all(func(part: String) -> bool: return part.is_valid_int()):
		return null
	return Vector3i(parts[0].to_int(), parts[1].to_int(), parts[2].to_int())


func _init(session: StudioSession) -> void:
	_session = session


## The grids between two corners, in chunks, with what [param user_id] may do on each:
## [code]{gridId, lowChunk, highChunk, permissionKeys}[/code].
func scan(low: Vector3i, high: Vector3i, user_id: String) -> CrowdyResult:
	return await _send("NearbyGridPermissions", {"input": {
		"userId": user_id, "lowChunk": _chunk(low), "highChunk": _chunk(high),
	}})


## Makes a grid of the chunks between two corners, both included. Answers its id.
func create(corner1: Vector3i, corner2: Vector3i) -> CrowdyResult:
	var result := await _send("CreateGrid", {"input": {"corner1": _chunk(corner1), "corner2": _chunk(corner2)}})
	var refused := _refusal_in(result)
	return refused if refused else CrowdyResult.success(result.data.grid.grid_id)


func delete(grid_id: String) -> CrowdyResult:
	var result := await _send("DeleteGrid", {"input": {"gridId": grid_id}})
	var refused := _refusal_in(result)
	return refused if refused else result


## The only permissions that can be had on a grid; empty when every one can.
func limits(grid_id: String) -> CrowdyResult:
	return _keys_in(await _send("GridPermissionLimits", {"gridId": grid_id}))


## Replaces [method limits]. Players lose at once what is no longer among them.
func set_limits(grid_id: String, keys: Array) -> CrowdyResult:
	return _keys_in(await _send("SetGridPermissionLimits", {"input": {"gridId": grid_id, "permissionKeys": keys}}))


## What every player of the app may do on a grid.
func open_permissions(grid_id: String) -> CrowdyResult:
	return _keys_in(await _send("GridOpenPermissions", {"gridId": grid_id}))


## Replaces [method open_permissions].
func set_open_permissions(grid_id: String, keys: Array) -> CrowdyResult:
	return _keys_in(await _send("SetGridOpenPermissions", {"input": {"gridId": grid_id, "permissionKeys": keys}}))


## What one player may do on a grid, from every source.
func user_permissions(grid_id: String, user_id: String) -> CrowdyResult:
	return _keys_in(await _send("GridUserPermissions", {"gridId": grid_id, "userId": user_id}))


func grant_to_user(grid_id: String, user_id: String, keys: Array) -> CrowdyResult:
	return _keys_in(await _send("GrantGridPermissions", {"input": {"gridId": grid_id, "userId": user_id, "permissionKeys": keys}}))


## Takes back what was granted to the player. What they have from a group or an open grid stays.
func revoke_from_user(grid_id: String, user_id: String, keys: Array) -> CrowdyResult:
	return _keys_in(await _send("RevokeGridPermissions", {"input": {"gridId": grid_id, "userId": user_id, "permissionKeys": keys}}))


## What a team or channel was granted: [code]{groupRoleId, permissionKey}[/code] each, where
## groupRoleId is null for all its members.
func group_grants(grid_id: String, group_id: String) -> CrowdyResult:
	return await _send("GridGroupGrants", {"gridId": grid_id, "groupId": group_id})


## Grants to the members of a team or channel, or only to those with the role [param role_id].
func grant_to_group(grid_id: String, group_id: String, keys: Array, role_id := "") -> CrowdyResult:
	return await _send("AssignGroupToGrid", {"input": _group_input(grid_id, group_id, keys, role_id)})


## Takes back what [method grant_to_group] granted, for the same role.
func revoke_from_group(grid_id: String, group_id: String, keys: Array, role_id := "") -> CrowdyResult:
	return await _send("RevokeGroupFromGrid", {"input": _group_input(grid_id, group_id, keys, role_id)})


func _group_input(grid_id: String, group_id: String, keys: Array, role_id: String) -> Dictionary:
	var input := {"gridId": grid_id, "groupId": group_id, "permissionKeys": keys}
	if not role_id.is_empty():
		input["groupRoleId"] = role_id
	return input


## Sends [param operation] with the app's id where it takes it: in its input when it has one.
func _send(operation: String, variables: Dictionary) -> CrowdyResult:
	variables.get("input", variables)["appId"] = _session.app_id
	return await _session.request_in_app(operation, variables)


func _chunk(position: Vector3i) -> Dictionary:
	return {"x": str(position.x), "y": str(position.y), "z": str(position.z)}


## Creating and deleting answer a refusal as data: this makes it the failure other calls have.
func _refusal_in(result: CrowdyResult) -> CrowdyResult:
	if not result.ok:
		return result
	if result.data.error != _NO_ERROR:
		return CrowdyResult.failure(result.data.error, result.data.error.capitalize())
	return null


func _keys_in(result: CrowdyResult) -> CrowdyResult:
	return CrowdyResult.success(result.data.permissionKeys) if result.ok else result
