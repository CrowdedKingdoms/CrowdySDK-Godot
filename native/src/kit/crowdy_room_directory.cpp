#include "kit/crowdy_room_directory.h"

#include "core/conversions.h"

#include <godot_cpp/core/class_db.hpp>

#include <string>
#include <utility>
#include <vector>

using namespace godot;

namespace crowdy_godot {

namespace {

const char *const LISTING_TOPIC = "rooms";
const char *const INVITES_WHAT = "invites";

Array as_array(const crowdy::graphql::Json &p_json) {
	const Variant value = to_variant(p_json);
	if (value.get_type() != Variant::ARRAY) {
		return Array();
	}
	const Array list = value;
	return list;
}

} // namespace

void CrowdyRoomDirectory::setup(const String &p_directory) {
	directory = p_directory;
	hub.setup(NODE_TYPE, to_std(p_directory));
}

void CrowdyRoomDirectory::attach(const std::shared_ptr<crowdy::kit::KitRuntime> &p_runtime) {
	hub.attach(p_runtime);
	const std::string key = hub.get_key();
	const KitCalls<CrowdyRoomDirectory>::EventQueue events = hub.get_calls().event_queue();

	listing = std::make_unique<crowdy::kit::HubState>(p_runtime, NODE_TYPE, key, LISTING_TOPIC);
	listing->subscribe([events]() {
		events([](CrowdyRoomDirectory &p_self) {
			p_self.emit_signal("rooms_changed", p_self.get_rooms());
		});
	});

	// The weak link keeps the reader from holding the runtime alive past the kit.
	std::weak_ptr<crowdy::kit::KitRuntime> weak_runtime = p_runtime;
	invites = std::make_unique<crowdy::kit::PrivateState>(p_runtime, NODE_TYPE, key, LISTING_TOPIC,
			std::vector<std::string>{ INVITES_WHAT },
			[weak_runtime, key](crowdy::kit::KitCallback p_done) {
				if (const std::shared_ptr<crowdy::kit::KitRuntime> runtime = weak_runtime.lock()) {
					runtime->call(NODE_TYPE, key, INVITES_WHAT, crowdy::graphql::JVal(), std::move(p_done));
				}
			});
	invites->subscribe([events]() {
		events([](CrowdyRoomDirectory &p_self) {
			p_self.emit_signal("invites_changed", p_self.get_invites());
		});
	});
}

void CrowdyRoomDirectory::detach() {
	invites.reset();
	listing.reset();
	hub.detach();
}

Ref<CrowdyRequest> CrowdyRoomDirectory::create(const Dictionary &p_options) {
	const String game = p_options.get("game", String());
	if (game.is_empty()) {
		return hub.get_calls().fail("INVALID_ARGUMENT", "A room names its game: create({\"game\": \"chess\", ...}).");
	}
	return hub.call("create", p_options, true);
}

Ref<CrowdyRequest> CrowdyRoomDirectory::list(const Dictionary &p_filter) {
	return hub.call("list", p_filter);
}

Ref<CrowdyRequest> CrowdyRoomDirectory::find(const String &p_code) {
	if (p_code.strip_edges().is_empty()) {
		return hub.get_calls().fail("INVALID_ARGUMENT", "find() takes the room's invite code.");
	}
	Dictionary args;
	args["code"] = p_code.strip_edges().to_upper();
	return hub.call("find", args);
}

Ref<CrowdyRequest> CrowdyRoomDirectory::decline(const String &p_room) {
	if (p_room.is_empty()) {
		return hub.get_calls().fail("INVALID_ARGUMENT", "decline() takes the invite's room key.");
	}
	Dictionary args;
	args["room"] = p_room;
	return hub.call("decline", args, true);
}

Ref<CrowdyRequest> CrowdyRoomDirectory::find_player(const String &p_gamertag, const String &p_disambiguation) {
	const String gamertag = p_gamertag.strip_edges();
	if (gamertag.is_empty()) {
		return hub.get_calls().fail("INVALID_ARGUMENT", "find_player() takes a gamertag.");
	}
	Dictionary args;
	args["gamertag"] = gamertag;
	if (!p_disambiguation.strip_edges().is_empty()) {
		args["disambiguation"] = p_disambiguation.strip_edges();
	}
	return hub.call("find_player", args);
}

Ref<CrowdyRequest> CrowdyRoomDirectory::watch() {
	if (!listing) {
		return hub.get_calls().fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before watching rooms.");
	}
	auto [request, done] = hub.get_calls().begin();
	listing->start(std::move(done));
	return request;
}

Ref<CrowdyRequest> CrowdyRoomDirectory::watch_invites() {
	if (!invites) {
		return hub.get_calls().fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before watching invites.");
	}
	// A player who can receive invites can be found by gamertag: the hub records the one the
	// platform gives. Nothing waits on it; a failure only leaves the player unfindable.
	hub.call("register", Dictionary(), true);
	auto [request, done] = hub.get_calls().begin();
	invites->start(std::move(done));
	return request;
}

void CrowdyRoomDirectory::unwatch() {
	if (listing) {
		listing->stop();
	}
	if (invites) {
		invites->stop();
	}
}

Array CrowdyRoomDirectory::get_rooms() const {
	if (!listing) {
		return Array();
	}
	const Dictionary state = to_dictionary(listing->get());
	const Variant rooms = state.get("rooms", Variant());
	if (rooms.get_type() != Variant::ARRAY) {
		return Array();
	}
	const Array list = rooms;
	return list;
}

Array CrowdyRoomDirectory::get_invites() const {
	return invites ? as_array(invites->get()) : Array();
}

void CrowdyRoomDirectory::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create", "options"), &CrowdyRoomDirectory::create);
	ClassDB::bind_method(D_METHOD("list", "filter"), &CrowdyRoomDirectory::list, DEFVAL(Dictionary()));
	ClassDB::bind_method(D_METHOD("find", "code"), &CrowdyRoomDirectory::find);
	ClassDB::bind_method(D_METHOD("decline", "room"), &CrowdyRoomDirectory::decline);
	ClassDB::bind_method(D_METHOD("find_player", "gamertag", "disambiguation"), &CrowdyRoomDirectory::find_player, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("watch"), &CrowdyRoomDirectory::watch);
	ClassDB::bind_method(D_METHOD("watch_invites"), &CrowdyRoomDirectory::watch_invites);
	ClassDB::bind_method(D_METHOD("unwatch"), &CrowdyRoomDirectory::unwatch);
	ClassDB::bind_method(D_METHOD("get_rooms"), &CrowdyRoomDirectory::get_rooms);
	ClassDB::bind_method(D_METHOD("get_invites"), &CrowdyRoomDirectory::get_invites);
	ClassDB::bind_method(D_METHOD("get_directory"), &CrowdyRoomDirectory::get_directory);

	ADD_SIGNAL(MethodInfo("rooms_changed", PropertyInfo(Variant::ARRAY, "rooms")));
	ADD_SIGNAL(MethodInfo("invites_changed", PropertyInfo(Variant::ARRAY, "invites")));
}

} // namespace crowdy_godot
