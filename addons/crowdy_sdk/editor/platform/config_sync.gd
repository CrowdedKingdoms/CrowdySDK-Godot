@tool
extends RefCounted
## Writes the app and environment a game plays on into the project's settings.

const CrowdyScript := preload("res://addons/crowdy_sdk/crowdy.gd")


## What syncing would change: an Array of [code]{setting, from, to}[/code], empty when the
## project already plays [param app_id] on [param api_url].
static func changes(api_url: String, app_id: String) -> Array[Dictionary]:
	var wanted := {CrowdyScript.SETTING_API_URL: api_url, CrowdyScript.SETTING_APP_ID: app_id}
	var found: Array[Dictionary] = []
	for setting: String in wanted:
		var current := str(ProjectSettings.get_setting(setting, ""))
		if current != wanted[setting]:
			found.append({"setting": setting, "from": current, "to": wanted[setting]})
	return found


## Makes [param pending] (from [method changes]) in the open project. Save it with
## [method ProjectSettings.save].
static func apply(pending: Array[Dictionary]) -> void:
	for change in pending:
		ProjectSettings.set_setting(change.setting, change.to)
