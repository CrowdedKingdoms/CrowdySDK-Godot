extends GdUnitTestSuite
## Offline tests of CrowdyIdentity's player profiles: the checks it makes before sending.
## Nothing listens at the API address, so a request that is sent fails with NETWORK_ERROR.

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
	var results: Array[CrowdyResult] = []
	request.completed.connect(func(result: CrowdyResult) -> void: results.append(result))
	while results.is_empty():
		_identity.poll()
		await get_tree().process_frame
	return results[0]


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
