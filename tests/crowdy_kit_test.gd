extends GdUnitTestSuite
## Offline tests of CrowdyKit, the objects it hands out (queues, sessions, ratings,
## leaderboards, room directories, rooms, topics) and the Dictionary to hub data conversion behind their calls.
## No account or hub is needed: a stopped kit runs every check before it would send, so a call
## that passes the checks fails with NOT_STARTED and one that does not with INVALID_ARGUMENT.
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


func test_ranked_queue_is_its_own_object_per_pool() -> void:
	var ranked := _kit.ranked_queue("chess:ranked")
	assert_object(_kit.ranked_queue("chess:ranked")).is_same(ranked)
	assert_object(_kit.queue("chess:ranked")).is_not_same(ranked)
	assert_str(ranked.get_name()).is_equal("chess:ranked")
	assert_str(_complete(ranked.join()).error_code).is_equal("NOT_STARTED")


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


func test_one_object_per_name_for_ratings_rooms_and_topics() -> void:
	var pool := _kit.ratings("chess:ranked")
	assert_object(_kit.ratings("chess:ranked")).is_same(pool)
	assert_str(pool.get_pool()).is_equal("chess:ranked")

	var directory := _kit.rooms()
	assert_object(_kit.rooms("main")).is_same(directory)
	assert_object(_kit.rooms("tournaments")).is_not_same(directory)
	assert_str(directory.get_directory()).is_equal("main")

	var room := _kit.room("r1")
	assert_object(_kit.room("r1")).is_same(room)
	assert_str(room.get_key()).is_equal("r1")

	var topic := _kit.topic("table", "t1", "table")
	assert_object(_kit.topic("table", "t1", "table")).is_same(topic)
	assert_object(_kit.topic("table", "t1", "hands")).is_not_same(topic)
	assert_str(topic.get_node_type()).is_equal("table")
	assert_str(topic.get_key()).is_equal("t1")
	assert_str(topic.get_topic()).is_equal("table")


func test_stopped_ratings_refuse_calls() -> void:
	var pool := _kit.ratings("chess:ranked")
	for call: Callable in [pool.me, pool.lookup.bind(PackedInt64Array([2, 3])), pool.top, pool.around, pool.history, pool.watch]:
		assert_str(_complete(call.call()).error_code).is_equal("NOT_STARTED")
	assert_dict(pool.get_board()).is_empty()


func test_ratings_check_arguments_first() -> void:
	var pool := _kit.ratings("chess:ranked")
	for call: Callable in [
		pool.lookup.bind(PackedInt64Array()),
		pool.top.bind(0),
		pool.top.bind(101),
		pool.top.bind(10, -1),
		pool.around.bind(-1),
		pool.around.bind(51),
		pool.history.bind(0),
	]:
		assert_str(_complete(call.call()).error_code).is_equal("INVALID_ARGUMENT")


func test_one_leaderboard_object_per_name() -> void:
	var board := _kit.leaderboard("weekly")
	assert_object(_kit.leaderboard("weekly")).is_same(board)
	assert_object(_kit.leaderboard("all-time")).is_not_same(board)
	assert_str(board.get_name()).is_equal("weekly")


func test_stopped_leaderboard_refuses_calls() -> void:
	var board := _kit.leaderboard("weekly")
	for call: Callable in [board.top, board.top.bind(20, 40), board.around, board.around.bind(2, 17), board.me, board.season, board.watch]:
		assert_str(_complete(call.call()).error_code).is_equal("NOT_STARTED")
	assert_dict(board.get_board()).is_empty()


func test_leaderboard_checks_arguments_first() -> void:
	var board := _kit.leaderboard("weekly")
	for call: Callable in [board.top.bind(-1), board.top.bind(10, -1), board.around.bind(-1), board.around.bind(5, -17)]:
		assert_str(_complete(call.call()).error_code).is_equal("INVALID_ARGUMENT")

func test_stopped_directory_refuses_calls() -> void:
	var directory := _kit.rooms()
	for call: Callable in [
		directory.create.bind({"game": "chess", "visibility": "private"}),
		directory.list,
		directory.list.bind({"game": "chess"}),
		directory.find.bind("abc123"),
		directory.decline.bind("r1"),
		directory.find_player.bind("Ada"),
		directory.find_player.bind("Ada", "0001"),
		directory.watch,
		directory.watch_invites,
	]:
		assert_str(_complete(call.call()).error_code).is_equal("NOT_STARTED")
	assert_array(directory.get_rooms()).is_empty()
	assert_array(directory.get_invites()).is_empty()


func test_directory_checks_arguments_first() -> void:
	var directory := _kit.rooms()
	for call: Callable in [
		directory.create.bind({"name": "no game"}),
		directory.create.bind({"game": "chess", "position": Vector2.ZERO}),
		directory.find.bind("  "),
		directory.decline.bind(""),
		directory.find_player.bind(" "),
	]:
		assert_str(_complete(call.call()).error_code).is_equal("INVALID_ARGUMENT")


func test_stopped_room_refuses_calls() -> void:
	var room := _kit.room("r1")
	for call: Callable in [
		room.join,
		room.join.bind("ABC123"),
		room.spectate,
		room.leave,
		room.invite.bind(2),
		room.invite.bind(3, true),
		room.uninvite.bind(2),
		room.kick.bind(2),
		room.configure.bind({"max_players": 4}),
		room.ready,
		room.start_game,
		room.act.bind({"from": "e2", "to": "e4"}),
		room.act.bind({"move": "draw", "ops": [{"op": "move", "from": "deck", "to": "hand", "count": 1}]}),
		room.report_result.bind({"winner": 1}),
		room.resign,
		room.watch,
		room.refresh,
	]:
		assert_str(_complete(call.call()).error_code).is_equal("NOT_STARTED")
	assert_dict(room.get_state()).is_empty()
	assert_dict(room.get_private()).is_empty()
	assert_str(room.get_role()).is_empty()
	assert_bool(room.is_host()).is_false()
	assert_bool(room.is_my_turn()).is_false()
	assert_int(room.current_turn()).is_equal(0)


func test_room_checks_arguments_first() -> void:
	var room := _kit.room("r1")
	for call: Callable in [
		room.invite.bind(0),
		room.kick.bind(-5),
		room.report_result.bind({}),
		room.act.bind({"piece": Vector2i(1, 2)}),
	]:
		assert_str(_complete(call.call()).error_code).is_equal("INVALID_ARGUMENT")


func test_stopped_topic_refuses_calls() -> void:
	var topic := _kit.topic("table", "t1", "table")
	for call: Callable in [topic.watch, topic.resync]:
		assert_str(_complete(call.call()).error_code).is_equal("NOT_STARTED")
	assert_bool(topic.is_watching()).is_false()
	assert_dict(topic.get_state()).is_empty()


func test_call_hub_checks_then_needs_a_started_kit() -> void:
	assert_str(_complete(_kit.call_hub("rooms", "main", "list")).error_code).is_equal("NOT_STARTED")
	assert_str(_complete(_kit.call_hub("rooms", "main", "list", {"game": "chess"}, true)).error_code).is_equal("NOT_STARTED")
	assert_str(_complete(_kit.call_hub("", "main", "list")).error_code).is_equal("INVALID_ARGUMENT")
	assert_str(_complete(_kit.call_hub("rooms", "main", "list", {"at": Vector3.ONE})).error_code).is_equal("INVALID_ARGUMENT")
