@tool
extends ConfirmationDialog
## Asks for a new app's organization, name and datacenter.

const AppsApi := preload("res://addons/crowdy_sdk/editor/platform/apps_api.gd")
const StudioForm := preload("res://addons/crowdy_sdk/editor/ui/studio_form.gd")

var org_id: String:
	get: return StudioForm.choice(_org)
var app_name: String:
	get: return _name.text.strip_edges()
var slug: String:
	get: return _slug.text.strip_edges() if not _slug.text.strip_edges().is_empty() else AppsApi.slug_of(app_name)
var description: String:
	get: return _description.text.strip_edges()
var datacenter: String:
	get: return StudioForm.choice(_datacenter)

var _org: OptionButton
var _name: LineEdit
var _slug: LineEdit
var _description: LineEdit
var _datacenter: OptionButton


## [param memberships] and [param datacenters] are the answers of [AppsApi].
func _init(memberships: Array, datacenters: Array) -> void:
	title = "Create app"
	ok_button_text = "Create app"
	min_size = Vector2i(520, 0)
	var content := VBoxContainer.new()
	add_child(content)
	var form := StudioForm.new()
	content.add_child(form)
	_org = form.add_choice("Organization",
			memberships.map(func(membership: Dictionary) -> String: return membership.org.orgId),
			memberships.map(func(membership: Dictionary) -> String: return membership.org.name))
	_name = form.add_text("Name")
	_slug = form.add_text("URL identifier")
	_description = form.add_text("Description", "Optional")
	_datacenter = form.add_choice("Datacenter",
			datacenters.map(func(entry: Dictionary) -> String: return entry.code))
	var note := Label.new()
	note.text = "The datacenter cannot be changed later: choose the one closest to your players."
	content.add_child(note)
	_name.text_changed.connect(_update)
	_slug.text_changed.connect(_update)
	_update()


func _update(_text := "") -> void:
	_slug.placeholder_text = AppsApi.slug_of(app_name)
	# The platform takes the identifier only in this form.
	get_ok_button().disabled = app_name.is_empty() or slug != AppsApi.slug_of(slug) or slug.is_empty() \
			or _org.selected < 0 or _datacenter.selected < 0
