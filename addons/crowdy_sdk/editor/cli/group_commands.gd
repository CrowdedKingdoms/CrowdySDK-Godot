@tool
extends RefCounted
## The command line's operations on teams and channels. Those on one take
## [code]--kind=team[/code] or [code]--kind=channel[/code].

const CliArguments := preload("res://addons/crowdy_sdk/editor/cli/cli_arguments.gd")
const Command := preload("res://addons/crowdy_sdk/editor/cli/command.gd")
const GroupsApi := preload("res://addons/crowdy_sdk/editor/platform/groups_api.gd")
const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")

## What an update can change, by option.
const _SETTINGS := {"name": "name", "description": "description", "membership": "membershipPolicy"}

var _teams: GroupsApi
var _channels: GroupsApi


func _init(session: StudioSession) -> void:
	_teams = GroupsApi.new(session, GroupsApi.TEAM)
	_channels = GroupsApi.new(session, GroupsApi.CHANNEL)


func commands() -> Dictionary:
	var one := ["app", "kind", "group"]
	var policy := ["app", "creation", "membership", "maxmembers", "maxgroupsperuser"]
	return {
		"teams": Command.new(func(_options: Dictionary) -> CrowdyResult: return await _teams.groups(), ["app"]),
		"channels": Command.new(func(_options: Dictionary) -> CrowdyResult: return await _channels.groups(), ["app"]),
		"groupdetail": Command.new(_detail, one),
		"createteam": Command.new(func(options: Dictionary) -> CrowdyResult: return await _teams.create(_settings_in(options)),
				["app", "name"], ["description", "membership"], "create the team {name}"),
		"createchannel": Command.new(_create_channel,
				["app", "name"], ["description", "membership", "memberscansend"], "create the channel {name}"),
		"updategroup": Command.new(_on_one(func(api: GroupsApi, options: Dictionary) -> CrowdyResult:
			return await api.update(options.group, _settings_in(options))),
				one, _SETTINGS.keys(), "change the {kind} {group}"),
		"deletegroup": Command.new(_on_one(func(api: GroupsApi, options: Dictionary) -> CrowdyResult:
			return await api.delete(options.group)),
				one, [], "delete the {kind} {group} with its members and roles. It cannot be undone"),
		"addmember": Command.new(_on_one(func(api: GroupsApi, options: Dictionary) -> CrowdyResult:
			return await api.add_member(options.group, options.user)),
				one + ["user"], [], "add player {user} to the {kind} {group}, or accept their request to join"),
		"removemember": Command.new(_on_one(func(api: GroupsApi, options: Dictionary) -> CrowdyResult:
			return await api.remove_member(options.group, options.user)),
				one + ["user"], [], "remove player {user} from the {kind} {group}, or refuse their request to join"),
		"setroles": Command.new(_on_one(func(api: GroupsApi, options: Dictionary) -> CrowdyResult:
			return await api.set_member_roles(options.group, options.user, CliArguments.list_of(options.roles))),
				one + ["user", "roles"], [], "make [{roles}] the only roles of player {user} in the {kind} {group}"),
		"createrole": Command.new(_on_one(func(api: GroupsApi, options: Dictionary) -> CrowdyResult:
			return await api.create_role(options.group, options.name, CliArguments.list_of(options.perms), options.get("rank", "0").to_int())),
				one + ["name", "perms"], ["rank"], "create the role {name} in the {kind} {group}"),
		"updaterole": Command.new(_on_one(func(api: GroupsApi, options: Dictionary) -> CrowdyResult:
			return await api.update_role(options.role, options.name, CliArguments.list_of(options.perms), options.rank.to_int())),
				["app", "kind", "role", "name", "perms", "rank"], [], "replace the name, permissions and rank of role {role}"),
		"deleterole": Command.new(_on_one(func(api: GroupsApi, options: Dictionary) -> CrowdyResult:
			return await api.delete_role(options.role)),
				["app", "kind", "role"], [], "delete role {role}"),
		"teampolicy": Command.new(func(_options: Dictionary) -> CrowdyResult: return await _teams.policy(), ["app"]),
		"channelpolicy": Command.new(func(_options: Dictionary) -> CrowdyResult: return await _channels.policy(), ["app"]),
		"setteampolicy": Command.new(_set_policy.bind(_teams), policy, [], "replace the app's rules for teams"),
		"setchannelpolicy": Command.new(_set_policy.bind(_channels), policy, [], "replace the app's rules for channels"),
	}


## Makes an operation of [param call], which also takes the API of the options' kind.
func _on_one(call: Callable) -> Callable:
	return func(options: Dictionary) -> CrowdyResult:
		match options.kind:
			"team":
				return await call.call(_teams, options)
			"channel":
				return await call.call(_channels, options)
		return CrowdyResult.failure("INVALID_ARGUMENT", "--kind is team or channel.")


func _detail(options: Dictionary) -> CrowdyResult:
	return await _on_one(func(api: GroupsApi, one: Dictionary) -> CrowdyResult:
		var members := await api.members(one.group)
		var roles := await api.roles(one.group) if members.ok else members
		return CrowdyResult.success({"members": members.data, "roles": roles.data}) if roles.ok else roles).call(options)


func _create_channel(options: Dictionary) -> CrowdyResult:
	var settings := _settings_in(options)
	if options.has("memberscansend"):
		settings["membersCanSend"] = options.memberscansend == CliArguments.FLAG
	return await _channels.create(settings)


func _settings_in(options: Dictionary) -> Dictionary:
	var settings := {}
	for option: String in _SETTINGS:
		if options.has(option):
			settings[_SETTINGS[option]] = options[option]
	return settings


func _set_policy(options: Dictionary, api: GroupsApi) -> CrowdyResult:
	return await api.set_policy({
		"creationPolicy": options.creation,
		"defaultMembershipPolicy": options.membership,
		"maxMembers": _limit_in(options.maxmembers),
		"maxGroupsPerUser": _limit_in(options.maxgroupsperuser),
	})


## A limit as the platform takes it: 0 is none, which is null.
func _limit_in(text: String) -> Variant:
	return text.to_int() if text.to_int() > 0 else null
