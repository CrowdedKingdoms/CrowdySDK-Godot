@tool
extends "res://addons/crowdy_sdk/editor/ui/studio_page.gd"
## Who has access to the app and on which tier: granting it to a player, and ending it.

const AccessApi := preload("res://addons/crowdy_sdk/editor/platform/access_api.gd")

const _PAGE_SIZE := 50
const _BY_ID := ""

var _access: AccessApi
var _offset := 0
## The app [member _offset] is a page of.
var _app_id := ""
var _tier_names := {}

var _players: StudioTable
var _previous: Button
var _next: Button
var _revoke: Button
var _member: OptionButton
var _user_id: LineEdit
var _tier: OptionButton


func _init(studio_session: StudioSession, account_gates: AccountGates) -> void:
	super(studio_session, account_gates, Needs.APP)
	_access = AccessApi.new(session)

	var list := add_section("Players with access")
	_players = add_table(list, ["User id", "Tier", "Status", "Granted by", "Since (UTC)", "Until (UTC)"])
	_players.row_chosen.connect(_on_player_chosen)
	var buttons := add_row(list)
	_previous = add_button(buttons, "Previous", _turn_page.bind(-_PAGE_SIZE))
	_next = add_button(buttons, "Next", _turn_page.bind(_PAGE_SIZE))
	_revoke = add_button(buttons, "Revoke access", _on_revoke_pressed)

	var grant := add_section("Grant access")
	var form := add_form(grant)
	_member = form.add_choice("Player", [_BY_ID], ["By user id"])
	_member.item_selected.connect(func(_index: int) -> void: _user_id.text = StudioForm.choice(_member))
	_user_id = form.add_text("User id", "The player's number")
	_tier = form.add_choice("Tier")
	add_note(grant, "A player who has access already changes to this tier.")
	add_button(add_row(grant), "Grant access", _on_grant_pressed)


func _load() -> bool:
	if session.app_id != _app_id:
		_app_id = session.app_id
		_offset = 0
	var tiers := await send(_access.tiers.bind(session.app_id))
	var members := await send(_access.organization_members.bind(session.app_id)) if tiers.ok else tiers
	var players := await send(_access.players.bind(session.app_id, _PAGE_SIZE, _offset)) if members.ok else members
	if not players.ok:
		return false
	_show_choices(tiers.data, members.data)
	_players.show_rows(players.data, func(player: Dictionary) -> Array:
		return [player.userId, _tier_names.get(player.tierId, player.tierId), player.status, player.grantedBy,
				StudioTable.time_of(player.createdAt), StudioTable.time_of(player.expiresAt)])
	_previous.disabled = _offset == 0
	_next.disabled = players.data.size() < _PAGE_SIZE
	_revoke.disabled = true
	return true


func _show_choices(tiers: Array, members: Array) -> void:
	_tier_names.clear()
	for tier: Dictionary in tiers:
		_tier_names[tier.tierId] = tier.name
	var offered := tiers.filter(func(tier: Dictionary) -> bool: return tier.status == "active")
	StudioForm.fill_choice(_tier, offered.map(func(tier: Dictionary) -> String: return tier.tierId),
			offered.map(func(tier: Dictionary) -> String: return tier.name))
	StudioForm.fill_choice(_member,
			[_BY_ID] + members.map(func(member: Dictionary) -> String: return member.userId),
			["By user id"] + members.map(func(member: Dictionary) -> String: return "%s (%s)" % [member.gamertag, member.email]))


func _turn_page(by: int) -> void:
	_offset = maxi(_offset + by, 0)
	refresh()


func _on_player_chosen(player: Dictionary) -> void:
	_user_id.text = player.userId
	_revoke.disabled = player.status != "active"


func _on_grant_pressed() -> void:
	var app_id := session.app_id
	var user_id := _user_id.text.strip_edges()
	if not user_id.is_valid_int() or StudioForm.choice(_tier) == null:
		show_status("Give the player's user id, a number, and a tier.")
		return
	var tier_id: String = StudioForm.choice(_tier)
	if await confirm("Grant access", "Player %s may play app %s on the tier %s." % [user_id, app_id, _tier_names[tier_id]], "Grant access"):
		await change(_access.grant_access.bind(app_id, user_id, tier_id), "Granted.")


func _on_revoke_pressed() -> void:
	var app_id := session.app_id
	var user_id: String = _players.chosen().userId
	if await confirm("Revoke access", "Player %s can no longer play app %s, and is disconnected if they play now. Granting access again undoes it." % [user_id, app_id], "Revoke access"):
		await change(_access.revoke_access.bind(app_id, user_id), "Revoked.")
