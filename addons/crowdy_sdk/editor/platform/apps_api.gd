@tool
extends RefCounted
## Organizations and apps. Every method is a coroutine that answers a [CrowdyResult] whose data
## is what the platform sends: camelCase fields, ids as Strings.

const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")

var _session: StudioSession


## A URL identifier made from an app's name: lowercase letters, digits and single dashes.
static func slug_of(app_name: String) -> String:
	var slug := RegEx.create_from_string("[^a-z0-9]+").sub(app_name.to_lower(), "-", true)
	return slug.lstrip("-").left(128).rstrip("-")


## Those of [param all_apps] (data of [method apps]) that belong to an organization of
## [param memberships] (data of [method organizations]).
static func managed(all_apps: Array, memberships: Array) -> Array:
	var org_ids := memberships.map(func(membership: Dictionary) -> String: return membership.org.orgId)
	return all_apps.filter(func(app: Dictionary) -> bool: return app.orgId in org_ids)


func _init(session: StudioSession) -> void:
	_session = session


## The organizations the developer belongs to: [code]{org: {orgId, name, slug}, permissions}[/code].
func organizations() -> CrowdyResult:
	return await _session.request("MyOrganizations")


## Every app of the account, newest first: those of its organizations, and those it only plays,
## which [method managed] leaves out.
func apps() -> CrowdyResult:
	return await _session.request("MyApps")


## One app with all its settings; null when there is none with that id.
func app(app_id: String) -> CrowdyResult:
	return await _session.request("App", {"appId": app_id})


## The code of the datacenter an app lives in.
func datacenter_of(app_id: String) -> CrowdyResult:
	var result := await _session.request("AppDiscovery", {"appIds": [app_id]})
	if not result.ok:
		return result
	return CrowdyResult.success("" if result.data.is_empty() else result.data[0].datacenterCode)


## The datacenters an app can be created in now: [code]{code, serving, ...}[/code].
func datacenters() -> CrowdyResult:
	var result := await _session.request("PlaceableDatacenters")
	if not result.ok:
		return result
	return CrowdyResult.success(result.data.datacenters.filter(func(entry: Dictionary) -> bool: return entry.placeable))


func create_app(org_id: String, app_name: String, slug: String, datacenter: String, description: String) -> CrowdyResult:
	return await _session.request("CreateApp", {"input": {
		"orgId": org_id, "name": app_name, "slug": slug, "datacenter": datacenter, "description": description,
	}})


## Changes the fields in [param changes]: name, description, status (DRAFT or LIVE; restores an
## archived app), visibility (PUBLIC, UNLISTED or PRIVATE).
func update_app(app_id: String, changes: Dictionary) -> CrowdyResult:
	return await _session.request("UpdateApp", {"appId": app_id, "input": changes})


func archive_app(app_id: String) -> CrowdyResult:
	return await _session.request("ArchiveApp", {"appId": app_id})


# --- The developer terms --------------------------------------------------------------------

## The documents a developer accepts before managing apps: [code]{documentId, title, url}[/code].
func developer_documents() -> CrowdyResult:
	return await _session.request("DeveloperLegalDocuments")


func has_accepted_developer_documents() -> CrowdyResult:
	return await _session.request("DeveloperLegalAcceptance")


func accept_developer_documents() -> CrowdyResult:
	return await _session.request("RecordDeveloperConsents", {"acceptDeveloperTerms": true})
