@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## The app's teams, or its channels: creating them, the rules for all of them, and the members
## and roles of one.

const GroupsApi := preload("res://addons/crowdy_sdk/editor/platform/groups_api.gd")

const _AS_IN_RULES := ""
const _MAX_LIMIT := 1000000
const _MAX_RANK := 1000

var _groups: GroupsApi
## "team" or "channel", as in a sentence.
var _noun: String
var _group := {}
## The role the role form edits; empty while it describes a new one.
var _role := {}

var _table: StudioTable
var _new_name: LineEdit
var _new_description: LineEdit
var _new_membership: OptionButton
## Channels only.
var _members_can_send: CheckBox
var _creation_policy: OptionButton
var _default_membership: OptionButton
var _max_members: SpinBox
var _max_groups: SpinBox

var _details: VBoxContainer
var _details_title: Label
var _name: LineEdit
var _description: LineEdit
var _membership: OptionButton
var _members: StudioTable
var _user_id: LineEdit
var _member_roles: CheckList
var _roles: StudioTable
var _role_name: LineEdit
var _role_rank: SpinBox
var _role_permissions: CheckList
var _save_role: Button
var _delete_role: Button


## [param kind] is [constant GroupsApi.TEAM] or [constant GroupsApi.CHANNEL].
func _init(studio_session: StudioSession, account_gates: AccountGates, kind: String) -> void:
	super(studio_session, account_gates, Needs.APP)
	_groups = GroupsApi.new(session, kind)
	_noun = kind.to_lower()
	var tabs := add_tabs(add_section("%ss" % kind), ["All %ss" % _noun, "New %s" % _noun, "Rules"])
	_table = add_table(tabs[0], ["Name", "Description", "Joining", "Status", "Id"])
	_table.row_chosen.connect(_show_group)
	_build_creation(tabs[1])
	_build_policy(tabs[2])

	_details = add_section("")
	_details_title = _details.get_child(0)
	var detail_tabs := add_tabs(_details, ["Members", "Roles", "Settings"])
	_build_members(detail_tabs[0])
	_build_roles(detail_tabs[1])
	_build_settings(detail_tabs[2])


func _build_creation(tab: VBoxContainer) -> void:
	var form := add_form(tab)
	_new_name = form.add_text("Name")
	_new_description = form.add_text("Description", "Optional")
	_new_membership = form.add_choice("Joining", [_AS_IN_RULES] + GroupsApi.MEMBERSHIP_POLICIES,
			["As in the rules"] + GroupsApi.MEMBERSHIP_POLICIES)
	if _groups.kind == GroupsApi.CHANNEL:
		_members_can_send = form.add_check("Members can write", true)
	add_button(add_row(tab), "Create %s" % _noun, _on_create_pressed)


func _build_policy(tab: VBoxContainer) -> void:
	var form := add_form(tab)
	_creation_policy = form.add_choice("Who can create %ss" % _noun, GroupsApi.CREATION_POLICIES)
	_default_membership = form.add_choice("Joining a new one", GroupsApi.MEMBERSHIP_POLICIES)
	_max_members = form.add_number("Most members (0: no limit)", 0, _MAX_LIMIT)
	_max_groups = form.add_number("Most %ss per player (0: no limit)" % _noun, 0, _MAX_LIMIT)
	add_button(add_row(tab), "Save rules", _on_save_policy_pressed)


func _build_members(tab: VBoxContainer) -> void:
	_members = add_table(tab, ["User id", "Status", "Roles", "Since (UTC)"])
	_members.row_chosen.connect(_show_member)
	_user_id = add_form(tab).add_text("User id")
	var buttons := add_row(tab)
	add_button(buttons, "Add or accept", _on_add_member_pressed)
	add_button(buttons, "Remove or refuse", _on_remove_member_pressed)
	_member_roles = add_check_list(tab, "Roles of the chosen member")
	add_button(add_row(tab), "Save roles", _on_save_member_roles_pressed)


func _build_roles(tab: VBoxContainer) -> void:
	_roles = add_table(tab, ["Name", "Rank", "Made by", "Members with it may"])
	_roles.set_column_expand_ratio(_roles.columns - 1, 3)
	_roles.row_chosen.connect(_edit_role)
	add_button(add_row(tab), "New role", _edit_role.bind({}))
	var form := add_form(tab)
	_role_name = form.add_text("Name")
	_role_rank = form.add_number("Rank", 0, _MAX_RANK)
	_role_permissions = add_check_list(tab, "Members with it may")
	var buttons := add_row(tab)
	_save_role = add_button(buttons, "Save role", _on_save_role_pressed)
	_delete_role = add_button(buttons, "Delete role", _on_delete_role_pressed)


func _build_settings(tab: VBoxContainer) -> void:
	var form := add_form(tab)
	_name = form.add_text("Name")
	_description = form.add_text("Description")
	_membership = form.add_choice("Joining", GroupsApi.MEMBERSHIP_POLICIES)
	var buttons := add_row(tab)
	add_button(buttons, "Save %s" % _noun, _on_save_pressed)
	add_button(buttons, "Delete %s" % _noun, _on_delete_pressed)


func _load() -> bool:
	var groups := await send(_groups.groups)
	var policy := await send(_groups.policy) if groups.ok else groups
	if not policy.ok:
		return false
	StudioForm.choose(_creation_policy, policy.data.creationPolicy)
	StudioForm.choose(_default_membership, policy.data.defaultMembershipPolicy)
	_max_members.value = policy.data.maxMembers if policy.data.maxMembers != null else 0
	_max_groups.value = policy.data.maxGroupsPerUser if policy.data.maxGroupsPerUser != null else 0
	_table.show_rows(groups.data, func(group: Dictionary) -> Array:
		return [group.name, group.description, group.membershipPolicy, group.status, group.groupId])
	_table.choose("groupId", _group.get("groupId", ""))
	await _show_group(_table.chosen())
	return true


# --- All of them ----------------------------------------------------------------------------

func _on_create_pressed() -> void:
	var settings := {"name": _new_name.text.strip_edges(), "description": _new_description.text.strip_edges()}
	if StudioForm.choice(_new_membership) != _AS_IN_RULES:
		settings["membershipPolicy"] = StudioForm.choice(_new_membership)
	if _members_can_send:
		settings["membersCanSend"] = _members_can_send.button_pressed
	var result := await change(_groups.create.bind(settings), "Created %s." % settings.name)
	if result.ok:
		_new_name.clear()
		_new_description.clear()


func _on_save_policy_pressed() -> void:
	var rules := {
		"creationPolicy": StudioForm.choice(_creation_policy),
		"defaultMembershipPolicy": StudioForm.choice(_default_membership),
		"maxMembers": int(_max_members.value) if _max_members.value > 0 else null,
		"maxGroupsPerUser": int(_max_groups.value) if _max_groups.value > 0 else null,
	}
	await change(_groups.set_policy.bind(rules), "Saved.")


# --- The chosen one -------------------------------------------------------------------------

func _show_group(group: Dictionary) -> void:
	_details.visible = false
	_group = group
	if group.is_empty():
		return
	var roles := await send(_groups.roles.bind(group.groupId))
	var members := await send(_groups.members.bind(group.groupId)) if roles.ok else roles
	# Another may have been chosen meanwhile.
	if not members.ok or _group != group:
		return
	_details.visible = true
	_details_title.text = group.name
	_name.text = group.name
	_description.text = StudioTable.text_of(group.description)
	StudioForm.choose(_membership, group.membershipPolicy)

	_members.show_rows(members.data, func(member: Dictionary) -> Array:
		return [member.userId, member.status, member.roles.map(_name_of), StudioTable.time_of(member.createdAt)])
	_members.choose("userId", _user_id.text)
	_member_roles.offer(roles.data.map(_id_of), [], roles.data.map(_name_of))
	_show_member(_members.chosen())

	_roles.show_rows(roles.data, func(role: Dictionary) -> Array:
		return [role.roleName, role.rank, "Platform" if role.isSystem else "You", role.permissions])
	_roles.choose("groupRoleId", _role.get("groupRoleId", ""))
	_edit_role(_roles.chosen())


func _id_of(role: Dictionary) -> String:
	return role.groupRoleId


func _name_of(role: Dictionary) -> String:
	return role.roleName


func _on_save_pressed() -> void:
	await change(_groups.update.bind(_group.groupId, {
		"name": _name.text.strip_edges(),
		"description": _description.text.strip_edges(),
		"membershipPolicy": StudioForm.choice(_membership),
	}), "Saved.")


func _on_delete_pressed() -> void:
	var group_id: String = _group.groupId
	if await confirm("Delete %s" % _group.name, "Deletes this %s with its members and roles, for every player. This cannot be undone." % _noun, "Delete %s" % _noun):
		await change(_groups.delete.bind(group_id), "Deleted.")


# --- Its members ----------------------------------------------------------------------------

func _show_member(member: Dictionary) -> void:
	_user_id.text = member.get("userId", "")
	_member_roles.check(member.get("roles", []).map(_id_of))


func _on_add_member_pressed() -> void:
	await change(_groups.add_member.bind(_group.groupId, _user_id.text.strip_edges()), "Added.")


func _on_remove_member_pressed() -> void:
	var group_id: String = _group.groupId
	var user_id := _user_id.text.strip_edges()
	if await confirm("Remove player %s" % user_id, "Takes player %s out of %s." % [user_id, _group.name], "Remove"):
		await change(_groups.remove_member.bind(group_id, user_id), "Removed.")


func _on_save_member_roles_pressed() -> void:
	if _members.chosen().is_empty():
		show_status("Choose a member first.")
		return
	await change(_groups.set_member_roles.bind(_group.groupId, _members.chosen().userId, _member_roles.checked_values()), "Saved.")


# --- Its roles ------------------------------------------------------------------------------

func _edit_role(role: Dictionary) -> void:
	_role = role
	if role.is_empty():
		_roles.deselect_all()
	_role_name.text = role.get("roleName", "")
	_role_rank.value = role.get("rank", 0)
	_role_permissions.offer(GroupsApi.PERMISSIONS[_groups.kind], role.get("permissions", []))
	_save_role.text = "Create role" if role.is_empty() else "Save role"
	_save_role.disabled = role.get("isSystem", false)
	_delete_role.disabled = role.is_empty() or role.isSystem


func _on_save_role_pressed() -> void:
	var settings := [_role_name.text.strip_edges(), _role_permissions.checked_values(), int(_role_rank.value)]
	if _role.is_empty():
		await change(_groups.create_role.bindv([_group.groupId] + settings), "Created.")
	else:
		await change(_groups.update_role.bindv([_role.groupRoleId] + settings), "Saved.")


func _on_delete_role_pressed() -> void:
	var role_id: String = _role.groupRoleId
	if await confirm("Delete role %s" % _role.roleName, "Members who have it lose what it lets them do.", "Delete role"):
		await change(_groups.delete_role.bind(role_id), "Deleted.")
