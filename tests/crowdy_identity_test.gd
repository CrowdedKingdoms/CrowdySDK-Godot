extends GdUnitTestSuite
## Offline tests of CrowdyIdentity: the checks it makes before sending. Nothing listens at the
## API address, so a request that is sent fails with NETWORK_ERROR and one refused first with
## INVALID_ARGUMENT.

const UNREACHABLE_API := "http://127.0.0.1:9"
## The most players one fetch_player_profiles() takes.
const PROFILES_MAX := 100

var _identity: CrowdyIdentity


func before_test() -> void:
	_identity = CrowdyIdentity.create(UNREACHABLE_API, false)


func after_test() -> void:
	_identity = null


## What [param request] completes with, polling the identity until it does.
func _complete(request: CrowdyRequest) -> CrowdyResult:
	return (await _complete_all([request]))[0]


## What each of [param requests] completes with, in order, polling until all have: requests
## sent together wait for the unreachable address together.
func _complete_all(requests: Array[CrowdyRequest]) -> Array[CrowdyResult]:
	var results: Array[CrowdyResult] = []
	results.resize(requests.size())
	var left := [requests.size()]
	for i in requests.size():
		requests[i].completed.connect(func(result: CrowdyResult) -> void:
			results[i] = result
			left[0] -= 1)
	while left[0] > 0:
		_identity.poll()
		await get_tree().process_frame
	return results


func test_no_players_have_no_profiles_without_a_request() -> void:
	var result := await _complete(_identity.fetch_player_profiles(PackedInt64Array()))
	assert_bool(result.ok).is_true()
	assert_dict(result.data).is_empty()


func test_more_than_a_hundred_players_are_refused_before_sending() -> void:
	var players := PackedInt64Array()
	for player in PROFILES_MAX + 1:
		players.append(player + 1)
	var result := await _complete(_identity.fetch_player_profiles(players))
	assert_bool(result.ok).is_false()
	assert_str(result.error_code).is_not_equal("NETWORK_ERROR")


func test_players_within_the_limit_are_sent_to_the_platform() -> void:
	var result := await _complete(_identity.fetch_player_profiles(PackedInt64Array([17, 23])))
	assert_str(result.error_code).is_equal("NETWORK_ERROR")


func test_gamertag_is_checked_before_sending() -> void:
	var results := await _complete_all([
		_identity.change_gamertag("  "),
		_identity.change_gamertag("x".repeat(65)),
		_identity.change_gamertag("Ada", "x".repeat(129)),
	])
	for result in results:
		assert_str(result.error_code).is_equal("INVALID_ARGUMENT")


func test_sign_in_and_account_calls_need_their_ids() -> void:
	var results := await _complete_all([
		_identity.start_social_sign_in("", "http://127.0.0.1:8060/callback"),
		_identity.start_social_sign_in("google", " "),
		_identity.complete_sign_in_link(""),
		_identity.unlink_identity(" "),
	])
	for result in results:
		assert_str(result.error_code).is_equal("INVALID_ARGUMENT")


func test_account_calls_are_sent_to_the_platform() -> void:
	var results := await _complete_all([
		_identity.fetch_sign_in_providers(),
		_identity.start_social_sign_in("google", "http://127.0.0.1:8060/callback"),
		_identity.complete_social_sign_in("google", "code", "state"),
		_identity.request_sign_in_link("player@example.com"),
		_identity.complete_sign_in_link("token"),
		_identity.change_gamertag("x".repeat(64), "x".repeat(128)),
		_identity.change_password("old password", "new password"),
		_identity.set_password("new password"),
		_identity.fetch_linked_identities(),
		_identity.link_identity("google", "code", "state"),
		_identity.unlink_identity("identity-1"),
		_identity.sign_out_everywhere(),
		_identity.delete_account(),
	])
	for result in results:
		assert_str(result.error_code).is_equal("NETWORK_ERROR")
