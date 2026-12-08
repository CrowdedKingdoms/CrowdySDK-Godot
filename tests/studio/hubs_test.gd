extends GdUnitTestSuite
## Deploying hubs from Crowdy Studio: the crates and manifest made from the starters and the
## project, and waiting for the build. The platform is a stand-in on this machine.

const FakePlatform := preload("uid://cw3prihsfms1l")
const StudioSession := preload("uid://cj5mpycvppi7r")
const ComputeApi := preload("uid://de0qrq2jma5vt")
const HubPlan := preload("uid://dq16allp66wau")
const HubProject := preload("uid://rfb4xru43mjw")
const ManifestJson := preload("uid://c17lml7mmycvq")

const APP_ID := "83"

## Like the platform's: "party" and "session" are served by one crate.
const PACK_MANIFEST := """{"root": "world", "types": {
	"world": {"kind": "hub", "crate": "world", "memory_mb": 64},
	"matchmaker": {"kind": "hub", "crate": "matchmaker", "parent": "world"},
	"session": {"kind": "hub", "crate": "session", "parent": "matchmaker"},
	"party": {"kind": "hub", "crate": "session", "parent": "world"}}}"""

var _pack := {"manifestJson": PACK_MANIFEST, "starters": [
	_starter("world", "world"), _starter("matchmaker", "matchmaker"),
	_starter("session", "session"), _starter("session", "party"),
]}
var _directory: String


func before_test() -> void:
	_directory = create_temp_dir("hubs_test")


func after_test() -> void:
	clean_temp_dir()


static func _starter(crate: String, type: String) -> Dictionary:
	return {"crate": crate, "nodeType": type, "description": "", "files": [{"path": "Cargo.toml", "content": "starter %s" % crate}]}


func _write(path: String, content: String) -> void:
	DirAccess.make_dir_recursive_absolute(_directory.path_join(path).get_base_dir())
	FileAccess.open(_directory.path_join(path), FileAccess.WRITE).store_string(content)


func _plan(hubs_json := "") -> HubPlan:
	if not hubs_json.is_empty():
		_write("hubs.json", hubs_json)
	return HubPlan.new(_pack, HubProject.new(_directory))


func test_the_manifest_has_only_the_chosen_types() -> void:
	var manifest := _plan().manifest(["world", "matchmaker"])
	assert_array(manifest.types.keys()).contains_exactly(["world", "matchmaker"])
	assert_str(manifest.root).is_equal("world")


func test_whole_numbers_stay_whole() -> void:
	assert_str(JSON.stringify(_plan().manifest(["world"]))).contains("\"memory_mb\":64}")
	assert_dict(ManifestJson.parse("{\"a\": [1, 1.5]}")).is_equal({"a": [1, 1.5]})
	assert_dict(ManifestJson.parse("[1]")).is_empty()


func test_a_crate_is_built_once() -> void:
	var names := _plan().crates(["world", "session", "party"]).map(func(crate: Dictionary) -> String: return crate.name)
	assert_array(names).contains_exactly(["world", "session"])


func test_a_crate_is_its_cargo_file_and_rust_sources() -> void:
	_write("rating/Cargo.toml", "[package]")
	_write("rating/src/lib.rs", "mod elo;")
	_write("rating/src/math/elo.rs", "// ü")
	_write("rating/src/notes.txt", "no")
	_write("rating/target/debug/x.rs", "no")
	assert_array(HubProject.new(_directory).crate_files("rating")).contains_exactly_in_any_order([
		{"path": "Cargo.toml", "content": "[package]"},
		{"path": "src/lib.rs", "content": "mod elo;"},
		{"path": "src/math/elo.rs", "content": "// ü"},
	])


func test_a_crate_of_the_project_replaces_the_starter() -> void:
	_write("world/Cargo.toml", "mine")
	_write("world/src/lib.rs", "")
	assert_str(_plan().crates(["world"])[0].files[0].content).is_equal("mine")


func test_seeds_are_secret_and_new_every_time() -> void:
	_write("room/Cargo.toml", "")
	var plan := _plan("""{"types": {"room": {"crate": "room", "parent": "world"}}, "seeded": ["room"]}""")
	var first: String = plan.manifest(["world", "room"]).types.room.seed_b64
	var second: String = plan.manifest(["world", "room"]).types.room.seed_b64
	assert_int(Marshalls.base64_to_raw(first).size()).is_equal(32)
	assert_str(first).is_not_equal(second)
	assert_bool(plan.manifest(["world", "room"]).types.world.has("seed_b64")).is_false()
	assert_str(FileAccess.get_file_as_string(_directory.path_join("hubs.json"))).not_contains("seed_b64")


func test_default_types_come_from_the_project() -> void:
	var plan := _plan("""{"starters": ["world"], "types": {"room": {"crate": "room", "parent": "world"}}}""")
	assert_array(plan.default_types(["party"])).contains_exactly_in_any_order(["world", "room"])


func test_default_types_without_a_project_are_the_live_ones() -> void:
	assert_array(_plan().default_types(["world", "gone"])).contains_exactly(["world"])


func test_problems_are_found_before_anything_is_sent() -> void:
	var plan := _plan("""{"types": {"room": {"crate": "room", "parent": "world"}}}""")
	assert_str(plan.problem_with(["world", "matchmaker", "session"])).is_empty()
	assert_str(plan.problem_with([])).is_not_empty()
	assert_str(plan.problem_with(["world", "nothing"])).contains("nothing")
	assert_str(plan.problem_with(["world", "session"])).contains("matchmaker")
	assert_str(plan.problem_with(["world", "room"])).contains("crate")
	assert_str(_plan("not json").problem_with(["world"])).contains("hubs.json")


func test_mistakes_in_hubs_json_are_named() -> void:
	# A workspace's own Cargo.toml is not the crate of a type that names none.
	_write("Cargo.toml", "[workspace]")
	var mistakes := {
		"""{"types": {"room": {"parent": "world"}}}""": "The crate of room is missing",
		"""{"types": ["room"]}""": "types in",
		"""{"types": {"room": "room"}}""": "The type room",
		"""{"seeds": ["room"]}""": "unknown field, seeds",
		"""{"starters": ["world"], "seeded": ["romo"]}""": "seeds romo",
	}
	for hubs_json: String in mistakes:
		assert_str(_plan(hubs_json).problem_with(["world", "room"])).contains(mistakes[hubs_json])


func test_this_repositorys_hubs_can_be_deployed() -> void:
	var project := HubProject.new("res://hubs")
	var plan := HubPlan.new(_pack, project)
	var types := plan.default_types([])
	assert_array(types).contains_exactly_in_any_order(["rating", "rooms", "room", "ranked", "world", "matchmaker", "session"])
	assert_str(plan.problem_with(types)).is_empty()
	for type: String in ["rating", "rooms", "room", "ranked"]:
		assert_bool(project.has_crate(type)).is_true()


func test_a_build_is_waited_for_and_deployed() -> void:
	var platform: FakePlatform = auto_free(FakePlatform.new())
	add_child(platform)
	var session := StudioSession.new(platform.url, APP_ID, _directory)
	get_tree().process_frame.connect(session.poll)
	var states := ["building", "succeeded"]
	platform.answers.merge({
		"ExecBuild": {"buildId": "b1", "status": "queued", "log": null},
		"ExecBuildStatus": func(_variables: Dictionary) -> Dictionary:
			return {"buildId": "b1", "status": states.pop_front(), "log": "done"},
		"ExecDeploy": {"version": 4},
	})
	var compute := ComputeApi.new(session)
	compute.build_poll_seconds = 0.05

	var seen := []
	var plan := _plan()
	var built := await compute.build(APP_ID, plan.crates(["world"]), func(build: Dictionary) -> void: seen.append(build.status))
	assert_array(seen).is_equal(["queued", "building", "succeeded"])
	var deployed := await compute.deploy(APP_ID, built.data.buildId, plan.manifest(["world"]))
	assert_int(deployed.data.version).is_equal(4)
	assert_str(platform.variables_of("ExecDeploy").input.buildId).is_equal("b1")
	assert_dict(ManifestJson.parse(platform.variables_of("ExecDeploy").input.manifestJson)).is_equal(plan.manifest(["world"]))

	states.append("failed")
	var failed := await compute.build(APP_ID, plan.crates(["world"]), func(_build: Dictionary) -> void: pass)
	assert_str(failed.error_code).is_equal("BUILD_FAILED")
	get_tree().process_frame.disconnect(session.poll)
