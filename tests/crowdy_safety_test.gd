extends GdUnitTestSuite
## Offline tests of CrowdySafety: the checks it makes before sending. No account is needed: a
## stopped CrowdySafety runs every check before it would send, so a call that passes the checks
## fails with NOT_STARTED and one that does not with INVALID_ARGUMENT.

var _safety: CrowdySafety


func before_test() -> void:
	_safety = CrowdySafety.new()


func after_test() -> void:
	_safety.stop()
	_safety = null


## What a request completes with on the next poll, or null when it did not complete then.
func _complete(request: CrowdyRequest) -> CrowdyResult:
	var results: Array[CrowdyResult] = []
	request.completed.connect(func(result: CrowdyResult) -> void: results.append(result))
	_safety.poll()
	return results[0] if not results.is_empty() else null


func test_new_safety_is_stopped() -> void:
	assert_bool(_safety.is_started()).is_false()


func test_start_needs_a_started_session() -> void:
	assert_int(_safety.start(CrowdyGameSession.new())).is_equal(ERR_UNCONFIGURED)
	assert_bool(_safety.is_started()).is_false()


func test_stopped_safety_refuses_calls() -> void:
	var calls: Array[Callable] = [
		_safety.fetch_settings,
		_safety.set_settings.bind({"voice_send": CrowdySafety.SCOPE_CONTACTS}),
		_safety.request_parental_consent.bind(CrowdySafety.MEDIUM_VOICE, "parent@example.com"),
		_safety.fetch_contacts,
		_safety.fetch_contact_requests,
		_safety.request_contact.bind(17),
		_safety.accept_contact.bind(17),
		_safety.remove_contact.bind(17),
		_safety.fetch_blocks,
		_safety.block_player.bind(17),
		_safety.unblock_player.bind(17),
		_safety.report_player.bind(17, CrowdySafety.REASON_HARASSMENT, "Insults in chat"),
	]
	for call in calls:
		assert_str(_complete(call.call()).error_code).is_equal("NOT_STARTED")


func test_request_completes_on_poll_only() -> void:
	var request := _safety.fetch_blocks()
	var results: Array[CrowdyResult] = []
	request.completed.connect(func(result: CrowdyResult) -> void: results.append(result))
	assert_array(results).is_empty()
	_safety.poll()
	assert_array(results).has_size(1)


func test_settings_take_only_the_four_scopes() -> void:
	assert_str(_complete(_safety.set_settings({"volume": CrowdySafety.SCOPE_OFF})).error_code).is_equal("INVALID_ARGUMENT")
	assert_str(_complete(_safety.set_settings({"voice_send": "everyone"})).error_code).is_equal("INVALID_ARGUMENT")
	assert_str(_complete(_safety.set_settings({"video_receive": 7})).error_code).is_equal("INVALID_ARGUMENT")
	var every_key := {
		"voice_send": CrowdySafety.SCOPE_OFF,
		"voice_receive": CrowdySafety.SCOPE_CONTACTS,
		"video_send": CrowdySafety.SCOPE_EVERYONE,
		"video_receive": CrowdySafety.SCOPE_OFF,
	}
	assert_str(_complete(_safety.set_settings(every_key)).error_code).is_equal("NOT_STARTED")


func test_calls_about_a_player_need_a_player_id() -> void:
	for call: Callable in [_safety.request_contact, _safety.accept_contact, _safety.remove_contact,
			_safety.block_player, _safety.unblock_player]:
		assert_str(_complete(call.call(0)).error_code).is_equal("INVALID_ARGUMENT")
	assert_str(_complete(_safety.report_player(-3, CrowdySafety.REASON_OTHER)).error_code).is_equal("INVALID_ARGUMENT")


func test_parental_consent_needs_a_medium_and_an_email() -> void:
	assert_str(_complete(_safety.request_parental_consent(CrowdySafety.MEDIUM_VIDEO, "  ")).error_code).is_equal("INVALID_ARGUMENT")
	assert_str(_complete(_safety.request_parental_consent(5, "parent@example.com")).error_code).is_equal("INVALID_ARGUMENT")


func test_report_checks_its_reason_details_and_actor() -> void:
	assert_str(_complete(_safety.report_player(17, 99)).error_code).is_equal("INVALID_ARGUMENT")
	var too_long := "x".repeat(1001)
	assert_str(_complete(_safety.report_player(17, CrowdySafety.REASON_OTHER, too_long)).error_code).is_equal("INVALID_ARGUMENT")
	assert_str(_complete(_safety.report_player(17, CrowdySafety.REASON_OTHER, "", "", "not-an-actor")).error_code).is_equal("INVALID_ARGUMENT")
	var actor_id := "0123456789abcdef0123456789abcdef"
	var report := _safety.report_player(17, CrowdySafety.REASON_CHEATING, "x".repeat(1000), "2026-12-01T10:00:00Z", actor_id)
	assert_str(_complete(report).error_code).is_equal("NOT_STARTED")


func test_crowdy_autoload_owns_a_stopped_safety() -> void:
	assert_object(Crowdy.safety).is_instanceof(CrowdySafety)
	assert_bool(Crowdy.safety.is_started()).is_false()
