@tool
extends RefCounted
## An app's teams, or its channels: the platform has the same calls for both. They are calls on
## the app's own data, so they work on the session's app. Every method is a coroutine that
## answers a [CrowdyResult] whose data is what the platform sends.

const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")

## What one of these manages, as it is called in the platform's operations.
const TEAM := "Team"
const CHANNEL := "Channel"

const PERMISSIONS := {
	TEAM: ["manage_group", "manage_members", "manage_roles", "invite_members"],
	CHANNEL: ["send_messages", "send_voice", "manage_group", "manage_members", "manage_roles", "invite_members"],
}
## Who may create one, and how one is joined.
const CREATION_POLICIES := ["admin", "member", "anyone"]
const MEMBERSHIP_POLICIES := ["open", "request", "invite", "admin"]

var kind: String

var _session: StudioSession


## [param group_kind] is [constant TEAM] or [constant CHANNEL].
func _init(session: StudioSession, group_kind: String) -> void:
	_session = session
	kind = group_kind


func groups() -> CrowdyResult:
	return await _send("%ss", {"appId": _session.app_id})


## [param settings]: name, description and membershipPolicy; a channel also takes membersCanSend,
## whether new members may write in it.
func create(settings: Dictionary) -> CrowdyResult:
	return await _send("Create%s", {"input": settings.merged({"appId": _session.app_id})})


## Changes the fields in [param settings]: name, description and membershipPolicy.
func update(group_id: String, settings: Dictionary) -> CrowdyResult:
	return await _send("Update%s", {"input": settings.merged({"groupId": group_id})})


func delete(group_id: String) -> CrowdyResult:
	return await _send("Delete%s", {"groupId": group_id})


## The app's rules for all of them: creationPolicy, defaultMembershipPolicy, maxMembers and
## maxGroupsPerUser, where null is no limit.
func policy() -> CrowdyResult:
	return await _send("%sPolicy", {"appId": _session.app_id})


## Replaces the rules. Give all four: a limit left out is removed.
func set_policy(rules: Dictionary) -> CrowdyResult:
	return await _send("Set%sPolicy", {"input": rules.merged({"appId": _session.app_id})})


# --- Members --------------------------------------------------------------------------------

## [code]{userId, status, roles}[/code] each, where status is active, pending or banned.
func members(group_id: String) -> CrowdyResult:
	return await _send("%sMembers", {"groupId": group_id})


## Adds a player, or accepts one who asked to join.
func add_member(group_id: String, user_id: String) -> CrowdyResult:
	return await _send("Add%sMember", {"groupId": group_id, "userId": user_id})


## Removes a player, or refuses one who asked to join.
func remove_member(group_id: String, user_id: String) -> CrowdyResult:
	return await _send("Remove%sMember", {"groupId": group_id, "userId": user_id})


## Replaces the roles a member has.
func set_member_roles(group_id: String, user_id: String, role_ids: Array) -> CrowdyResult:
	return await _send("Set%sMemberRoles", {"input": {"groupId": group_id, "userId": user_id, "roleIds": role_ids}})


# --- Roles ----------------------------------------------------------------------------------

## [code]{groupRoleId, roleName, rank, isSystem, permissions}[/code] each. System roles cannot be changed.
func roles(group_id: String) -> CrowdyResult:
	return await _send("%sRoles", {"groupId": group_id})


func create_role(group_id: String, role_name: String, permissions: Array, rank: int) -> CrowdyResult:
	return await _send("Create%sRole", {"input": {
		"groupId": group_id, "roleName": role_name, "permissions": permissions, "rank": rank,
	}})


func update_role(role_id: String, role_name: String, permissions: Array, rank: int) -> CrowdyResult:
	return await _send("Update%sRole", {"input": {
		"groupRoleId": role_id, "roleName": role_name, "permissions": permissions, "rank": rank,
	}})


func delete_role(role_id: String) -> CrowdyResult:
	return await _send("Delete%sRole", {"groupRoleId": role_id})


func _send(operation: String, variables: Dictionary) -> CrowdyResult:
	return await _session.request_in_app(operation % kind, variables)
