extends GdUnitTestSuite
## Crowdy Studio's command line: reading its options, changing nothing unless told to, and what
## it sends. The platform is a stand-in on this machine.

const FakePlatform := preload("uid://cw3prihsfms1l")
const SampleApp := preload("uid://dyjwly31x7eid")
const Backends := preload("uid://dsvvoru4emdt1")
const CliArguments := preload("uid://b3u60aqhsc0iq")
const CliRunner := preload("uid://oqops1mlyl1j")
const StudioSession := preload("uid://cj5mpycvppi7r")

var _platform: FakePlatform
var _session: StudioSession
var _reported: Array[String] = []


func before_test() -> void:
	_platform = auto_free(FakePlatform.new())
	_platform.answers.merge(SampleApp.answers)
	add_child(_platform)
	_session = StudioSession.new(_platform.url, SampleApp.APP_ID, create_temp_dir("cli"))
	get_tree().process_frame.connect(_poll)
	_reported.clear()


func after_test() -> void:
	get_tree().process_frame.disconnect(_poll)
	_session = null


func _poll() -> void:
	_session.poll()


func _sign_in() -> void:
	await _session.sign_in_with(_session.identity.sign_in("dev@example.com", "password"))


func _run(line: Array) -> CrowdyResult:
	var runner := CliRunner.new(_session, func(text: String) -> void: _reported.append(text))
	return await runner.run(CliArguments.new(PackedStringArray(line)))


func test_options_are_names_with_values_or_flags() -> void:
	var arguments := CliArguments.new(["--op=createapp", "--name=My = Game", "--description=", "--yes"])
	assert_dict(arguments.options).is_equal({"op": "createapp", "name": "My = Game", "description": "", "yes": "true"})
	assert_str(arguments.take("op")).is_equal("createapp")
	assert_bool(arguments.options.has("op")).is_false()
	assert_str(arguments.take("env", "dev")).is_equal("dev")
	assert_str(arguments.error).is_empty()
	assert_str(CliArguments.new(["op=apps"]).error).contains("op=apps")
	assert_array(CliArguments.list_of("a, b,,c")).is_equal(["a", "b", "c"])
	assert_array(CliArguments.list_of("")).is_empty()


func test_environments_have_short_names() -> void:
	assert_str(Backends.named("dev")).is_equal(Backends.DEVELOPMENT)
	assert_str(Backends.named("prod")).is_equal(Backends.PRODUCTION)
	assert_str(Backends.named("http://localhost:3000/")).is_equal("http://localhost:3000")


func test_bad_options_are_refused_before_anything_is_sent() -> void:
	await _sign_in()
	for line: Array in [["--op=nothing"], ["--op=activate"], ["--op=disable", "--tpye=room", "--yes"], ["apps"],
			["--op=activate", "--version=v1x3", "--yes"]]:
		assert_str((await _run(line)).error_code).is_equal("INVALID_ARGUMENT")
	assert_str((await _run(["--op=nothing"])).error_message).contains("--op=creategrid [--app=...] --corner1=... --corner2=... --yes")
	assert_array(_platform.operations()).is_equal(["Login"])


func test_help_lists_the_operations() -> void:
	var help := await _run(["--op=help"])
	assert_bool(help.ok).is_true()
	assert_array(help.data).contains(["--op=logs [--app=...] [--type=...]"])


func test_it_needs_a_sign_in() -> void:
	assert_str((await _run(["--op=apps"])).error_code).is_equal("NOT_SIGNED_IN")


func test_a_change_needs_yes() -> void:
	await _sign_in()
	_platform.answers["ExecActivateVersion"] = SampleApp.answers.ExecAppStatus
	var refused := await _run(["--op=activate", "--version=2"])
	assert_str(refused.error_code).is_equal("NOT_CONFIRMED")
	assert_str(refused.error_message).contains("make version 2 of the hubs the live one").contains(SampleApp.APP_ID)
	assert_array(_platform.operations()).not_contains(["ExecActivateVersion"])

	assert_bool((await _run(["--op=activate", "--version=2", "--yes"])).ok).is_true()
	assert_str(_platform.variables_of("ExecActivateVersion").appId).is_equal(SampleApp.APP_ID)


func test_another_app_can_be_named() -> void:
	await _sign_in()
	await _run(["--op=status", "--app=84"])
	assert_str(_platform.variables_of("ExecAppStatus").appId).is_equal("84")


func test_deploy_builds_and_puts_the_named_types_live() -> void:
	await _sign_in()
	_platform.answers["ExecDeploy"] = {"version": 4}
	var result := await _run(["--op=deploy", "--types=world,chat", "--yes"])
	assert_dict(result.data).is_equal({"version": 4, "types": ["world", "chat"]})
	assert_array(_reported).is_equal(["Building world, chat.", "The build is succeeded."])

	var problem := await _run(["--op=deploy", "--types=chat", "--yes"])
	assert_str(problem.error_code).is_equal("INVALID_ARGUMENT")


func test_teams_and_channels_are_told_apart_by_kind() -> void:
	await _sign_in()
	_platform.answers["AddChannelMember"] = {}
	assert_bool((await _run(["--op=addmember", "--kind=channel", "--group=30", "--user=7", "--yes"])).ok).is_true()
	assert_dict(_platform.variables_of("AddChannelMember")).is_equal({"groupId": "30", "userId": "7"})
	assert_str((await _run(["--op=groupdetail", "--kind=guild", "--group=30"])).error_code).is_equal("INVALID_ARGUMENT")
	assert_array((await _run(["--op=groupdetail", "--kind=team", "--group=20"])).data.roles).has_size(1)


func test_every_read_of_the_sample_app_works() -> void:
	await _sign_in()
	for line: Array in [["--op=whoami"], ["--op=apps"], ["--op=tiers"], ["--op=features"], ["--op=players"], ["--op=status"],
			["--op=versions"], ["--op=logs"], ["--op=starters"], ["--op=build"], ["--op=teams"], ["--op=channels"],
			["--op=teampolicy"], ["--op=channelpolicy"], ["--op=grids", "--low=-1,-1,-1", "--high=1,1,1"],
			["--op=gridlimits", "--grid=40"], ["--op=gridopen", "--grid=40"],
			["--op=gridpermissions", "--grid=40", "--user=7"], ["--op=gridgrants", "--grid=40", "--group=20"]]:
		var result := await _run(line)
		assert_bool(result.ok).override_failure_message("%s: %s" % [line, result]).is_true()
