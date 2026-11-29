extends GdUnitTestSuite
## Offline tests of CrowdyKit and the Dictionary to hub data conversion behind
## CrowdyKitSession.act() and configure(). No account or hub is needed: a stopped kit runs
## every check before it would send, so a call that passes the conversion fails with
## NOT_STARTED and one that does not fails with INVALID_ARGUMENT.
##
## The other direction (hub answers to Dictionary) needs a running hub and is covered by the
## kit_match demo.

var _kit: CrowdyKit


func before_test() -> void:
	_kit = CrowdyKit.new()


func after_test() -> void:
	_kit.stop()
	_kit = null


## What a request completes with on the next poll, or null when it did not complete then.
func _complete(request: CrowdyRequest) -> CrowdyResult:
	var results: Array[CrowdyResult] = []
	request.completed.connect(func(result: CrowdyResult) -> void: results.append(result))
	_kit.poll()
	return results[0] if not results.is_empty() else null


func test_new_kit_is_stopped() -> void:
	assert_bool(_kit.is_started()).is_false()
	assert_int(_kit.get_player_id()).is_equal(0)


func test_start_needs_a_started_session() -> void:
	assert_int(_kit.start(CrowdyGameSession.new())).is_equal(ERR_UNCONFIGURED)
	assert_bool(_kit.is_started()).is_false()


func test_one_object_per_name() -> void:
	var queue := _kit.queue("casual")
	assert_object(_kit.queue("casual")).is_same(queue)
	assert_object(_kit.queue("ranked")).is_not_same(queue)
	assert_str(queue.get_name()).is_equal("casual")

	var session := _kit.session("m1")
	assert_object(_kit.session("m1")).is_same(session)
	assert_str(session.get_key()).is_equal("m1")


func test_stopped_queue_refuses_calls() -> void:
	var queue := _kit.queue("casual")
	for call: Callable in [queue.join.bind(1200, PackedInt64Array([2, 3])), queue.leave, queue.accept, queue.decline, queue.status]:
		assert_str(_complete(call.call()).error_code).is_equal("NOT_STARTED")
	assert_dict(queue.get_place()).is_empty()


func test_stopped_session_refuses_calls() -> void:
	var session := _kit.session("m1")
	for call: Callable in [session.join, session.leave, session.ready.bind(true), session.start_game, session.watch]:
		assert_str(_complete(call.call()).error_code).is_equal("NOT_STARTED")
	assert_dict(session.get_state()).is_empty()
	assert_bool(session.is_my_turn()).is_false()
	assert_int(session.current_turn()).is_equal(0)


func test_request_completes_on_poll_only() -> void:
	var request := _kit.session("m1").join()
	var results: Array[CrowdyResult] = []
	request.completed.connect(func(result: CrowdyResult) -> void: results.append(result))
	assert_array(results).is_empty()
	_kit.poll()
	assert_array(results).has_size(1)


func test_hub_data_accepts_json_values() -> void:
	var action := {
		"points": 3,
		&"name": "move",
		"ratio": 0.5,
		"done": false,
		"nothing": null,
		"list": [1, 2.5, "x", [true], {"deep": -7}],
	}
	# Accepted by the conversion: refused only because the kit is stopped.
	assert_str(_complete(_kit.session("m1").act(action)).error_code).is_equal("NOT_STARTED")
	assert_str(_complete(_kit.session("m1").configure({"max_players": 2})).error_code).is_equal("NOT_STARTED")


@warning_ignore("unused_parameter")
func test_hub_data_refuses_non_json_values(data: Dictionary, test_parameters := [
	[{1: "an int key"}],
	[{"position": Vector2(1, 2)}],
	[{"object": RefCounted.new()}],
	[{"list": [Color.RED]}],
	[{"nested": {"bytes": PackedByteArray([1])}}],
]) -> void:
	var result := _complete(_kit.session("m1").act(data))
	assert_str(result.error_code).is_equal("INVALID_ARGUMENT")
	assert_str(result.error_message).is_not_empty()


func test_hub_data_refuses_too_deep_nesting() -> void:
	var data := {}
	var level := data
	for i in 70:
		level["next"] = {}
		level = level["next"]
	assert_str(_complete(_kit.session("m1").configure(data)).error_code).is_equal("INVALID_ARGUMENT")


func test_hub_data_refuses_a_dictionary_holding_itself() -> void:
	var data := {}
	data["self"] = data
	var result := _complete(_kit.session("m1").act(data))
	data.clear()  # Breaks the reference cycle.
	assert_str(result.error_code).is_equal("INVALID_ARGUMENT")
