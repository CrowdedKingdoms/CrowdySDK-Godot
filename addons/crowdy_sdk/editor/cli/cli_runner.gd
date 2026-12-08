@tool
extends RefCounted
## Runs one operation of Crowdy Studio's command line: checks its options, says what it would
## change unless [code]--yes[/code] is given, and sends it.

const AppCommands := preload("res://addons/crowdy_sdk/editor/cli/app_commands.gd")
const CliArguments := preload("res://addons/crowdy_sdk/editor/cli/cli_arguments.gd")
const Command := preload("res://addons/crowdy_sdk/editor/cli/command.gd")
const ComputeCommands := preload("res://addons/crowdy_sdk/editor/cli/compute_commands.gd")
const GridCommands := preload("res://addons/crowdy_sdk/editor/cli/grid_commands.gd")
const GroupCommands := preload("res://addons/crowdy_sdk/editor/cli/group_commands.gd")
const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")

## Options whose value is a whole number. Anything else is refused: Godot reads a number out of any
## text, such as 13 out of "v1x3".
const _NUMBERS := ["version", "offset", "rank", "maxmembers", "maxgroupsperuser"]

var _session: StudioSession
var _commands := {}


## [param report] is called with a line of text while an operation that takes long runs. Operations
## that take an app work on the session's unless [code]--app[/code] names another.
func _init(session: StudioSession, report: Callable) -> void:
	_session = session
	for group: RefCounted in [AppCommands.new(session), ComputeCommands.new(session, report),
			GroupCommands.new(session), GridCommands.new(session)]:
		_commands.merge(group.commands())


## Answers the data of the operation in [param arguments]. Its failures besides the platform's:
## INVALID_ARGUMENT, NOT_SIGNED_IN, and NOT_CONFIRMED for a change without [code]--yes[/code].
func run(arguments: CliArguments) -> CrowdyResult:
	if not arguments.error.is_empty():
		return CrowdyResult.failure("INVALID_ARGUMENT", arguments.error)
	var operation := arguments.take("op")
	var confirmed := arguments.take("yes") == CliArguments.FLAG
	if operation == "help":
		return CrowdyResult.success(usage())
	if not _commands.has(operation):
		return CrowdyResult.failure("INVALID_ARGUMENT", "The operations are:\n%s" % "\n".join(usage()))
	var command: Command = _commands[operation]
	if "app" in command.needs and not _session.app_id.is_empty():
		arguments.options.get_or_add("app", _session.app_id)
	var problem := _problem_with(arguments.options, command)
	if not problem.is_empty():
		return CrowdyResult.failure("INVALID_ARGUMENT", "%s\n%s" % [problem, _usage_of(operation)])
	if not _session.is_signed_in():
		return CrowdyResult.failure("NOT_SIGNED_IN", "Sign in to %s on the editor's Crowdy Studio tab first." % _session.api_url)
	if arguments.options.has("app"):
		_session.app_id = arguments.options.app
	if not command.effect.is_empty() and not confirmed:
		return CrowdyResult.failure("NOT_CONFIRMED", "This would %s.%s\nNothing was changed. Add --yes to do it." % [
				command.effect.format(arguments.options), _describe_target(arguments.options)])
	return await command.run.call(arguments.options)


## One line for each operation, with its options.
func usage() -> Array:
	return _commands.keys().map(_usage_of)


func _usage_of(operation: String) -> String:
	var command: Command = _commands[operation]
	var words := ["--op=%s" % operation]
	for option: String in command.needs:
		# The app is the project's when none is named.
		words.append("[--app=...]" if option == "app" else "--%s=..." % option)
	words.append_array(command.takes.map(func(option: String) -> String: return "[--%s=...]" % option))
	if not command.effect.is_empty():
		words.append("--yes")
	return " ".join(words)


## A mistyped option is refused rather than ignored: without it, a change would do something else.
func _problem_with(options: Dictionary, command: Command) -> String:
	for option: String in command.needs:
		if not options.has(option):
			return "--%s is missing." % option
	for option: String in options:
		if option not in command.needs and option not in command.takes:
			return "--%s is not an option here." % option
		if option in _NUMBERS and not options[option].is_valid_int():
			return "--%s has to be a whole number." % option
	return ""


func _describe_target(options: Dictionary) -> String:
	return "\nEnvironment: %s%s" % [_session.api_url, ", app %s" % options.app if options.has("app") else ""]
