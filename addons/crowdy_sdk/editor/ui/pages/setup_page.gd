@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## Setup: from nothing to a project that plays an app, in three steps.

const Backends := preload("res://addons/crowdy_sdk/editor/platform/backends.gd")
const AppsApi := preload("res://addons/crowdy_sdk/editor/platform/apps_api.gd")
const SignInForm := preload("res://addons/crowdy_sdk/editor/ui/sign_in_form.gd")
const SyncPanel := preload("res://addons/crowdy_sdk/editor/ui/sync_panel.gd")

## The developer wants to create an app.
signal create_app_requested

var _apps: AppsApi
var _backend: OptionButton
var _sign_in: SignInForm
var _account: Label
var _app_section: VBoxContainer
var _app: OptionButton
var _sync_section: VBoxContainer


func _init(studio_session: StudioSession, account_gates: AccountGates) -> void:
	super(studio_session, account_gates, Needs.NOTHING)
	_apps = AppsApi.new(session)

	var account := add_section("1. Sign in")
	_backend = add_form(account).add_choice("Environment")
	_backend.item_selected.connect(func(index: int) -> void: session.use_backend(_backend.get_item_metadata(index)))
	_sign_in = SignInForm.new(session)
	account.add_child(_sign_in)
	_account = add_note(account)
	if not CrowdyAdmin.encrypts_session():
		add_note(account, "On this system your session is saved without encryption, in %s. Sign out on a shared computer." % StudioSession.default_directory())

	_app_section = add_section("2. Choose the app this game plays")
	_app = add_form(_app_section).add_choice("App")
	_app.item_selected.connect(func(index: int) -> void: session.app_id = _app.get_item_metadata(index))
	add_button(_app_section, "Create a new app", create_app_requested.emit).size_flags_horizontal = SIZE_SHRINK_BEGIN

	_sync_section = add_section("3. Write it to the project")
	_sync_section.add_child(SyncPanel.new(session))


func _load() -> bool:
	var urls := Backends.choices(session.api_url)
	StudioForm.fill_choice(_backend, urls, Array(urls).map(Backends.name_of))
	StudioForm.choose(_backend, session.api_url)
	var signed_in := session.is_signed_in()
	_sign_in.visible = not signed_in
	_account.visible = signed_in
	_app_section.visible = signed_in
	_sync_section.visible = signed_in
	if not signed_in:
		_sign_in.load_providers()
		return true

	var answers := await send_all([
		func() -> CrowdyResult: return await session.identity.fetch_profile().completed,
		_apps.organizations,
		_apps.apps,
	])
	if not answers.ok:
		# Not the name of the account before.
		_account.text = "Signed in."
		return true
	_account.text = "Signed in as %s (%s)." % [answers.data[0].gamertag, answers.data[0].email]
	var memberships: Array = answers.data[1]
	var apps := AppsApi.managed(answers.data[2], memberships)
	var ids := apps.map(func(app: Dictionary) -> String: return app.appId)
	StudioForm.fill_choice(_app, ids, apps.map(func(app: Dictionary) -> String: return "%s (%s)" % [app.name, app.appId]))
	_app.select(ids.find(session.app_id))
	if ids.is_empty():
		show_status("Your organizations have no apps yet: create one." if not memberships.is_empty() \
				else "You belong to no organization. Create one in the web console, then press Refresh.")
	return true
