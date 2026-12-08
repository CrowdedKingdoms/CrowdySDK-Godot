@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## The apps of the developer's organizations: choosing the one Studio works on, creating,
## editing and archiving, and writing it to the project.

const AppsApi := preload("res://addons/crowdy_sdk/editor/platform/apps_api.gd")
const CreateAppDialog := preload("res://addons/crowdy_sdk/editor/ui/create_app_dialog.gd")
const SyncPanel := preload("res://addons/crowdy_sdk/editor/ui/sync_panel.gd")

const _ALL := ""
const _ARCHIVED := "ARCHIVED"

var _apps: AppsApi
## The answers the list is made from, so filtering asks the platform nothing.
var _memberships := []
var _all_apps := []

var _org_filter: OptionButton
var _status_filter: OptionButton
var _search: LineEdit
var _table: StudioTable
var _details: VBoxContainer
var _datacenter: LineEdit
var _address: LineEdit
var _name: LineEdit
var _description: LineEdit
var _app_status: OptionButton
var _visibility: OptionButton
var _archive: Button


func _init(studio_session: StudioSession, account_gates: AccountGates) -> void:
	super(studio_session, account_gates, Needs.SIGN_IN)
	_apps = AppsApi.new(session)

	var list := add_section("Apps")
	var filters := add_form(list)
	_org_filter = filters.add_choice("Organization", [_ALL], ["All organizations"])
	_status_filter = filters.add_choice("Status", [_ALL, "LIVE", "DRAFT", _ARCHIVED], ["All", "Live", "Draft", "Archived"])
	_search = filters.add_text("Search", "Name, identifier or id")
	_org_filter.item_selected.connect(func(_index: int) -> void: _show_apps())
	_status_filter.item_selected.connect(func(_index: int) -> void: _show_apps())
	_search.text_changed.connect(func(_text: String) -> void: _show_apps())
	_table = add_table(list, ["Name", "Identifier", "Status", "Visibility", "App id"])
	_table.row_chosen.connect(func(app: Dictionary) -> void: session.app_id = app.appId)
	add_button(add_row(list), "Create app", create_app)

	_details = add_section("Chosen app")
	var form := add_form(_details)
	_datacenter = form.add_value("Datacenter")
	_address = form.add_value("API address")
	_name = form.add_text("Name")
	_description = form.add_text("Description")
	_app_status = form.add_choice("Status", ["DRAFT", "LIVE"], ["Draft", "Live"])
	_visibility = form.add_choice("Visibility", ["PRIVATE", "UNLISTED", "PUBLIC"], ["Private", "Unlisted", "Public"])
	add_note(_details, "Status and visibility decide where the app is listed. Who may play is decided by its access tiers.")
	var buttons := add_row(_details)
	add_button(buttons, "Save changes", _save)
	_archive = add_button(buttons, "Archive", _archive_app)

	add_section("Project settings").add_child(SyncPanel.new(session))


## Asks for a new app, creates it and makes it the one Studio works on.
func create_app() -> void:
	var answers := await send_all([_apps.organizations, _apps.datacenters])
	if not answers.ok:
		return
	var memberships: Array = answers.data[0]
	if memberships.is_empty():
		show_status("You belong to no organization. Create one in the web console, then press Refresh.")
		return
	var dialog := CreateAppDialog.new(memberships, answers.data[1])
	if await Dialogs.ask(self, dialog):
		var created := await send(_apps.create_app.bind(dialog.org_id, dialog.app_name, dialog.slug, dialog.datacenter, dialog.description))
		if created.ok:
			# Reloads the page, which then shows the new app as the chosen one.
			session.app_id = created.data.appId
	dialog.queue_free()


func _load() -> bool:
	var answers := await send_all([_apps.organizations, _apps.apps, _read_datacenter])
	if not answers.ok:
		return false
	_memberships = answers.data[0]
	_all_apps = AppsApi.managed(answers.data[1], _memberships)
	_datacenter.text = answers.data[2]
	StudioForm.fill_choice(_org_filter,
			[_ALL] + _memberships.map(func(membership: Dictionary) -> String: return membership.org.orgId),
			["All organizations"] + _memberships.map(func(membership: Dictionary) -> String: return membership.org.name))
	_show_apps()
	_show_details()
	return true


func _show_apps() -> void:
	var org_id: String = StudioForm.choice(_org_filter)
	var status: String = StudioForm.choice(_status_filter)
	var wanted := _search.text.strip_edges().to_lower()
	var shown := _all_apps.filter(func(app: Dictionary) -> bool:
		return (org_id == _ALL or app.orgId == org_id) and (status == _ALL or app.status == status) \
				and (wanted.is_empty() or wanted in "%s %s %s" % [app.name.to_lower(), app.slug, app.appId]))
	_table.show_rows(shown, func(app: Dictionary) -> Array:
		return [app.name, app.slug, app.status.capitalize(), app.visibility.capitalize(), app.appId])
	_table.choose("appId", session.app_id)


## The chosen app's datacenter; empty when it cannot be read, which is no reason to list no apps.
func _read_datacenter() -> CrowdyResult:
	if session.app_id.is_empty():
		return CrowdyResult.success("")
	var datacenter := await _apps.datacenter_of(session.app_id)
	return datacenter if datacenter.ok else CrowdyResult.success("")


func _show_details() -> void:
	var chosen := _all_apps.filter(func(app: Dictionary) -> bool: return app.appId == session.app_id)
	_details.visible = not chosen.is_empty()
	if chosen.is_empty():
		if not session.app_id.is_empty():
			show_status("App %s is not one of your organizations' apps on this environment." % session.app_id)
		return
	var app: Dictionary = chosen[0]
	_address.text = StudioTable.text_of(app.applicationApiUrl)
	_name.text = app.name
	_description.text = StudioTable.text_of(app.description)
	StudioForm.choose(_visibility, app.visibility)
	# An archived app has neither status: saving one restores it.
	_app_status.select(-1)
	StudioForm.choose(_app_status, app.status)
	_archive.disabled = app.status == _ARCHIVED


func _save() -> void:
	var changes := {
		"name": _name.text.strip_edges(),
		"description": _description.text.strip_edges(),
		"visibility": StudioForm.choice(_visibility),
	}
	if StudioForm.choice(_app_status) != null:
		changes["status"] = StudioForm.choice(_app_status)
	await change(_apps.update_app.bind(session.app_id, changes), "Saved.")


func _archive_app() -> void:
	var app_id := session.app_id
	if await confirm("Archive app", "Players are refused from %s (%s) until you restore it by saving a Draft or Live status." % [_name.text, app_id], "Archive"):
		await change(_apps.archive_app.bind(app_id), "Archived.")
