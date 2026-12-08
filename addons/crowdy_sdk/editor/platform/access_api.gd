@tool
extends RefCounted
## Who may play an app and what they may do: access tiers, the features a game defines for
## them, and the players' access. Every method is a coroutine that answers a [CrowdyResult] whose
## data is what the platform sends.

const StudioSession := preload("res://addons/crowdy_sdk/editor/platform/studio_session.gd")

var _session: StudioSession


func _init(session: StudioSession) -> void:
	_session = session


## Every key a tier or a grid can give players, such as "access" and "update_voxel_data".
func permission_keys() -> CrowdyResult:
	return await _session.request("RuntimePermissions")


func tiers(app_id: String) -> CrowdyResult:
	return await _session.request("AppAccessTiers", {"appId": app_id})


## [param settings]: name, description, tierOrder, isFree, isDefault and permissionKeys.
func create_tier(app_id: String, settings: Dictionary) -> CrowdyResult:
	# Without applyCommunicationDefaults the platform adds chat permissions nobody chose.
	return await _session.request("CreateAccessTier", {"input":
			settings.merged({"appId": app_id, "applyCommunicationDefaults": false})})


## Changes the fields in [param settings], the same as in [method create_tier].
func update_tier(tier_id: String, settings: Dictionary) -> CrowdyResult:
	return await _session.request("UpdateAccessTier", {"tierId": tier_id, "input":
			settings.merged({"applyCommunicationDefaults": false})})


## Takes a tier off offer. Players who have it keep it.
func archive_tier(tier_id: String) -> CrowdyResult:
	return await _session.request("ArchiveAccessTier", {"tierId": tier_id})


## The features the game defines, which its hubs read of each player.
func features(app_id: String) -> CrowdyResult:
	return await _session.request("AppFeatures", {"appId": app_id})


func define_feature(app_id: String, key: String, description: String) -> CrowdyResult:
	return await _session.request("DefineAppFeature", {"input": {
		"appId": app_id, "featureKey": key, "description": description,
	}})


## Which tiers have which features: [code]{tierId, featureKey}[/code] each.
func tier_features(app_id: String) -> CrowdyResult:
	return await _session.request("TierFeatures", {"appId": app_id})


func grant_feature(app_id: String, tier_id: String, key: String) -> CrowdyResult:
	return await _session.request("GrantTierFeature", {"input": {"appId": app_id, "tierId": tier_id, "featureKey": key}})


func revoke_feature(app_id: String, tier_id: String, key: String) -> CrowdyResult:
	return await _session.request("RevokeTierFeature", {"input": {"appId": app_id, "tierId": tier_id, "featureKey": key}})


## One page of the players with an access record, revoked ones included.
func players(app_id: String, limit: int, offset: int) -> CrowdyResult:
	return await _session.request("AppUserAccessByApp", {"appId": app_id, "limit": limit, "offset": offset})


## Members of the app's organization, to grant access to: [code]{userId, email, gamertag}[/code].
func organization_members(app_id: String) -> CrowdyResult:
	return await _session.request("AppGrantMemberCandidates", {"appId": app_id})


## Lets a player play the app on a tier; gives a player who has access already that tier.
func grant_access(app_id: String, user_id: String, tier_id: String) -> CrowdyResult:
	return await _session.request("GrantAppAccess", {"input": {"appId": app_id, "userId": user_id, "tierId": tier_id}})


## Ends a player's access and the sessions they play in now.
func revoke_access(app_id: String, user_id: String) -> CrowdyResult:
	return await _session.request("RevokeAppAccess", {"appId": app_id, "userId": user_id})
