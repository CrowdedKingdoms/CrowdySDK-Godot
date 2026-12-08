@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## The app's access tiers: what their players may do, and the features of the game they have.

const AccessApi := preload("res://addons/crowdy_sdk/editor/platform/access_api.gd")

const _NEW_TIER_PERMISSIONS := ["access", "use_text_chat", "use_direct_messages"]
const _MAX_ORDER := 1000

var _access: AccessApi
var _permission_keys := []
var _tier_features := []
## The tier the form edits; empty while it describes a new one.
var _tier := {}

var _tiers: StudioTable
var _form_title: Label
var _name: LineEdit
var _description: LineEdit
var _order: SpinBox
var _is_default: CheckBox
var _is_free: CheckBox
var _permissions: CheckList
var _archive: Button
var _features: CheckList
var _save_features: Button
var _feature_key: LineEdit
var _feature_description: LineEdit


func _init(studio_session: StudioSession, account_gates: AccountGates) -> void:
	super(studio_session, account_gates, Needs.APP)
	_access = AccessApi.new(session)

	var list := add_section("Access tiers")
	_tiers = add_table(list, ["Name", "Order", "Default", "Free", "Status", "Players may"])
	_tiers.set_column_expand_ratio(_tiers.columns - 1, 3)
	_tiers.row_chosen.connect(_edit)
	add_button(add_row(list), "New tier", _edit.bind({}))

	var details := add_section("")
	_form_title = details.get_child(0)
	var tabs := add_tabs(details, ["Tier", "Features"])
	_build_tier(tabs[0])
	_build_features(tabs[1])


func _build_tier(tab: VBoxContainer) -> void:
	var form := add_form(tab)
	_name = form.add_text("Name")
	_description = form.add_text("Description", "Optional")
	_order = form.add_number("Order", 0, _MAX_ORDER)
	_is_default = form.add_check("Default tier")
	_is_free = form.add_check("Free")
	_permissions = add_check_list(tab, "Players may")
	var buttons := add_row(tab)
	add_button(buttons, "Save tier", _on_save_pressed)
	_archive = add_button(buttons, "Archive", _on_archive_pressed)


func _build_features(tab: VBoxContainer) -> void:
	add_note(tab, "Features are your game's own: its hubs read which ones a player's tier has.")
	_features = add_check_list(tab, "Players of this tier have")
	_save_features = add_button(add_row(tab), "Save features", _on_save_features_pressed)
	var form := add_form(tab)
	_feature_key = form.add_text("New feature", "Key, such as double_xp")
	_feature_description = form.add_text("Description", "Optional")
	add_button(add_row(tab), "Define feature", _on_define_feature_pressed)


func _load() -> bool:
	var keys := await send(_access.permission_keys)
	var tiers := await send(_access.tiers.bind(session.app_id)) if keys.ok else keys
	var features := await send(_access.features.bind(session.app_id)) if tiers.ok else tiers
	var tier_features := await send(_access.tier_features.bind(session.app_id)) if features.ok else features
	if not tier_features.ok:
		return false
	_permission_keys = keys.data
	_tier_features = tier_features.data
	_tiers.show_rows(tiers.data, func(tier: Dictionary) -> Array:
		return [tier.name, tier.tierOrder, "Yes" if tier.isDefault else "", "Yes" if tier.isFree else "",
				tier.status, tier.permissionKeys])
	_features.offer(features.data.map(func(feature: Dictionary) -> String: return feature.featureKey), [],
			features.data.map(_describe_feature))
	# The tier that was edited, as it is now.
	_tiers.choose("tierId", _tier.get("tierId", ""))
	_edit(_tiers.chosen())
	return true


func _describe_feature(feature: Dictionary) -> String:
	return "%s  (%s)" % [feature.featureKey, feature.description] if feature.description else feature.featureKey


func _edit(tier: Dictionary) -> void:
	_tier = tier
	var is_new := tier.is_empty()
	if is_new:
		_tiers.deselect_all()
	_form_title.text = "New tier" if is_new else tier.name
	_name.text = tier.get("name", "")
	_description.text = StudioTable.text_of(tier.get("description"))
	_order.value = tier.get("tierOrder", 0)
	_is_default.button_pressed = tier.get("isDefault", false)
	_is_free.button_pressed = tier.get("isFree", true)
	_permissions.offer(_permission_keys, tier.get("permissionKeys", _NEW_TIER_PERMISSIONS))
	_archive.disabled = is_new or tier.status == "archived"
	_features.check(_features_of(tier))
	_save_features.disabled = is_new


func _features_of(tier: Dictionary) -> Array:
	return _tier_features.filter(func(grant: Dictionary) -> bool: return grant.tierId == tier.get("tierId")) \
			.map(func(grant: Dictionary) -> String: return grant.featureKey)


func _on_save_pressed() -> void:
	var settings := {
		"name": _name.text.strip_edges(),
		"description": _description.text.strip_edges(),
		"tierOrder": int(_order.value),
		"isDefault": _is_default.button_pressed,
		"isFree": _is_free.button_pressed,
		"permissionKeys": _permissions.checked_values(),
	}
	if _tier.is_empty():
		await change(_access.create_tier.bind(session.app_id, settings), "Created %s." % settings.name)
		return
	var tier_id: String = _tier.tierId
	if await confirm("Save %s" % _tier.name, "Changes at once what the players of this tier may do.", "Save tier"):
		await change(_access.update_tier.bind(tier_id, settings), "Saved.")


func _on_archive_pressed() -> void:
	var tier_id: String = _tier.tierId
	if await confirm("Archive %s" % _tier.name, "Nobody new can get this tier. Players who have it keep it.", "Archive"):
		await change(_access.archive_tier.bind(tier_id), "Archived.")


func _on_save_features_pressed() -> void:
	var app_id := session.app_id
	var tier_id: String = _tier.tierId
	var before := _features_of(_tier)
	var after := _features.checked_values()
	var added := after.filter(func(key: String) -> bool: return key not in before)
	var removed := before.filter(func(key: String) -> bool: return key not in after)
	if added.is_empty() and removed.is_empty():
		show_status("Nothing changed.")
		return
	var effects := PackedStringArray()
	if not added.is_empty():
		effects.append("Its players get: %s." % ", ".join(added))
	if not removed.is_empty():
		effects.append("Its players lose: %s." % ", ".join(removed))
	if await confirm("Save the features of %s" % _tier.name, "\n".join(effects), "Save features"):
		await change(_apply_features.bind(app_id, tier_id, added, removed), "Saved.")


func _apply_features(app_id: String, tier_id: String, added: Array, removed: Array) -> CrowdyResult:
	var result := CrowdyResult.success()
	for key: String in added:
		if result.ok:
			result = await _access.grant_feature(app_id, tier_id, key)
	for key: String in removed:
		if result.ok:
			result = await _access.revoke_feature(app_id, tier_id, key)
	return result


func _on_define_feature_pressed() -> void:
	var key := _feature_key.text.strip_edges()
	var description := _feature_description.text.strip_edges()
	var result := await change(_access.define_feature.bind(session.app_id, key, description), "Defined %s." % key)
	if result.ok:
		_feature_key.clear()
		_feature_description.clear()
