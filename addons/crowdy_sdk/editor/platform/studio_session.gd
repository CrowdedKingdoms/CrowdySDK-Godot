@tool
extends RefCounted
## The developer's sign-in Crowdy Studio and its command line work with, and the app they work
## on. It keeps one session per environment, in a file of the user's profile shared by all their
## projects, and sends every platform call.
##
## The owner calls [method poll] every frame.

const Backends := preload("res://addons/crowdy_sdk/editor/platform/backends.gd")

## Signed in, signed out, or changed environment.
signal sign_in_changed
signal app_changed
signal _app_entered

## The app Studio's pages work on. Not necessarily the project's: Config Sync makes it that.
var app_id: String:
	set(value):
		if value != app_id:
			app_id = value
			app_changed.emit()
var api_url: String
## The signed-in account, to sign in and manage it.
var identity: CrowdyIdentity:
	get: return _admin.get_identity()

## The environment worked with now, one of [member _admins].
var _admin: CrowdyAdmin
## Every environment used since the start, by address. One that was left stays here, so that calls
## still open in it are answered: a page would wait for them forever.
var _admins: Dictionary[String, CrowdyAdmin] = {}
## Those a token is being minted in.
var _entering_app: Array[CrowdyAdmin] = []
## The last one minted, which calls on an app's data are sent with.
var _app_token: CrowdyAppToken
var _directory: String


## Where sessions are kept: the user's own settings folder, so that no project can commit one.
static func default_directory() -> String:
	return OS.get_config_dir().path_join("CrowdyStudio")


func _init(initial_api_url: String, initial_app_id := "", directory := default_directory()) -> void:
	_directory = directory
	use_backend(initial_api_url)
	app_id = initial_app_id


## Works with the environment at [param url] from now on, signed in if a session is kept for it.
## No app is chosen then: each environment has its own.
func use_backend(url: String) -> void:
	api_url = url
	app_id = ""
	if not _admins.has(url):
		_admins[url] = CrowdyAdmin.create(url, _session_file(url))
	_admin = _admins[url]
	sign_in_changed.emit()


func poll() -> void:
	# A script reacting to an answer may change the environment, which adds one.
	for admin: CrowdyAdmin in _admins.values():
		admin.poll()


func is_signed_in() -> bool:
	return identity.is_signed_in()


## Sends [param signing_in], a request of [member identity] that signs in, and tells the pages.
func sign_in_with(signing_in: CrowdyRequest) -> CrowdyResult:
	var result: CrowdyResult = await signing_in.completed
	if result.ok:
		# The app token is of the account before.
		_admin.leave_app()
		sign_in_changed.emit()
	return result


## Ends the session on the platform too. The local one ends whatever the platform answers.
func sign_out() -> void:
	identity.sign_out()
	_admin.leave_app()
	sign_in_changed.emit()


## Ends every session of the account, on every device. The local one ends only if that succeeded.
func sign_out_everywhere() -> CrowdyResult:
	var admin := _admin
	var result: CrowdyResult = await admin.get_identity().sign_out_everywhere().completed
	if result.ok:
		admin.leave_app()
		sign_in_changed.emit()
	return result


## Sends a management operation with the account's session.
func request(operation: String, variables := {}) -> CrowdyResult:
	var admin := _admin
	var result: CrowdyResult = await admin.request(operation, variables).completed
	if result.error_code == "UNAUTHENTICATED" and admin == _admin and is_signed_in():
		sign_out()
	return result


## Sends an operation on the data of [member app_id], which takes a token of that app: one is
## minted when needed, and again once it expired. Fails with CANCELLED, sending nothing, when the
## environment or the app changed meanwhile: the call was meant for the earlier one.
func request_in_app(operation: String, variables := {}) -> CrowdyResult:
	if app_id.is_empty():
		return CrowdyResult.failure("INVALID_ARGUMENT", "Choose an app first.")
	var admin := _admin
	var id := app_id
	var entered := await _enter_app(id)
	if not entered.ok:
		return entered
	var result: CrowdyResult = await admin.request_in_app(operation, variables).completed
	if result.error_code == "UNAUTHENTICATED" and admin == _admin:
		entered = await _enter_app(id, entered.data)
		if not entered.ok:
			return entered
		result = await admin.request_in_app(operation, variables).completed
	return result


## Answers the token of the app [param id] that a call is then sent with. It is minted when there is
## none, or when it is still [param refused]: of calls sent together with an expired one, the first
## that is refused gets the new token for all.
func _enter_app(id: String, refused: CrowdyAppToken = null) -> CrowdyResult:
	var admin := _admin
	# Entering again would cancel what another page is waiting for.
	while admin in _entering_app:
		await _app_entered
	if admin == _admin and (admin.get_app_id() != id or _app_token == refused):
		_entering_app.append(admin)
		var minted: CrowdyResult = await admin.get_identity().mint_app_token(id).completed
		_entering_app.erase(admin)
		if minted.ok:
			admin.enter_app(minted.data)
			_app_token = minted.data
		_app_entered.emit()
		if not minted.ok:
			return minted
	if admin != _admin or id != app_id:
		return CrowdyResult.failure("CANCELLED", "The app was changed before the call was sent.")
	return CrowdyResult.success(_app_token)


func _session_file(url: String) -> String:
	return _directory.path_join("session-" + url.get_slice("://", 1).validate_filename())
