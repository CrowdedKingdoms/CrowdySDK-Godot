@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## The signed-in account: its name, password and sessions.

var _user_id: LineEdit
var _email: LineEdit
var _gamertag: LineEdit
var _disambiguation: LineEdit
var _current_password: LineEdit
var _new_password: LineEdit


func _init(studio_session: StudioSession, account_gates: AccountGates) -> void:
	super(studio_session, account_gates, Needs.SIGN_IN)

	var account := add_section("Name")
	var account_form := add_form(account)
	_user_id = account_form.add_value("User id")
	_email = account_form.add_value("Email")
	_gamertag = account_form.add_text("Gamertag")
	_disambiguation = account_form.add_text("Disambiguation", "Needed when someone else has the gamertag")
	add_button(add_row(account), "Save name", _save_name)

	var password := add_section("Password")
	var password_form := add_form(password)
	_current_password = password_form.add_text("Current password", "Leave empty if the account has none yet", true)
	_new_password = password_form.add_text("New password", "", true)
	add_button(add_row(password), "Save password", _save_password)

	var sessions := add_section("Sessions")
	add_button(add_row(sessions), "Sign out everywhere", _sign_out_everywhere)


func _load() -> bool:
	var result := await send(func() -> CrowdyResult: return await session.identity.fetch_profile().completed)
	if result.ok:
		_user_id.text = result.data.user_id
		_email.text = result.data.email
		_gamertag.text = result.data.gamertag
		_disambiguation.text = result.data.disambiguation
	return result.ok


func _save_name() -> void:
	await change(func() -> CrowdyResult:
		return await session.identity.change_gamertag(_gamertag.text, _disambiguation.text).completed, "Name saved.")


func _save_password() -> void:
	var result := await send(func() -> CrowdyResult:
		if _current_password.text.is_empty():
			return await session.identity.set_password(_new_password.text).completed
		return await session.identity.change_password(_current_password.text, _new_password.text).completed)
	if result.ok:
		_current_password.clear()
		_new_password.clear()
		show_status("Password saved.")


func _sign_out_everywhere() -> void:
	if not await confirm("Sign out everywhere", "Ends every session of this account, on every device and in every game, this one included.", "Sign out everywhere"):
		return
	var result := await send(func() -> CrowdyResult: return await session.identity.sign_out_everywhere().completed)
	if result.ok:
		session.sign_in_changed.emit()
