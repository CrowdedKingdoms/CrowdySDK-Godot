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

var _admin: CrowdyAdmin
var _directory: String
var _entering_app := false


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
	_admin = CrowdyAdmin.create(url, _session_file(url))
	_entering_app = false
	_app_entered.emit()
	sign_in_changed.emit()


func poll() -> void:
	_admin.poll()


func is_signed_in() -> bool:
	return identity.is_signed_in()


## Sends [param signing_in], a request of [member identity] that signs in, and tells the pages.
func sign_in_with(signing_in: CrowdyRequest) -> CrowdyResult:
	var result: CrowdyResult = await signing_in.completed
	if result.ok:
		sign_in_changed.emit()
	return result


## Ends the session on the platform too. The local one ends whatever the platform answers.
func sign_out() -> void:
	identity.sign_out()
	_admin.leave_app()
	sign_in_changed.emit()


## Sends a management operation with the account's session.
func request(operation: String, variables := {}) -> CrowdyResult:
	var result: CrowdyResult = await _admin.request(operation, variables).completed
	if result.error_code == "UNAUTHENTICATED" and is_signed_in():
		sign_out()
	return result


## Sends an operation on the data of [member app_id], which takes a token of that app: one is
## minted when needed, and again once it expired. Fails with CANCELLED, sending nothing, when the
## environment or the app changed meanwhile: the call was meant for the earlier one.
func request_in_app(operation: String, variables := {}) -> CrowdyResult:
	if app_id.is_empty():
		return CrowdyResult.failure("INVALID_ARGUMENT", "Choose an app first.")
	var admin := _admin
	var entered := await _enter_app(app_id)
	if not entered.ok:
		return entered
	var result: CrowdyResult = await admin.request_in_app(operation, variables).completed
	if result.error_code == "UNAUTHENTICATED" and admin == _admin:
		admin.leave_app()
		entered = await _enter_app(app_id)
		if not entered.ok:
			return entered
		result = await admin.request_in_app(operation, variables).completed
	return result


func _enter_app(id: String) -> CrowdyResult:
	var admin := _admin
	# Entering again would cancel what another page is waiting for.
	while _entering_app:
		await _app_entered
	if admin == _admin and admin.get_app_id() != id:
		_entering_app = true
		var minted: CrowdyResult = await admin.get_identity().mint_app_token(id).completed
		if admin == _admin:
			if minted.ok:
				admin.enter_app(minted.data)
			_entering_app = false
			_app_entered.emit()
		if not minted.ok:
			return minted
	if admin != _admin or id != app_id:
		return CrowdyResult.failure("CANCELLED", "The app was changed before the call was sent.")
	return CrowdyResult.success()


func _session_file(url: String) -> String:
	return _directory.path_join("session-" + url.get_slice("://", 1).validate_filename())
