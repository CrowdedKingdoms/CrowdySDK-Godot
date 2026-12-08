extends Control
## Checks Crowdy Studio against the real platform with the account signed in on the editor's Crowdy
## Studio tab: every read of its command line, on the project's app. It changes nothing.
##
## Sign in on the tab, open studio_check.tscn, run it (F6) and press Run.

const Backends := preload("res://addons/crowdy_sdk/editor/platform/backends.gd")
const CliArguments := preload("res://addons/crowdy_sdk/editor/cli/cli_arguments.gd")
const CliRunner := preload("res://addons/crowdy_sdk/editor/cli/cli_runner.gd")
const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")

const READS := [
	["--op=whoami"], ["--op=apps"], ["--op=tiers"], ["--op=features"], ["--op=players"],
	["--op=status"], ["--op=versions"], ["--op=instances"], ["--op=logs"], ["--op=starters"],
	["--op=teams"], ["--op=channels"], ["--op=teampolicy"], ["--op=channelpolicy"],
	["--op=grids", "--low=-16,-16,-16", "--high=16,16,16"],
]
## An answer is shown up to this many characters.
const SHOWN_LENGTH := 200

var _session: StudioSession

@onready var _run_button: Button = %Run
@onready var _output: TextEdit = %Output


func _process(_delta: float) -> void:
	if _session:
		_session.poll()


func _on_run_pressed() -> void:
	_run_button.disabled = true
	_output.text = ""
	_session = StudioSession.new(Backends.resolve(ProjectSettings.get_setting("crowdy/api_url", "")),
			ProjectSettings.get_setting("crowdy/app_id", ""))
	var runner := CliRunner.new(_session, _log)
	var failures := 0
	for line: Array in READS:
		var result := await runner.run(CliArguments.new(PackedStringArray(line)))
		if not result.ok:
			failures += 1
		_log("%s %s: %s" % ["PASS" if result.ok else "FAIL", " ".join(line),
				JSON.stringify(result.data).left(SHOWN_LENGTH) if result.ok else "%s: %s" % [result.error_code, result.error_message]])
	_log("\n%s: %d of %d reads failed" % ["FAILED" if failures else "PASSED", failures, READS.size()])
	_session = null
	_run_button.disabled = false


func _log(line: String) -> void:
	_output.text += line + "\n"
