@tool
extends VBoxContainer
## Crowdy Studio's main screen: the pages on the left, the open one on the right, and above them
## the environment, the app and the account they work with.

const Backends := preload("res://addons/crowdy_sdk/editor/platform/backends.gd")
const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")
const AccountGates := preload("res://addons/crowdy_sdk/editor/ui/account_gates.gd")
const SetupPage := preload("res://addons/crowdy_sdk/editor/ui/pages/setup_page.gd")
const AccountPage := preload("res://addons/crowdy_sdk/editor/ui/pages/account_page.gd")
const AppsPage := preload("res://addons/crowdy_sdk/editor/ui/pages/apps_page.gd")
const ComputePage := preload("res://addons/crowdy_sdk/editor/ui/pages/compute_page.gd")
const DeployPage := preload("res://addons/crowdy_sdk/editor/ui/pages/deploy_page.gd")
const HubLogsPage := preload("res://addons/crowdy_sdk/editor/ui/pages/hub_logs_page.gd")
const TiersPage := preload("res://addons/crowdy_sdk/editor/ui/pages/tiers_page.gd")
const PlayersPage := preload("res://addons/crowdy_sdk/editor/ui/pages/players_page.gd")
const GroupsPage := preload("res://addons/crowdy_sdk/editor/ui/pages/groups_page.gd")
const GridsPage := preload("res://addons/crowdy_sdk/editor/ui/pages/grids_page.gd")
const GroupsApi := preload("res://addons/crowdy_sdk/editor/platform/groups_api.gd")
const InspectorPage := preload("res://addons/crowdy_sdk/editor/ui/pages/inspector_page.gd")
const RunningGames := preload("res://addons/crowdy_sdk/editor/inspector/running_games.gd")

const _SIDEBAR_WIDTH := 180

var _session: StudioSession
var _gates: AccountGates
var _summary := Label.new()
var _sign_out := Button.new()
var _web_console := Button.new()
var _sidebar := ItemList.new()
var _pages := MarginContainer.new()


func _init(session: StudioSession, games: RunningGames) -> void:
	_session = session
	_gates = AccountGates.new(session)
	size_flags_vertical = SIZE_EXPAND_FILL
	size_flags_horizontal = SIZE_EXPAND_FILL
	_build_header()
	_build_pages(games)
	session.sign_in_changed.connect(_update_header)
	session.app_changed.connect(_update_header)
	_update_header()


func _process(_delta: float) -> void:
	_session.poll()


## Opens the page titled [param title].
func open_page(title: String) -> void:
	for i in _pages.get_child_count():
		_pages.get_child(i).visible = _pages.get_child(i).name == title
		if _pages.get_child(i).name == title:
			_sidebar.select(i)


func _build_header() -> void:
	var header := HBoxContainer.new()
	add_child(header)
	_summary.size_flags_horizontal = SIZE_EXPAND_FILL
	header.add_child(_summary)
	_web_console.text = "Web console"
	_web_console.tooltip_text = "Opens the Studio website, for what is not here: organizations, members and billing."
	_web_console.pressed.connect(func() -> void: OS.shell_open(Backends.web_console(_session.api_url)))
	header.add_child(_web_console)
	_sign_out.text = "Sign out"
	_sign_out.pressed.connect(_session.sign_out)
	header.add_child(_sign_out)


func _build_pages(games: RunningGames) -> void:
	var split := HSplitContainer.new()
	split.size_flags_vertical = SIZE_EXPAND_FILL
	add_child(split)
	_sidebar.custom_minimum_size.x = _SIDEBAR_WIDTH
	_sidebar.item_selected.connect(func(index: int) -> void: open_page(_pages.get_child(index).name))
	split.add_child(_sidebar)
	_pages.size_flags_horizontal = SIZE_EXPAND_FILL
	split.add_child(_pages)

	var setup := SetupPage.new(_session, _gates)
	var apps := AppsPage.new(_session, _gates)
	_add_page("Setup", setup)
	_add_page("Account", AccountPage.new(_session, _gates))
	_add_page("Apps", apps)
	_add_page("Server Compute", ComputePage.new(_session, _gates))
	_add_page("Deploy hubs", DeployPage.new(_session, _gates))
	_add_page("Hub logs", HubLogsPage.new(_session, _gates))
	_add_page("Access tiers", TiersPage.new(_session, _gates))
	_add_page("Players", PlayersPage.new(_session, _gates))
	_add_page("Teams", GroupsPage.new(_session, _gates, GroupsApi.TEAM))
	_add_page("Channels", GroupsPage.new(_session, _gates, GroupsApi.CHANNEL))
	_add_page("Grids", GridsPage.new(_session, _gates))
	_add_page("Inspector", InspectorPage.new(_session, _gates, games))
	setup.create_app_requested.connect(func() -> void:
		open_page("Apps")
		apps.create_app())
	open_page("Setup" if not _session.is_signed_in() else "Apps")


func _add_page(title: String, page: Control) -> void:
	page.name = title
	page.visible = false
	_pages.add_child(page)
	_sidebar.add_item(title)


func _update_header() -> void:
	_summary.text = "%s  |  %s" % [Backends.name_of(_session.api_url),
			"No app chosen" if _session.app_id.is_empty() else "App %s" % _session.app_id]
	_sign_out.disabled = not _session.is_signed_in()
	_web_console.disabled = Backends.web_console(_session.api_url).is_empty()
