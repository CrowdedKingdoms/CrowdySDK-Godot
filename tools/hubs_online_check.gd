extends Control
## Checks a deploy of the app's hubs (hubs/README.md) with two real players: rooms, invites,
## hidden piles and counters, dice, results, ratings and the ranked queue.
##
## Open hubs_online_check.tscn, run it (F6), type two accounts that can play the app (confirmed
## email, documents accepted) and press Run. It signs both in, so it runs by hand, never in the
## offline tests. Each run plays one rated game, so it moves both accounts' ratings in the pool
## [constant POOL].

## A pool of its own, so the check never touches a real game's ladder.
const POOL := "hubcheck:ranked"
## How long one hub answer, or one awaited change, may take.
const TIMEOUT_S := 20
## The room hub retries rating.record every 30 s, so the rating may change that much later.
const RATING_TIMEOUT_S := 45

var _failures := 0
var _players: Array[Account] = []

@onready var _email_a: LineEdit = %EmailA
@onready var _password_a: LineEdit = %PasswordA
@onready var _email_b: LineEdit = %EmailB
@onready var _password_b: LineEdit = %PasswordB
@onready var _run_button: Button = %Run
@onready var _output: TextEdit = %Output


## One signed-in account with its own session and kit, as a game would have through the
## Crowdy autoload.
class Account:
	var label: String
	var email: String
	var password: String
	var identity: CrowdyIdentity
	var session := CrowdyGameSession.new()
	var kit := CrowdyKit.new()

	func _init(p_label: String, p_email: String, p_password: String, api_url: String) -> void:
		label = p_label
		email = p_email
		password = p_password
		identity = CrowdyIdentity.create(api_url, false)

	func poll() -> void:
		identity.poll()
		session.poll()
		kit.poll()

	func id() -> int:
		return kit.get_player_id()


func _process(_delta: float) -> void:
	for player in _players:
		player.poll()


func _on_run_pressed() -> void:
	_run_button.disabled = true
	_output.text = ""
	_failures = 0
	var api_url: String = ProjectSettings.get_setting("crowdy/api_url", "")
	var app_id: String = ProjectSettings.get_setting("crowdy/app_id", "")
	var a := Account.new("A", _email_a.text.strip_edges(), _password_a.text, api_url)
	var b := Account.new("B", _email_b.text.strip_edges(), _password_b.text, api_url)
	_players = [a, b]

	if await _sign_in(a, app_id) and await _sign_in(b, app_id):
		var before := await _ratings(a, b)
		var key := await _check_room(a, b)
		if not key.is_empty():
			await _check_ratings(a, b, before)
		await _check_ranked_queue(a, b)

	for player in _players:
		player.kit.stop()
		player.session.stop()
	_players = []
	_log("\n%s: %d failed check(s)" % ["FAILED" if _failures else "PASSED", _failures])
	_run_button.disabled = false


# --- The checks ---------------------------------------------------------------------------

func _sign_in(player: Account, app_id: String) -> bool:
	if player.email.is_empty() or player.password.is_empty():
		return _check(false, "player %s signs in" % player.label, "type player %s's email and password" % player.label)
	var result := await _await(player.identity.sign_in(player.email, player.password))
	if not _check_ok(result, "player %s signs in" % player.label):
		return false
	result = await _await(player.identity.mint_app_token(app_id))
	if not _check_ok(result, "player %s gets an app token" % player.label):
		return false
	result = await _await(player.session.start(result.data, {}))
	if not _check_ok(result, "player %s starts a session" % player.label):
		return false
	return _check(player.kit.start(player.session) == OK and player.id() > 0,
			"player %s starts the kit" % player.label, "player id %d" % player.id())


## Both players' entries in [constant POOL], or an empty Array when the rating hub fails.
func _ratings(a: Account, b: Account) -> Array:
	var entries := []
	for player in [a, b]:
		var me := await _await(player.kit.ratings(POOL).me())
		if not _check_ok(me, "rating.me answers player %s" % player.label):
			return []
		entries.append(me.data)
	_log("  ratings before: A %d, B %d" % [entries[0].rating, entries[1].rating])
	return entries


## Plays one private ranked game that A wins. Answers the room's key, or "" when it broke off.
func _check_room(a: Account, b: Account) -> String:
	var created := await _await(a.kit.rooms().create({
			"game": "hubcheck", "visibility": "private", "ranked": POOL, "config": {
				"piles": {
					"deck": {"visibility": "secret", "items": range(1, 11)},
					"hand": {"visibility": "owner", "per_player": true},
					"choice": {"visibility": "owner", "per_player": true, "writable": true}},
				"counters": {"gold": {"visibility": "owner", "per_player": true, "start": 5}}}}))
	if not _check_ok(created, "rooms.create makes a private room"):
		return ""
	var key: String = created.data.key
	var code: String = created.data.code
	_check(code.length() == 6, "the room has a 6-character code", code)

	var found := await _await(b.kit.rooms().find(code.to_lower()))
	_check(found.ok and found.data.key == key, "rooms.find finds it by its code", _describe(found))

	var room_a := a.kit.room(key)
	var room_b := b.kit.room(key)
	var peek := await _await(room_b.refresh())
	_check(peek.error_code == "forbidden", "a private room is hidden from others", _describe(peek))

	_check_ok(await _await(room_a.watch()), "the host watches the room")
	_check_ok(await _await(room_a.invite(b.id())), "the host invites B")
	_check_ok(await _await(b.kit.rooms().watch_invites()), "B watches their invites")
	var invited := await _until(func() -> bool:
			return b.kit.rooms().get_invites().any(func(i: Dictionary) -> bool: return i.room == key))
	_check(invited, "B's invites list the room", str(b.kit.rooms().get_invites()))

	_check_ok(await _await(room_b.join()), "B joins by the invite, without the code")
	_check_ok(await _await(room_b.watch()), "B watches the room")
	_check_ok(await _await(room_a.ready()), "A readies")
	_check_ok(await _await(room_b.ready()), "B readies")
	if not _check_ok(await _await(room_a.start_game()), "the host starts the game"):
		return ""
	var playing := await _until(func() -> bool: return room_b.get_state().get("phase") == "playing")
	_check(playing and room_a.is_my_turn(), "the game is on and A moves first", str(room_a.get_state().get("waiting")))

	# A deals three cards to each from the secret deck and gains 2 gold.
	_check_ok(await _await(room_a.act({"move": "deal", "ops": [
			{"op": "move", "from": "deck", "to": "hand:%d" % a.id(), "count": 3},
			{"op": "move", "from": "deck", "to": "hand:%d" % b.id(), "count": 3},
			{"op": "add", "counter": "gold", "amount": 2}]})), "A deals from the secret deck")
	var not_yours := await _await(room_a.act({"move": "again"}))
	_check(not_yours.error_code == "not_your_turn", "A cannot move twice", _describe(not_yours))

	await _await(room_a.refresh())
	await _await(room_b.refresh())
	var hand_a := "hand:%d" % a.id()
	var hand_b := "hand:%d" % b.id()
	var view_a := room_a.get_private()
	var view_b := room_b.get_private()
	_check(view_a.get("piles", {}).get(hand_a, []).size() == 3, "A reads their own hand", str(view_a))
	_check(view_a.get("counters", {}).get("gold:%d" % a.id()) == 7, "A's hidden gold went from 5 to 7", str(view_a))
	_check(view_b.get("piles", {}).get(hand_b, []).size() == 3 and not view_b.get("piles", {}).has(hand_a),
			"B reads their own hand and not A's", str(view_b))
	var shared: Dictionary = room_b.get_state().get("state", {})
	_check(shared.get("pile_sizes", {}).get("deck") == 4 and not shared.get("piles", {}).has("deck"),
			"everyone sees pile sizes, nobody the deck", str(shared))

	# B rolls two dice, seals a choice and hands the turn back to A.
	_check_ok(await _await(room_b.act({"move": "roll", "next": a.id(), "ops": [
			{"op": "roll", "dice": 2, "sides": 6},
			{"op": "put", "pile": "choice", "items": ["rock"]}]})), "B rolls and seals a choice")
	await _await(room_a.refresh())
	var rolled: Dictionary = room_a.get_state().moves[-1]
	var dice: Array = rolled.get("rolls", [[]])[0]
	_check(dice.size() == 2 and dice.all(func(n: int) -> bool: return n >= 1 and n <= 6),
			"the hub rolled two dice", str(rolled))
	_check(room_a.is_my_turn(), "next gave the turn back to A", str(room_a.get_state().get("waiting")))

	# A shows their hand to everyone.
	_check_ok(await _await(room_a.act({"move": "show", "ops": [{"op": "reveal", "pile": "hand"}]})), "A reveals their hand")
	await _await(room_b.refresh())
	var revealed: Array = room_b.get_state().moves[-1].get("revealed", [])
	_check(revealed.size() == 1 and revealed[0].items.size() == 3, "B sees the revealed cards", str(revealed))

	_check_ok(await _await(room_a.report_result({"winner": a.id()})), "A reports A won")
	_check_ok(await _await(room_b.report_result({"winner": a.id()})), "B reports A won")
	var finished := await _until(func() -> bool: return room_a.get_state().get("phase") == "finished")
	var end: Dictionary = room_a.get_state()
	_check(finished and end.get("result", {}).get("winner") == a.id(), "the result stands", str(end.get("result")))
	_check(end.get("state", {}).has("final"), "the hidden piles show once it is over", str(end.get("state", {}).keys()))

	room_a.unwatch()
	room_b.unwatch()
	b.kit.rooms().unwatch()
	await _await(room_b.leave())
	await _await(room_a.leave())
	return key


func _check_ratings(a: Account, b: Account, before: Array) -> void:
	if before.is_empty():
		return
	var after := []
	var rated := await _until(func() -> bool:
			after.clear()  # a lambda captures by value: change the Array, never reassign it
			for player in [a, b]:
				var me := await _await(player.kit.ratings(POOL).me())
				if not me.ok:
					return false
				after.append(me.data)
			return after[0].games > before[0].games and after[1].games > before[1].games,
			RATING_TIMEOUT_S)
	if not _check(rated, "the rating hub recorded the game", str(after)):
		return
	_log("  ratings after: A %d, B %d" % [after[0].rating, after[1].rating])
	_check(after[0].rating > before[0].rating and after[1].rating < before[1].rating,
			"the winner gained, the loser lost", "")
	var history := await _await(a.kit.ratings(POOL).history(1))
	_check(history.ok and history.data.size() == 1, "rating.history lists the game", _describe(history))


func _check_ranked_queue(a: Account, b: Account) -> void:
	var queue_a := a.kit.ranked_queue(POOL)
	var queue_b := b.kit.ranked_queue(POOL)
	if not (_check_ok(await _await(queue_a.join()), "A joins the ranked queue")
			and _check_ok(await _await(queue_b.join()), "B joins the ranked queue")):
		await _await(queue_a.leave())
		return
	var proposed := await _until(func() -> bool:
			var place := await _await(queue_a.status())
			return place.ok and place.data.get("state") == "proposed")
	if not _check(proposed, "the queue proposes a match", str(queue_a.get_place())):
		await _await(queue_a.leave())
		await _await(queue_b.leave())
		return
	_check(queue_a.get_place().get("ratings", {}).size() == 2, "the proposal carries both ratings", str(queue_a.get_place()))
	_check_ok(await _await(queue_a.accept()), "A accepts")
	_check_ok(await _await(queue_b.accept()), "B accepts")
	var matched := await _until(func() -> bool:
			var place := await _await(queue_a.status())
			return place.ok and place.data.get("state") == "matched")
	var key: String = queue_a.get_place().get("session", "")
	if not _check(matched and not key.is_empty(), "the queue made a room", str(queue_a.get_place())):
		return

	var room_a := a.kit.room(key)
	var room_b := b.kit.room(key)
	_check_ok(await _await(room_a.join()), "A joins the reserved room")
	_check_ok(await _await(room_b.join()), "B joins the reserved room")
	var state := await _await(room_a.refresh())
	_check(state.ok and room_a.get_state().get("ranked") == POOL and room_a.is_host(),
			"the room is ranked in the pool and the first to join hosts", str(room_a.get_state()))
	await _await(room_b.leave())
	await _await(room_a.leave())


# --- Helpers ------------------------------------------------------------------------------

## The request's result, or a TIMEOUT failure after [constant TIMEOUT_S].
func _await(request: CrowdyRequest) -> CrowdyResult:
	var results: Array[CrowdyResult] = []
	request.completed.connect(func(result: CrowdyResult) -> void: results.append(result))
	var deadline := Time.get_ticks_msec() + TIMEOUT_S * 1000.0
	while results.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return results[0] if not results.is_empty() else CrowdyResult.failure("TIMEOUT", "no answer in %d s" % TIMEOUT_S)


## Waits until [param condition] (which may await) holds, checking it twice a second.
func _until(condition: Callable, timeout_s := TIMEOUT_S) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_s * 1000.0
	while Time.get_ticks_msec() < deadline:
		if await condition.call():
			return true
		await get_tree().create_timer(0.5).timeout
	return false


func _check(passed: bool, what: String, detail: String) -> bool:
	if passed:
		_log("PASS  " + what)
	else:
		_failures += 1
		_log("FAIL  %s\n      %s" % [what, detail])
	return passed


func _check_ok(result: CrowdyResult, what: String) -> bool:
	return _check(result.ok, what, _describe(result))


func _describe(result: CrowdyResult) -> String:
	return str(result.data) if result.ok else "%s: %s" % [result.error_code, result.error_message]


## Shows a line in the output box (select it there to copy it) and in Godot's Output panel.
func _log(line: String) -> void:
	print(line)
	_output.text += line + "\n"
	_output.scroll_vertical = _output.get_line_count()
