extends GdUnitTestSuite
## Offline tests of CrowdyAdmin: what it refuses before sending, what it sends, and the session
## file. The requests go to a stand-in for the platform on this machine, or to an address where
## nothing listens: a request sent there fails with NETWORK_ERROR.

const FakePlatform := preload("res://tests/fake_platform.gd")
const UNREACHABLE_API := "http://127.0.0.1:9"
const SESSION_FILE := "user://crowdy_admin_test/session"

var _admin: CrowdyAdmin


func before_test() -> void:
	_admin = CrowdyAdmin.create(UNREACHABLE_API, ProjectSettings.globalize_path(SESSION_FILE))


func after_test() -> void:
	_admin = null
	DirAccess.remove_absolute(SESSION_FILE)
	DirAccess.remove_absolute(SESSION_FILE.get_base_dir())


## What [param request] completes with, polling until it does.
func _complete(request: CrowdyRequest) -> CrowdyResult:
	var results: Array[CrowdyResult] = []
	request.completed.connect(func(result: CrowdyResult) -> void: results.append(result))
	while results.is_empty():
		_admin.poll()
		await get_tree().process_frame
	return results[0]


func test_an_unknown_operation_is_refused_before_sending() -> void:
	var result := await _complete(_admin.request("NoSuchOperation"))
	assert_str(result.error_code).is_equal("INVALID_ARGUMENT")


func test_variables_graphql_cannot_hold_are_refused_before_sending() -> void:
	var result := await _complete(_admin.request("App", {"appId": Vector2.ZERO}))
	assert_str(result.error_code).is_equal("INVALID_ARGUMENT")


func test_a_known_operation_is_sent() -> void:
	var result := await _complete(_admin.request("App", {"appId": "1"}))
	assert_str(result.error_code).is_equal("NETWORK_ERROR")


func test_app_requests_need_an_app() -> void:
	assert_str(_admin.get_app_id()).is_empty()
	var result := await _complete(_admin.request_in_app("Teams", {"appId": "1"}))
	assert_str(result.error_code).is_equal("NOT_STARTED")


func test_requests_carry_the_session_and_the_app_token() -> void:
	var platform: FakePlatform = auto_free(FakePlatform.new())
	add_child(platform)
	platform.answers["App"] = {"appId": "83", "name": "Game", "createdAt": null}
	platform.answers["Teams"] = []
	_admin = CrowdyAdmin.create(platform.url, ProjectSettings.globalize_path(SESSION_FILE))

	assert_bool((await _complete(_admin.get_identity().sign_in("dev@example.com", "password"))).ok).is_true()
	var app := await _complete(_admin.request("App", {"appId": "83"}))
	assert_dict(app.data).is_equal({"appId": "83", "name": "Game", "createdAt": null})
	assert_str(platform.requests[-1].authorization).is_equal("Bearer " + FakePlatform.TOKEN)

	var minted := await _complete(_admin.get_identity().mint_app_token("83"))
	assert_int(_admin.enter_app(minted.data)).is_equal(OK)
	assert_str(_admin.get_app_id()).is_equal("83")
	assert_array((await _complete(_admin.request_in_app("Teams", {"appId": "83"}))).data).is_empty()
	assert_str(platform.requests[-1].authorization).is_equal("Bearer fake-app-token")


func test_the_session_is_kept_until_sign_out() -> void:
	var platform: FakePlatform = auto_free(FakePlatform.new())
	add_child(platform)
	_admin = CrowdyAdmin.create(platform.url, ProjectSettings.globalize_path(SESSION_FILE))
	await _complete(_admin.get_identity().sign_in("dev@example.com", "password"))

	var stored := FileAccess.get_file_as_string(SESSION_FILE)
	assert_str(stored).is_not_empty()
	if CrowdyAdmin.encrypts_session():
		assert_str(stored).not_contains(FakePlatform.TOKEN)

	platform.answers["MyOrganizations"] = []
	_admin = CrowdyAdmin.create(platform.url, ProjectSettings.globalize_path(SESSION_FILE))
	assert_bool(_admin.get_identity().is_signed_in()).is_true()
	await _complete(_admin.request("MyOrganizations"))
	assert_str(platform.requests[-1].authorization).is_equal("Bearer " + FakePlatform.TOKEN)

	assert_bool((await _complete(_admin.get_identity().sign_out())).ok).is_true()
	assert_array(platform.operations()).contains(["Logout"])
	assert_bool(FileAccess.file_exists(SESSION_FILE)).is_false()


func test_without_a_session_file_nobody_is_signed_in() -> void:
	assert_bool(_admin.get_identity().is_signed_in()).is_false()


func test_an_unreadable_session_file_signs_nobody_in() -> void:
	DirAccess.make_dir_recursive_absolute(SESSION_FILE.get_base_dir())
	for content: String in ["", "a token without a prefix", "dpapi:bm90IGVuY3J5cHRlZA==", "dpapi:***"]:
		var file := FileAccess.open(SESSION_FILE, FileAccess.WRITE)
		file.store_string(content)
		file.close()
		var admin := CrowdyAdmin.create(UNREACHABLE_API, ProjectSettings.globalize_path(SESSION_FILE))
		assert_bool(admin.get_identity().is_signed_in()).is_false()
