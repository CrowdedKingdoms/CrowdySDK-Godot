extends GdUnitTestSuite
## Crowdy Studio's session: one per environment, kept between starts, and the app token behind
## calls on an app's data. The platform is a stand-in on this machine.

const FakePlatform := preload("uid://cw3prihsfms1l")
const StudioSession := preload("uid://cj5mpycvppi7r")
const LoopbackListener := preload("uid://42pn2hj8obbu")

const APP_ID := "83"

var _directory: String
var _platform: FakePlatform
var _session: StudioSession


func before_test() -> void:
	_directory = create_temp_dir("studio_session")
	_platform = auto_free(FakePlatform.new())
	add_child(_platform)
	_session = StudioSession.new(_platform.url, APP_ID, _directory)
	get_tree().process_frame.connect(_poll)


func after_test() -> void:
	get_tree().process_frame.disconnect(_poll)
	_session = null


func _poll() -> void:
	_session.poll()


func _sign_in() -> void:
	var result := await _session.sign_in_with(_session.identity.sign_in("dev@example.com", "password"))
	assert_bool(result.ok).is_true()


func test_a_session_is_kept_for_its_environment_only() -> void:
	await _sign_in()
	assert_bool(StudioSession.new(_platform.url, "", _directory).is_signed_in()).is_true()
	assert_bool(StudioSession.new("http://127.0.0.1:9", "", _directory).is_signed_in()).is_false()


func test_changing_environment_forgets_the_app() -> void:
	_session.use_backend("http://127.0.0.1:9")
	assert_str(_session.app_id).is_empty()


func test_calls_still_open_when_the_environment_changes_are_answered() -> void:
	await _sign_in()
	_platform.answers["MyApps"] = FakePlatform.refusal("UNAUTHENTICATED")
	var other: FakePlatform = auto_free(FakePlatform.new())
	add_child(other)
	var codes := []
	var in_account := func() -> void: codes.append((await _session.request("MyApps")).error_code)
	var in_app := func() -> void: codes.append((await _session.request_in_app("Teams")).error_code)
	in_account.call()
	in_app.call()

	_session.use_backend(other.url)
	await _sign_in()
	for i in 30:
		await get_tree().process_frame
	assert_array(codes).contains_exactly_in_any_order(["UNAUTHENTICATED", "CANCELLED"])
	# The refusal was about the environment left, not this one.
	assert_bool(_session.is_signed_in()).is_true()


func test_another_account_gets_its_own_app_token() -> void:
	await _sign_in()
	_platform.answers.merge({"Teams": [], "LogoutAllDevices": true})
	await _session.request_in_app("Teams")
	assert_bool((await _session.sign_out_everywhere()).ok).is_true()
	assert_bool(_session.is_signed_in()).is_false()
	await _sign_in()
	await _session.request_in_app("Teams")
	assert_array(_platform.operations()).is_equal(
			["Login", "MintAppToken", "Teams", "LogoutAllDevices", "Login", "MintAppToken", "Teams"])


func test_an_expired_session_signs_out() -> void:
	await _sign_in()
	_platform.answers["MyApps"] = FakePlatform.refusal("UNAUTHENTICATED")
	await _session.request("MyApps")
	assert_bool(_session.is_signed_in()).is_false()
	assert_bool(StudioSession.new(_platform.url, "", _directory).is_signed_in()).is_false()
	# Freeing a client waits for what it still sends, and this thread answers it.
	while "Logout" not in _platform.operations():
		await get_tree().process_frame
	await get_tree().create_timer(0.1).timeout


func test_app_calls_mint_one_token_and_reuse_it() -> void:
	await _sign_in()
	_platform.answers["Teams"] = []
	await _session.request_in_app("Teams", {"appId": APP_ID})
	await _session.request_in_app("Teams", {"appId": APP_ID})
	assert_array(_platform.operations()).is_equal(["Login", "MintAppToken", "Teams", "Teams"])


func test_an_expired_app_token_is_minted_again() -> void:
	await _sign_in()
	var answers := [FakePlatform.refusal("UNAUTHENTICATED"), []]
	_platform.answers["Teams"] = func(_variables: Dictionary) -> Variant: return answers.pop_front()
	assert_bool((await _session.request_in_app("Teams", {"appId": APP_ID})).ok).is_true()
	assert_array(_platform.operations()).is_equal(["Login", "MintAppToken", "Teams", "MintAppToken", "Teams"])
	assert_bool(_session.is_signed_in()).is_true()


func test_calls_sent_together_renew_an_expired_app_token_once() -> void:
	await _sign_in()
	var teams := [FakePlatform.refusal("UNAUTHENTICATED"), []]
	var channels := [FakePlatform.refusal("UNAUTHENTICATED"), []]
	_platform.answers["Teams"] = func(_variables: Dictionary) -> Variant: return teams.pop_front()
	_platform.answers["Channels"] = func(_variables: Dictionary) -> Variant: return channels.pop_front()
	var results: Array[CrowdyResult] = []
	var send := func(operation: String) -> void: results.append(await _session.request_in_app(operation))
	send.call("Teams")
	send.call("Channels")
	while results.size() < 2:
		await get_tree().process_frame
	assert_bool(results[0].ok and results[1].ok).is_true()
	assert_int(_platform.operations().count("MintAppToken")).is_equal(2)


func test_a_call_for_an_app_is_not_sent_to_another() -> void:
	await _sign_in()
	var deleting := func() -> CrowdyResult: return await _session.request_in_app("DeleteTeam", {"groupId": "5"})
	get_tree().process_frame.connect(func() -> void: _session.app_id = "84", CONNECT_ONE_SHOT)
	var result: CrowdyResult = await deleting.call()
	assert_str(result.error_code).is_equal("CANCELLED")
	assert_array(_platform.operations()).not_contains(["DeleteTeam"])


func test_the_browser_comes_back_to_the_listener() -> void:
	var listener := LoopbackListener.new()
	var returned := []
	listener.returned.connect(func(parameters: Dictionary) -> void: returned.append(parameters))
	var browser: HTTPRequest = auto_free(HTTPRequest.new())
	add_child(browser)
	browser.request(listener.address + "?code=a%2Fb&state=x=y")
	var responses := []
	browser.request_completed.connect(func(_result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
		responses.append(code))
	while responses.is_empty():
		listener.poll()
		await get_tree().process_frame
	assert_array(responses).is_equal([200])
	assert_array(returned).is_equal([{"code": "a/b", "state": "x=y"}])
