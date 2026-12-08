extends GdUnitTestSuite
## What Crowdy Studio sends to manage an app's access, teams, channels and grids. The platform is
## a stand-in on this machine.

const FakePlatform := preload("res://tests/fake_platform.gd")
const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")
const AccessApi := preload("res://addons/crowdy_sdk/editor/platform/access_api.gd")
const GridsApi := preload("res://addons/crowdy_sdk/editor/platform/grids_api.gd")
const GroupsApi := preload("res://addons/crowdy_sdk/editor/platform/groups_api.gd")

const APP_ID := "83"

var _platform: FakePlatform
var _session: StudioSession


func before_test() -> void:
	_platform = auto_free(FakePlatform.new())
	add_child(_platform)
	_session = StudioSession.new(_platform.url, APP_ID, create_temp_dir("app_data"))
	get_tree().process_frame.connect(_poll)
	await _session.sign_in_with(_session.identity.sign_in("dev@example.com", "password"))


func after_test() -> void:
	get_tree().process_frame.disconnect(_poll)
	_session = null


func _poll() -> void:
	_session.poll()


func test_a_tier_gets_exactly_the_chosen_permissions() -> void:
	_platform.answers["CreateAccessTier"] = {"tierId": "1"}
	await AccessApi.new(_session).create_tier(APP_ID, {"name": "Silent", "permissionKeys": ["access"]})
	assert_dict(_platform.variables_of("CreateAccessTier").input).is_equal({
		"appId": APP_ID, "name": "Silent", "permissionKeys": ["access"], "applyCommunicationDefaults": false,
	})


func test_teams_and_channels_have_their_own_calls() -> void:
	_platform.answers.merge({"Teams": [], "Channels": [], "SetTeamMemberRoles": {}, "UpdateChannelRole": {}})
	var teams := GroupsApi.new(_session, GroupsApi.TEAM)
	var channels := GroupsApi.new(_session, GroupsApi.CHANNEL)
	await teams.groups()
	await channels.groups()
	await teams.set_member_roles("5", "7", [])
	await channels.update_role("6", "Speaker", ["send_messages"], 2)
	assert_array(_platform.operations().slice(2)).is_equal(["Teams", "Channels", "SetTeamMemberRoles", "UpdateChannelRole"])
	assert_dict(_platform.variables_of("SetTeamMemberRoles").input).is_equal({"groupId": "5", "userId": "7", "roleIds": []})


func test_no_limit_is_sent_as_null() -> void:
	_platform.answers["SetTeamPolicy"] = {}
	await GroupsApi.new(_session, GroupsApi.TEAM).set_policy({"maxMembers": null, "maxGroupsPerUser": 3})
	var input: Dictionary = _platform.variables_of("SetTeamPolicy").input
	assert_bool(input.has("maxMembers")).is_true()
	assert_that(input.maxMembers).is_null()


func test_a_refused_grid_is_a_failure() -> void:
	var grids := GridsApi.new(_session)
	_platform.answers["CreateGrid"] = {"grid": null, "error": "GRID_OVERLAPS_EXISTING"}
	var refused := await grids.create(Vector3i(-1, 0, 0), Vector3i(1, 2, 3))
	assert_bool(refused.ok).is_false()
	assert_str(refused.error_code).is_equal("GRID_OVERLAPS_EXISTING")
	assert_dict(_platform.variables_of("CreateGrid").input).is_equal({
		"appId": APP_ID, "corner1": {"x": "-1", "y": "0", "z": "0"}, "corner2": {"x": "1", "y": "2", "z": "3"},
	})

	_platform.answers["CreateGrid"] = {"grid": {"grid_id": "40"}, "error": "NO_ERROR"}
	assert_str((await grids.create(Vector3i.ZERO, Vector3i.ONE)).data).is_equal("40")


func test_a_grid_grant_names_a_role_only_when_one_is_chosen() -> void:
	_platform.answers["AssignGroupToGrid"] = []
	var grids := GridsApi.new(_session)
	await grids.grant_to_group("40", "5", ["teleport"])
	assert_bool(_platform.variables_of("AssignGroupToGrid").input.has("groupRoleId")).is_false()
	await grids.grant_to_group("40", "5", ["teleport"], "6")
	assert_str(_platform.variables_of("AssignGroupToGrid").input.groupRoleId).is_equal("6")


func test_reading_a_grid_answers_its_keys() -> void:
	_platform.answers["GridPermissionLimits"] = {"permissionKeys": ["access"]}
	assert_array((await GridsApi.new(_session).limits("40")).data).is_equal(["access"])
	assert_dict(_platform.variables_of("GridPermissionLimits")).is_equal({"appId": APP_ID, "gridId": "40"})


func test_chunks_are_three_whole_numbers() -> void:
	assert_that(GridsApi.parse_chunk(" -1, 0,16 ")).is_equal(Vector3i(-1, 0, 16))
	assert_that(GridsApi.parse_chunk("1, 2")).is_null()
	assert_that(GridsApi.parse_chunk("1, 2, x")).is_null()
