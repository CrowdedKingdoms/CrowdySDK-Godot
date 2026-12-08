@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## The app's grids, the parts of its world with their own permissions: finding and creating
## them, and deciding who may do what on one.

const AccessApi := preload("res://addons/crowdy_sdk/editor/platform/access_api.gd")
const GridsApi := preload("res://addons/crowdy_sdk/editor/platform/grids_api.gd")
const GroupsApi := preload("res://addons/crowdy_sdk/editor/platform/groups_api.gd")

const _ALL_MEMBERS := ""
const _CHUNK_HINT := "x, y, z in chunks"
const _BAD_CORNERS := "Write both corners as three whole numbers: x, y, z."

var _access: AccessApi
var _grids: GridsApi
var _teams: GroupsApi
var _channels: GroupsApi
var _permission_keys := []
var _grid := {}

var _low: LineEdit
var _high: LineEdit
var _scan_user: LineEdit
var _table: StudioTable
var _corner1: LineEdit
var _corner2: LineEdit

var _details: VBoxContainer
var _details_title: Label
var _open: CheckList
var _limits: CheckList
var _user_id: LineEdit
var _user_keys: CheckList
## Its values are [code]{kind, id}[/code].
var _group: OptionButton
var _group_role: OptionButton
var _group_grants: StudioTable
var _group_keys: CheckList


func _init(studio_session: StudioSession, account_gates: AccountGates) -> void:
	super(studio_session, account_gates, Needs.APP)
	_access = AccessApi.new(session)
	_grids = GridsApi.new(session)
	_teams = GroupsApi.new(session, GroupsApi.TEAM)
	_channels = GroupsApi.new(session, GroupsApi.CHANNEL)

	var tabs := add_tabs(add_section("Grids"), ["Find", "New grid"])
	_build_scan(tabs[0])
	_build_creation(tabs[1])

	_details = add_section("")
	_details_title = _details.get_child(0)
	var detail_tabs := add_tabs(_details, ["Every player", "One player", "Team or channel", "Limits"])
	_build_open(detail_tabs[0])
	_build_user(detail_tabs[1])
	_build_group(detail_tabs[2])
	_build_limits(detail_tabs[3])
	add_button(add_row(_details), "Delete grid", _on_delete_pressed)


func _build_scan(tab: VBoxContainer) -> void:
	var form := add_form(tab)
	_low = form.add_text("From", _CHUNK_HINT)
	_high = form.add_text("To", _CHUNK_HINT)
	_low.text = "-16, -16, -16"
	_high.text = "16, 16, 16"
	_scan_user = form.add_text("Player", "User id to show the permissions of; yours when empty")
	add_button(add_row(tab), "Find", refresh)
	_table = add_table(tab, ["Grid", "From", "To", "The player may"])
	_table.set_column_expand_ratio(_table.columns - 1, 3)
	_table.row_chosen.connect(_show_grid)


func _build_creation(tab: VBoxContainer) -> void:
	var form := add_form(tab)
	_corner1 = form.add_text("Corner", _CHUNK_HINT)
	_corner2 = form.add_text("Opposite corner", "%s, included in the grid" % _CHUNK_HINT)
	add_button(add_row(tab), "Create grid", _on_create_pressed)


func _build_open(tab: VBoxContainer) -> void:
	_open = add_check_list(tab, "Every player of the app may")
	add_button(add_row(tab), "Save", _on_save_open_pressed)


func _build_user(tab: VBoxContainer) -> void:
	_user_id = add_form(tab).add_text("User id")
	add_button(add_row(tab), "Show what they may do", _show_user)
	_user_keys = add_check_list(tab, "The player may")
	add_note(tab, "Includes what the player may do through teams, channels and as every player. Only what was granted to the player can be revoked here.")
	var buttons := add_row(tab)
	add_button(buttons, "Grant checked", _on_user_pressed.bind(true))
	add_button(buttons, "Revoke checked", _on_user_pressed.bind(false))


func _build_group(tab: VBoxContainer) -> void:
	var form := add_form(tab)
	_group = form.add_choice("Team or channel")
	_group.item_selected.connect(func(_index: int) -> void: _show_group())
	_group_role = form.add_choice("Members with role", [_ALL_MEMBERS], ["All members"])
	_group_grants = add_table(tab, ["Role", "May now"])
	_group_keys = add_check_list(tab, "To grant or revoke")
	var buttons := add_row(tab)
	add_button(buttons, "Grant checked", _on_group_pressed.bind(true))
	add_button(buttons, "Revoke checked", _on_group_pressed.bind(false))


func _build_limits(tab: VBoxContainer) -> void:
	add_note(tab, "When any are checked, nothing else is possible on this grid, whoever grants it. When none are, there is no limit.")
	_limits = add_check_list(tab, "Only these are possible")
	add_button(add_row(tab), "Save limits", _on_save_limits_pressed)


func _load() -> bool:
	var keys := await send(_access.permission_keys)
	var teams := await send(_teams.groups) if keys.ok else keys
	var channels := await send(_channels.groups) if teams.ok else teams
	if not channels.ok:
		return false
	_permission_keys = keys.data
	var to_value := func(group: Dictionary, kind: String) -> Dictionary: return {"kind": kind, "id": group.groupId}
	var to_name := func(group: Dictionary, kind: String) -> String: return "%s %s" % [kind, group.name]
	StudioForm.fill_choice(_group,
			teams.data.map(to_value.bind(GroupsApi.TEAM)) + channels.data.map(to_value.bind(GroupsApi.CHANNEL)),
			teams.data.map(to_name.bind(GroupsApi.TEAM)) + channels.data.map(to_name.bind(GroupsApi.CHANNEL)))
	await _scan()
	return true


func _scan() -> void:
	_table.clear()
	_details.visible = false
	var low: Variant = GridsApi.parse_chunk(_low.text)
	var high: Variant = GridsApi.parse_chunk(_high.text)
	if low == null or high == null:
		show_status(_BAD_CORNERS)
		return
	var user_id := _scan_user.text.strip_edges()
	if user_id.is_empty():
		var profile := await send(func() -> CrowdyResult: return await session.identity.fetch_profile().completed)
		if not profile.ok:
			return
		user_id = profile.data.user_id
	var found := await send(_grids.scan.bind(low, high, user_id))
	if not found.ok:
		return
	_table.show_rows(found.data, func(grid: Dictionary) -> Array:
		return [grid.gridId, _text_of_chunk(grid.lowChunk), _text_of_chunk(grid.highChunk), grid.permissionKeys])
	_table.choose("gridId", _grid.get("gridId", ""))
	await _show_grid(_table.chosen())


func _text_of_chunk(chunk: Dictionary) -> String:
	return "%s, %s, %s" % [chunk.x, chunk.y, chunk.z]


func _on_create_pressed() -> void:
	var corner1: Variant = GridsApi.parse_chunk(_corner1.text)
	var corner2: Variant = GridsApi.parse_chunk(_corner2.text)
	if corner1 == null or corner2 == null:
		show_status(_BAD_CORNERS)
		return
	var created := await change(_grids.create.bind(corner1, corner2), "Created the grid.")
	if created.ok:
		show_status("Created grid %s." % created.data)


# --- The chosen grid ------------------------------------------------------------------------

func _show_grid(grid: Dictionary) -> void:
	_details.visible = false
	_grid = grid
	if grid.is_empty():
		return
	var open := await send(_grids.open_permissions.bind(grid.gridId))
	var limits := await send(_grids.limits.bind(grid.gridId)) if open.ok else open
	# Another may have been chosen meanwhile.
	if not limits.ok or _grid != grid:
		return
	_details.visible = true
	_details_title.text = "Grid %s" % grid.gridId
	_open.offer(_permission_keys, open.data)
	_limits.offer(_permission_keys, limits.data)
	_user_keys.offer(_permission_keys, [])
	_group_keys.offer(_permission_keys, [])
	if not _user_id.text.is_empty():
		await _show_user()
	if _grid == grid:
		await _show_group()


func _on_save_open_pressed() -> void:
	var grid_id: String = _grid.gridId
	var keys := _open.checked_values()
	var effect := "Every player of app %s may do this on grid %s: %s." % [session.app_id, grid_id, ", ".join(keys)]
	if keys.is_empty():
		effect = "Players may do on grid %s only what they are granted themselves or through a team or channel." % grid_id
	if await confirm("Save what every player may do", effect, "Save"):
		await change(_grids.set_open_permissions.bind(grid_id, keys), "Saved.")


func _on_save_limits_pressed() -> void:
	var grid_id: String = _grid.gridId
	var keys := _limits.checked_values()
	var effect := "Removes the limits of grid %s." % grid_id
	if not keys.is_empty():
		effect = "Players lose everything on grid %s at once except: %s." % [grid_id, ", ".join(keys)]
	if await confirm("Save limits", effect, "Save limits"):
		await change(_grids.set_limits.bind(grid_id, keys), "Saved.")


func _on_delete_pressed() -> void:
	var grid_id: String = _grid.gridId
	if await confirm("Delete grid %s" % grid_id, "Deletes the grid and every permission granted on it. This cannot be undone.", "Delete grid"):
		await change(_grids.delete.bind(grid_id), "Deleted.")


func _show_user() -> void:
	var grid := _grid
	var user_id := _user_id.text.strip_edges()
	var result := await send(_grids.user_permissions.bind(grid.gridId, user_id))
	if result.ok and _grid == grid and _user_id.text.strip_edges() == user_id:
		_user_keys.check(result.data)


func _on_user_pressed(granting: bool) -> void:
	var user_id := _user_id.text.strip_edges()
	var keys := _user_keys.checked_values()
	var operation := _grids.grant_to_user if granting else _grids.revoke_from_user
	await _change_grant(granting, "player %s" % user_id, keys, operation.bind(_grid.gridId, user_id, keys))


func _show_group() -> void:
	if StudioForm.choice(_group) == null:
		return
	var grid := _grid
	var group: Dictionary = StudioForm.choice(_group)
	var api := _teams if group.kind == GroupsApi.TEAM else _channels
	var roles := await send(api.roles.bind(group.id))
	var grants := await send(_grids.group_grants.bind(grid.gridId, group.id)) if roles.ok else roles
	if not grants.ok or _grid != grid or StudioForm.choice(_group) != group:
		return
	var names := {_ALL_MEMBERS: "All members"}
	for role: Dictionary in roles.data:
		names[role.groupRoleId] = role.roleName
	StudioForm.fill_choice(_group_role, names.keys(), names.values())
	_group_grants.show_rows(grants.data, func(grant: Dictionary) -> Array:
		return [names.get(StudioTable.text_of(grant.groupRoleId), grant.groupRoleId), grant.permissionKey])


func _on_group_pressed(granting: bool) -> void:
	if StudioForm.choice(_group) == null:
		show_status("Create a team or a channel first.")
		return
	var group: Dictionary = StudioForm.choice(_group)
	var keys := _group_keys.checked_values()
	var operation := _grids.grant_to_group if granting else _grids.revoke_from_group
	await _change_grant(granting, "%s (%s)" % [_group.text, _group_role.text], keys,
			operation.bind(_grid.gridId, group.id, keys, StudioForm.choice(_group_role)))


func _change_grant(granting: bool, who: String, keys: Array, operation: Callable) -> void:
	if keys.is_empty():
		show_status("Check at least one permission.")
		return
	var action := "Grant" if granting else "Revoke"
	if await confirm("%s on grid %s" % [action, _grid.gridId], "%s for %s: %s." % [action, who, ", ".join(keys)], action):
		await change(operation, "Done.")
