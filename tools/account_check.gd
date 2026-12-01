extends Control
## Checks the account calls of CrowdyIdentity with a real account: it signs in, reads the
## profile, the linked sign-ins and the sign-in providers, and changes the gamertag to the one
## typed, then reads the profile again to see it changed.
##
## Open account_check.tscn, run it (F6), type an account and the new gamertag, and press Run. It
## changes that account's gamertag for real, so it runs by hand, never in the offline tests.

## How long one platform answer may take.
const TIMEOUT_S := 20

var _failures := 0
var _identity: CrowdyIdentity

@onready var _email: LineEdit = %Email
@onready var _password: LineEdit = %Password
@onready var _gamertag: LineEdit = %Gamertag
@onready var _disambiguation: LineEdit = %Disambiguation
@onready var _run_button: Button = %Run
@onready var _output: TextEdit = %Output


func _process(_delta: float) -> void:
	if _identity:
		_identity.poll()


func _on_run_pressed() -> void:
	_run_button.disabled = true
	_output.text = ""
	_failures = 0
	_identity = CrowdyIdentity.create(ProjectSettings.get_setting("crowdy/api_url", ""), false)

	if await _sign_in():
		await _check_reads()
		await _check_gamertag()

	_identity = null
	_log("\n%s: %d failed check(s)" % ["FAILED" if _failures else "PASSED", _failures])
	_run_button.disabled = false


# --- The checks ---------------------------------------------------------------------------

func _sign_in() -> bool:
	var email := _email.text.strip_edges()
	if email.is_empty() or _password.text.is_empty():
		return _check(false, "the account signs in", "type its email and password")
	return _check_ok(await _await(_identity.sign_in(email, _password.text)), "the account signs in")


func _check_reads() -> void:
	var providers := await _await(_identity.fetch_sign_in_providers())
	if _check_ok(providers, "the platform lists its sign-in providers"):
		_log("  providers: %s" % [providers.data])
	var identities := await _await(_identity.fetch_linked_identities())
	if _check_ok(identities, "the account lists its linked sign-ins"):
		for identity: Dictionary in identities.data:
			_log("  %s (%s)" % [identity.provider, identity.email])


func _check_gamertag() -> void:
	var before := await _await(_identity.fetch_profile())
	if not _check_ok(before, "the profile is read"):
		return
	_log("  gamertag before: %s #%s" % [before.data.gamertag, before.data.disambiguation])

	var gamertag := _gamertag.text.strip_edges()
	var disambiguation := _disambiguation.text.strip_edges()
	if not _check(not gamertag.is_empty(), "a new gamertag is typed", "type the gamertag to change to"):
		return
	var changed := await _await(_identity.change_gamertag(gamertag, disambiguation))
	if not _check_ok(changed, "change_gamertag() is accepted"):
		return

	var after := await _await(_identity.fetch_profile())
	if _check_ok(after, "the profile is read again"):
		_check(after.data.gamertag == gamertag and after.data.disambiguation == disambiguation,
				"the profile has the new gamertag", "%s #%s" % [after.data.gamertag, after.data.disambiguation])


# --- Helpers ------------------------------------------------------------------------------

## What [param request] completes with, or a TIMEOUT failure after [constant TIMEOUT_S].
func _await(request: CrowdyRequest) -> CrowdyResult:
	var results: Array[CrowdyResult] = []
	request.completed.connect(func(result: CrowdyResult) -> void: results.append(result))
	var deadline := Time.get_ticks_msec() + TIMEOUT_S * 1000
	while results.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return results[0] if not results.is_empty() else CrowdyResult.failure("TIMEOUT", "no answer in %d s" % TIMEOUT_S)


func _check_ok(result: CrowdyResult, what: String) -> bool:
	return _check(result.ok, what, "" if result.ok else "%s: %s" % [result.error_code, result.error_message])


func _check(passed: bool, what: String, detail := "") -> bool:
	if not passed:
		_failures += 1
	_log("%s %s%s" % ["PASS" if passed else "FAIL", what, " (%s)" % detail if not detail.is_empty() else ""])
	return passed


func _log(line: String) -> void:
	_output.text += line + "\n"
