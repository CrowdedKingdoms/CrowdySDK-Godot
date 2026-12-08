extends SceneTree
## Crowdy Studio without the editor, for scripts and build servers:
## [codeblock lang=text]
## godot --headless --path . -s res://addons/crowdy_sdk/editor/cli.gd -- --op=apps
## [/codeblock]
## It works with the sign-in of the editor's Crowdy Studio tab, and prints what the platform
## answers as JSON. A change is made only with [code]--yes[/code]. Exits with 0 when the operation
## succeeded and 1 when it did not. [code]docs/studio.md[/code] lists the operations.

const Backends := preload("res://addons/crowdy_sdk/editor/platform/backends.gd")
const CliArguments := preload("res://addons/crowdy_sdk/editor/cli/cli_arguments.gd")
const CliRunner := preload("res://addons/crowdy_sdk/editor/cli/cli_runner.gd")
const CrowdyScript := preload("res://addons/crowdy_sdk/crowdy.gd")
const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")


func _initialize() -> void:
	var arguments := CliArguments.new(OS.get_cmdline_user_args())
	var out := arguments.take("out")
	var project_url := Backends.resolve(ProjectSettings.get_setting(CrowdyScript.SETTING_API_URL, ""))
	var url := Backends.named(arguments.take("env", project_url))
	var project_app: String = ProjectSettings.get_setting(CrowdyScript.SETTING_APP_ID, "")
	var session := StudioSession.new(url, project_app if url == project_url else "")
	process_frame.connect(session.poll)

	var result: CrowdyResult = await CliRunner.new(session, printerr).run(arguments)
	if result.ok:
		_write(JSON.stringify(result.data, "\t"), out)
	else:
		printerr("%s: %s" % [result.error_code, result.error_message])
		quit(1)


func _write(text: String, path: String) -> void:
	if path.is_empty():
		print(text)
		quit()
		return
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file:
		printerr("%s could not be written: %s." % [path, error_string(FileAccess.get_open_error())])
		quit(1)
		return
	file.store_string(text)
	quit()
