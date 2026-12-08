@tool
extends RefCounted
## The command line's operations on grids.

const CliArguments := preload("res://addons/crowdy_sdk/editor/cli/cli_arguments.gd")
const Command := preload("res://addons/crowdy_sdk/editor/cli/command.gd")
const GridsApi := preload("res://addons/crowdy_sdk/editor/platform/grids_api.gd")
const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")

var _session: StudioSession
var _grids: GridsApi


func _init(session: StudioSession) -> void:
	_session = session
	_grids = GridsApi.new(session)


func commands() -> Dictionary:
	return {
		"grids": Command.new(_scan, ["app", "low", "high"], ["user"]),
		"creategrid": Command.new(_create, ["app", "corner1", "corner2"], [], "create a grid from {corner1} to {corner2}"),
		"deletegrid": Command.new(func(options: Dictionary) -> CrowdyResult: return await _grids.delete(options.grid),
				["app", "grid"], [], "delete grid {grid} with every permission granted on it. It cannot be undone"),
		"gridpermissions": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _grids.user_permissions(options.grid, options.user), ["app", "grid", "user"]),
		"gridgrants": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _grids.group_grants(options.grid, options.group), ["app", "grid", "group"]),
		"grantgrid": Command.new(_grant, ["app", "grid", "keys"], ["user", "group", "role"],
				"grant {keys} on grid {grid} to the player or group given"),
		"revokegrid": Command.new(_revoke, ["app", "grid", "keys"], ["user", "group", "role"],
				"revoke {keys} on grid {grid} from the player or group given"),
		"gridlimits": Command.new(func(options: Dictionary) -> CrowdyResult: return await _grids.limits(options.grid), ["app", "grid"]),
		"setgridlimits": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _grids.set_limits(options.grid, CliArguments.list_of(options.keys)),
				["app", "grid", "keys"], [], "make [{keys}] the only permissions possible on grid {grid}; with none, every one is"),
		"gridopen": Command.new(func(options: Dictionary) -> CrowdyResult: return await _grids.open_permissions(options.grid), ["app", "grid"]),
		"setgridopen": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _grids.set_open_permissions(options.grid, CliArguments.list_of(options.keys)),
				["app", "grid", "keys"], [], "make [{keys}] what every player may do on grid {grid}"),
	}


func _scan(options: Dictionary) -> CrowdyResult:
	var low: Variant = GridsApi.parse_chunk(options.low)
	var high: Variant = GridsApi.parse_chunk(options.high)
	if low == null or high == null:
		return _bad_chunk()
	if options.has("user"):
		return await _grids.scan(low, high, options.user)
	var profile: CrowdyResult = await _session.identity.fetch_profile().completed
	return await _grids.scan(low, high, profile.data.user_id) if profile.ok else profile


func _create(options: Dictionary) -> CrowdyResult:
	var corner1: Variant = GridsApi.parse_chunk(options.corner1)
	var corner2: Variant = GridsApi.parse_chunk(options.corner2)
	return await _grids.create(corner1, corner2) if corner1 != null and corner2 != null else _bad_chunk()


func _grant(options: Dictionary) -> CrowdyResult:
	return await _change_grant(options, _grids.grant_to_user, _grids.grant_to_group)


func _revoke(options: Dictionary) -> CrowdyResult:
	return await _change_grant(options, _grids.revoke_from_user, _grids.revoke_from_group)


func _change_grant(options: Dictionary, for_user: Callable, for_group: Callable) -> CrowdyResult:
	if options.has("user") == options.has("group"):
		return CrowdyResult.failure("INVALID_ARGUMENT", "Give either --user or --group.")
	var keys := CliArguments.list_of(options.keys)
	if options.has("user"):
		return await for_user.call(options.grid, options.user, keys)
	return await for_group.call(options.grid, options.group, keys, options.get("role", ""))


func _bad_chunk() -> CrowdyResult:
	return CrowdyResult.failure("INVALID_ARGUMENT", "Write a chunk as three whole numbers: x,y,z.")
