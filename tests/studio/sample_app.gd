extends RefCounted
## What a small app of one organization answers to Crowdy Studio, by operation.

const APP_ID := "83702098168832"
const SINCE := "2026-11-01T10:11:12.000Z"

const _LIVE_MANIFEST := """{"root": "world", "types": {
	"world": {"kind": "hub", "client": true},
	"old": {"kind": "hub", "parent": "world"},
	"rating": {"kind": "hub", "parent": "world", "client": true},
	"ranked": {"kind": "hub", "parent": "world", "client": true}}}"""
const _STARTER_MANIFEST := """{"root": "world", "types": {
	"world": {"kind": "hub", "crate": "world"},
	"matchmaker": {"kind": "hub", "crate": "matchmaker", "parent": "world"},
	"session": {"kind": "hub", "crate": "session", "parent": "matchmaker"},
	"chat": {"kind": "hub", "crate": "chat", "parent": "world"}}}"""

static var answers := {
	"Me": {"userId": "7", "email": "dev@example.com", "gamertag": "Dev", "disambiguation": "", "isConfirmed": true, "ageBracket": "18_plus", "country": "US"},
	"AvailableLoginProviders": [],
	"MyOrganizations": [{"org": {"orgId": "1", "name": "My Org", "slug": "my-org"}, "permissions": []}],
	"MyApps": [
		{"appId": APP_ID, "orgId": "1", "name": "Board games", "slug": "board-games", "status": "LIVE", "visibility": "UNLISTED"},
		{"appId": "84", "orgId": "1", "name": "RTS", "slug": "rts", "status": "DRAFT", "visibility": "PRIVATE"},
		{"appId": "85", "orgId": "9", "name": "Not mine", "slug": "x", "status": "LIVE", "visibility": "PUBLIC"},
	],
	"App": {"appId": APP_ID, "orgId": "1", "name": "Board games", "slug": "board-games", "status": "LIVE", "visibility": "UNLISTED", "description": null, "applicationApiUrl": "https://ck-va.dev.crowdedkingdoms.com"},
	"AppDiscovery": [{"datacenterCode": "va"}],
	"PlaceableDatacenters": {"datacenters": [{"code": "va", "placeable": true, "serving": "SERVING"}]},
	"ExecAppStatus": {"activeVersion": 3, "disabled": false, "disabledTypes": ["ranked"], "budgetPaused": false, "budgetPauseReason": null, "instances": 4, "reservedMb": 256},
	"ExecVersions": [
		{"version": 3, "createdBy": "user:7", "createdAt": SINCE, "types": 4, "active": true, "manifestJson": _LIVE_MANIFEST},
		{"version": 2, "createdBy": "user:7", "createdAt": SINCE, "types": 1, "active": false, "manifestJson": null},
	],
	"ExecStarters": {"manifestJson": _STARTER_MANIFEST, "starters": ["world", "matchmaker", "session", "chat"].map(_starter)},
	"ExecBuild": {"buildId": "b1", "status": "succeeded", "log": "ckx toolchain\nfinished"},
	"ExecLogs": [{"at": SINCE, "level": 1, "nodeType": "room", "key": "abc", "text": "started without a seed"}],
	"RuntimePermissions": ["access", "teleport", "update_voxel_data", "use_text_chat", "use_direct_messages"],
	"AppAccessTiers": [{"tierId": "10", "name": "Free", "tierOrder": 0, "isFree": true, "isDefault": true, "description": null, "permissionKeys": ["access", "use_text_chat"], "status": "active"}],
	"AppFeatures": [{"featureKey": "double_xp", "description": "Twice the XP"}, {"featureKey": "skins", "description": null}],
	"TierFeatures": [{"tierId": "10", "featureKey": "skins"}],
	"AppUserAccessByApp": [{"userId": "7", "tierId": "10", "status": "active", "grantedBy": "system", "createdAt": SINCE, "expiresAt": null}],
	"AppGrantMemberCandidates": [{"userId": "7", "email": "dev@example.com", "gamertag": "Dev"}],
	"Teams": [{"groupId": "20", "name": "Red", "description": "The red team", "membershipPolicy": "open", "status": "active"}],
	"Channels": [{"groupId": "30", "name": "News", "description": null, "membershipPolicy": "admin", "status": "active"}],
	"TeamPolicy": {"creationPolicy": "member", "defaultMembershipPolicy": "open", "maxMembers": null, "maxGroupsPerUser": 3},
	"ChannelPolicy": {"creationPolicy": "admin", "defaultMembershipPolicy": "open", "maxMembers": 100, "maxGroupsPerUser": null},
	"TeamMembers": [{"userId": "7", "status": "active", "createdAt": SINCE, "roles": [{"groupRoleId": "21", "roleName": "Owner"}]}],
	"ChannelMembers": [],
	"TeamRoles": [{"groupRoleId": "21", "roleName": "Owner", "rank": 100, "isSystem": true, "permissions": ["manage_group", "manage_members"]}],
	"ChannelRoles": [],
	"NearbyGridPermissions": [{"gridId": "40", "lowChunk": {"x": "-4", "y": "0", "z": "0"}, "highChunk": {"x": "4", "y": "4", "z": "4"}, "permissionKeys": ["access"]}],
	"GridOpenPermissions": {"permissionKeys": ["update_voxel_data"]},
	"GridPermissionLimits": {"permissionKeys": []},
	"GridUserPermissions": {"permissionKeys": ["access"]},
	"GridGroupGrants": [{"groupRoleId": null, "permissionKey": "teleport"}],
}


static func _starter(type: String) -> Dictionary:
	return {"crate": type, "nodeType": type, "description": "The %s starter" % type, "files": [{"path": "Cargo.toml", "content": ""}]}
