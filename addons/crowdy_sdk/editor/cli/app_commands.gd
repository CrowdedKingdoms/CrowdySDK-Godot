@tool
extends RefCounted
## The command line's operations on apps and on who may play them.

const AccessApi := preload("res://addons/crowdy_sdk/editor/platform/access_api.gd")
const AppsApi := preload("res://addons/crowdy_sdk/editor/platform/apps_api.gd")
const Command := preload("res://addons/crowdy_sdk/editor/cli/command.gd")
const ConfigSync := preload("res://addons/crowdy_sdk/editor/platform/config_sync.gd")
const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")

const _PLAYERS_PER_CALL := 100

var _session: StudioSession
var _apps: AppsApi
var _access: AccessApi


func _init(session: StudioSession) -> void:
	_session = session
	_apps = AppsApi.new(session)
	_access = AccessApi.new(session)


func commands() -> Dictionary:
	return {
		"whoami": Command.new(_who_am_i),
		"apps": Command.new(_list_apps),
		"createapp": Command.new(_create_app, ["org", "name", "datacenter"], ["slug", "description"],
				"create the app {name} in organization {org}, in the datacenter {datacenter} for good"),
		"sync": Command.new(_sync, ["app"], [],
				"write the app and the environment into project.godot"),
		"tiers": Command.new(func(_options: Dictionary) -> CrowdyResult: return await _access.tiers(_session.app_id), ["app"]),
		"features": Command.new(_list_features, ["app"]),
		"definefeature": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _access.define_feature(_session.app_id, options.key, options.get("description", "")),
				["app", "key"], ["description"], "define the feature {key}"),
		"grantfeature": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _access.grant_feature(_session.app_id, options.tier, options.key),
				["app", "tier", "key"], [], "give the players of tier {tier} the feature {key}"),
		"revokefeature": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _access.revoke_feature(_session.app_id, options.tier, options.key),
				["app", "tier", "key"], [], "take the feature {key} from the players of tier {tier}"),
		"players": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _access.players(_session.app_id, _PLAYERS_PER_CALL, options.get("offset", "0").to_int()),
				["app"], ["offset"]),
		"grantaccess": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _access.grant_access(_session.app_id, options.user, options.tier),
				["app", "user", "tier"], [], "let player {user} play on tier {tier}"),
		"revokeaccess": Command.new(func(options: Dictionary) -> CrowdyResult:
			return await _access.revoke_access(_session.app_id, options.user),
				["app", "user"], [], "end player {user}'s access, and the sessions they play in now"),
	}


func _who_am_i(_options: Dictionary) -> CrowdyResult:
	return await _session.identity.fetch_profile().completed


func _list_apps(_options: Dictionary) -> CrowdyResult:
	var memberships := await _apps.organizations()
	var apps := await _apps.apps() if memberships.ok else memberships
	return CrowdyResult.success(AppsApi.managed(apps.data, memberships.data)) if apps.ok else apps


func _create_app(options: Dictionary) -> CrowdyResult:
	return await _apps.create_app(options.org, options.name, options.get("slug", AppsApi.slug_of(options.name)),
			options.datacenter, options.get("description", ""))


func _sync(_options: Dictionary) -> CrowdyResult:
	# An id nobody can read would only fail later, in the game.
	var app := await _apps.app(_session.app_id)
	if not app.ok:
		return app
	if app.data == null:
		return CrowdyResult.failure("NOT_FOUND", "There is no app %s on %s." % [_session.app_id, _session.api_url])
	var changes := ConfigSync.changes(_session.api_url, _session.app_id)
	ConfigSync.apply(changes)
	var error := ProjectSettings.save()
	if error != OK:
		return CrowdyResult.failure("NOT_SAVED", "project.godot could not be saved: %s." % error_string(error))
	return CrowdyResult.success(changes)


func _list_features(_options: Dictionary) -> CrowdyResult:
	var features := await _access.features(_session.app_id)
	var grants := await _access.tier_features(_session.app_id) if features.ok else features
	return CrowdyResult.success({"features": features.data, "tiers": grants.data}) if grants.ok else grants
