extends GdUnitTestSuite
## What Crowdy Studio makes of apps: their identifiers, and writing one to the project.

const AppsApi := preload("res://addons/crowdy_sdk/editor/platform/apps_api.gd")
const Backends := preload("res://addons/crowdy_sdk/editor/platform/backends.gd")
const ConfigSync := preload("res://addons/crowdy_sdk/editor/platform/config_sync.gd")

const SETTINGS := ["crowdy/api_url", "crowdy/app_id"]

var _saved := {}


func before_test() -> void:
	for setting: String in SETTINGS:
		_saved[setting] = ProjectSettings.get_setting(setting)


func after_test() -> void:
	for setting: String in SETTINGS:
		ProjectSettings.set_setting(setting, _saved[setting])


func test_identifiers_are_made_from_names() -> void:
	assert_str(AppsApi.slug_of("My Great Game!")).is_equal("my-great-game")
	assert_str(AppsApi.slug_of("  --Chess & Go 2--  ")).is_equal("chess-go-2")
	assert_str(AppsApi.slug_of("!!!")).is_empty()
	assert_int(AppsApi.slug_of("x".repeat(200)).length()).is_equal(128)


func test_an_empty_api_url_is_production() -> void:
	assert_str(Backends.resolve("")).is_equal(Backends.PRODUCTION)
	assert_str(Backends.resolve(" https://ck.dev.crowdedkingdoms.com/ ")).is_equal(Backends.DEVELOPMENT)
	assert_array(Array(Backends.choices("http://localhost:3000"))).contains(["http://localhost:3000"])


func test_sync_changes_only_what_differs() -> void:
	ProjectSettings.set_setting("crowdy/api_url", Backends.DEVELOPMENT)
	ProjectSettings.set_setting("crowdy/app_id", "83")
	assert_array(ConfigSync.changes(Backends.DEVELOPMENT, "83")).is_empty()
	assert_array(ConfigSync.changes(Backends.DEVELOPMENT, "84")).is_equal(
			[{"setting": "crowdy/app_id", "from": "83", "to": "84"}])


func test_sync_writes_the_settings_a_game_reads() -> void:
	ProjectSettings.set_setting("crowdy/api_url", "")
	ProjectSettings.set_setting("crowdy/app_id", "")
	ConfigSync.apply(ConfigSync.changes(Backends.PRODUCTION, "84"))
	assert_str(ProjectSettings.get_setting("crowdy/api_url")).is_equal(Backends.PRODUCTION)
	assert_str(ProjectSettings.get_setting("crowdy/app_id")).is_equal("84")

	var path := create_temp_dir("config_sync").path_join("project.godot")
	assert_int(ProjectSettings.save_custom(path)).is_equal(OK)
	var written := ConfigFile.new()
	assert_int(written.load(path)).is_equal(OK)
	assert_str(written.get_value("crowdy", "app_id")).is_equal("84")
	assert_str(written.get_value("crowdy", "api_url")).is_equal(Backends.PRODUCTION)
