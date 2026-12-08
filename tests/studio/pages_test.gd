extends GdUnitTestSuite
## Crowdy Studio's pages: each shows an app, and what players notice is sent only once confirmed.
## The platform is a stand-in on this machine.

const FakePlatform := preload("uid://cw3prihsfms1l")
const CrowdyScript := preload("uid://b67ywx25ua2fp")
const InspectorReporter := preload("uid://bufnua3wvwbqk")
const SampleApp := preload("uid://dyjwly31x7eid")
const StudioSession := preload("uid://cj5mpycvppi7r")
const RunningGames := preload("uid://dpqivfu73oimv")
const StudioMain := preload("uid://bqtrw6g2x62d8")
const StudioPage := preload("uid://di1is4cqso5ip")

var _platform: FakePlatform
var _session: StudioSession
var _studio: StudioMain
var _games: RunningGames


func before_test() -> void:
	_platform = auto_free(FakePlatform.new())
	_platform.answers.merge(SampleApp.answers)
	add_child(_platform)
	_session = StudioSession.new(_platform.url, SampleApp.APP_ID, create_temp_dir("pages"))
	_games = RunningGames.new()
	_studio = auto_free(StudioMain.new(_session, _games))
	add_child(_studio)
	await _session.sign_in_with(_session.identity.sign_in("dev@example.com", "password"))


func after_test() -> void:
	_session = null


func _page(title: String) -> StudioPage:
	return _studio.find_child(title, true, false)


func _open(title: String) -> StudioPage:
	_studio.open_page(title)
	var page := _page(title)
	await page.refresh()
	while page._loading:
		await get_tree().process_frame
	return page


func test_every_page_shows_the_app() -> void:
	for title: String in ["Setup", "Account", "Apps", "Server Compute", "Deploy hubs", "Hub logs",
			"Access tiers", "Players", "Teams", "Channels", "Grids"]:
		var page := await _open(title)
		assert_str(page._status.text).override_failure_message("%s: %s" % [title, page._status.text]).is_empty()
		assert_bool(page._scroll.visible).is_true()


func test_a_page_asks_everything_at_once() -> void:
	await _open("Apps")
	_platform.requests.clear()
	_platform.latency_msec = 60_000
	_studio.open_page("Access tiers")
	for i in 60:
		await get_tree().process_frame
	assert_array(_platform.operations()).contains_exactly_in_any_order(
			["RuntimePermissions", "AppAccessTiers", "AppFeatures", "TierFeatures"])
	_platform.latency_msec = 0
	var page := await _open("Access tiers")
	assert_array(page._permission_keys).is_equal(SampleApp.answers.RuntimePermissions)
	assert_str(page._tiers._items()[0].get_text(0)).is_equal("Free")


func test_one_refused_read_is_shown_and_hides_the_page() -> void:
	_platform.answers["AppFeatures"] = FakePlatform.refusal("FORBIDDEN", "No permission.")
	var page := await _open("Access tiers")
	assert_str(page._status.text).contains("No permission.")
	assert_bool(page._scroll.visible).is_false()


func test_logs_of_a_type_that_is_gone_become_those_of_all() -> void:
	var page := await _open("Hub logs")
	page._type.select(page._type.item_count - 1)
	assert_str(page._type.get_selected_metadata()).is_not_empty()
	_platform.answers["ExecVersions"] = []
	await _open("Hub logs")
	assert_str(page._type.get_selected_metadata()).is_empty()
	assert_bool(_platform.variables_of("ExecLogs").has("nodeType")).is_false()


func test_an_app_of_another_organization_has_no_settings() -> void:
	_session.app_id = "85"
	var page := await _open("Apps")
	assert_bool(page._scroll.visible).is_true()
	assert_bool(page._details.visible).is_false()
	assert_str(page._status.text).contains("App 85 is not one of")


func test_nothing_is_sent_until_studio_is_opened() -> void:
	await _open("Apps")
	var sent := _platform.requests.size()
	_studio.free()
	_studio = auto_free(StudioMain.new(_session, _games))
	_studio.visible = false
	add_child(_studio)
	for i in 30:
		await get_tree().process_frame
	assert_int(_platform.requests.size()).is_equal(sent)
	_studio.visible = true
	await _open("Apps")
	assert_int(_platform.requests.size()).is_greater(sent)


func test_a_page_that_cannot_load_shows_nothing_of_the_earlier_app() -> void:
	var page := await _open("Teams")
	assert_bool(page._scroll.visible).is_true()
	_platform.answers["Teams"] = FakePlatform.refusal("FORBIDDEN", "No permission.")
	_session.app_id = "84"
	assert_bool(page._scroll.visible).is_false()
	await _open("Teams")
	assert_bool(page._scroll.visible).is_false()
	assert_str(page._status.text).contains("No permission.")


func test_a_page_loads_again_when_the_environment_changes_while_it_loads() -> void:
	var page := await _open("Setup")
	var other: FakePlatform = auto_free(FakePlatform.new())
	other.answers["AvailableLoginProviders"] = []
	add_child(other)
	page.refresh()
	assert_bool(page._loading).is_true()
	_session.use_backend(other.url)
	for i in 60:
		await get_tree().process_frame
	assert_bool(page._loading).is_false()
	assert_bool(page._sign_in.visible).is_true()


func test_hubs_are_deployed_once() -> void:
	_platform.answers["ExecDeploy"] = {"version": 4}
	var page := await _open("Deploy hubs")
	page._types.add_checks(func(type: Dictionary) -> bool: return type.name == "world")
	await page._on_build_pressed()
	assert_bool(page._deploy.disabled).is_false()
	page._deploy.pressed.emit()
	await get_tree().process_frame
	var dialog: ConfirmationDialog = _studio.find_children("*", "ConfirmationDialog", true, false)[0]
	dialog.get_ok_button().pressed.emit()
	while "ExecDeploy" not in _platform.operations():
		assert_bool(page._deploy.disabled or dialog.is_inside_tree()).is_true()
		await get_tree().process_frame
	while page._status.text != "Live: version 4.":
		await get_tree().process_frame
	assert_bool(page._deploy.disabled).is_true()


func test_a_version_is_activated_only_once_confirmed() -> void:
	_platform.answers["ExecActivateVersion"] = SampleApp.answers.ExecAppStatus
	var page := await _open("Server Compute")
	page._versions.choose("version", 2)
	page._update_buttons()

	page._activate.pressed.emit()
	await _answer_dialog(false)
	assert_array(_platform.operations()).not_contains(["ExecActivateVersion"])

	page._activate.pressed.emit()
	await _answer_dialog(true)
	while "ExecActivateVersion" not in _platform.operations():
		await get_tree().process_frame
	assert_dict(_platform.variables_of("ExecActivateVersion")).is_equal({"appId": SampleApp.APP_ID, "version": 2.0})
	await _open("Server Compute")


func test_the_inspector_shows_the_running_game() -> void:
	var page := await _open("Inspector")
	assert_str(page._status.text).contains("No game is running")

	# The game's side, answering as if the debugger were between them.
	var crowdy: Node = auto_free(CrowdyScript.new())
	var reporter := InspectorReporter.new(crowdy)
	_games.snapshot_requested.connect(func(id: int) -> void: _games.snapshot_received.emit(id, reporter.snapshot()))
	_games.add(0)
	var shown: Array = page._state._items().map(func(item: TreeItem) -> String: return "%s: %s" % [item.get_text(1), item.get_text(2)])
	assert_array(shown).contains(["State: stopped", "Joined: No", "Player Id: 0"])

	_games.remove(0)
	assert_str(page._status.text).contains("No game is running")


func _answer_dialog(confirmed: bool) -> void:
	await get_tree().process_frame
	var dialog: ConfirmationDialog = _studio.find_children("*", "ConfirmationDialog", true, false)[0]
	(dialog.get_ok_button() if confirmed else dialog.get_cancel_button()).pressed.emit()
	for i in 3:
		await get_tree().process_frame
