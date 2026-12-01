#include "kit/crowdy_ratings.h"

#include "core/conversions.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>

#include <utility>

using namespace godot;

namespace crowdy_godot {

namespace {

// What the hub takes for one call; the same bounds the hub enforces, checked first so a script
// learns of a mistake without a round trip.
constexpr int64_t MAX_PAGE = 100;

} // namespace

void CrowdyRatings::setup(const String &p_pool) {
	pool = p_pool;
	hub.setup(NODE_TYPE, to_std(p_pool));
}

void CrowdyRatings::attach(const std::shared_ptr<crowdy::kit::KitRuntime> &p_runtime) {
	hub.attach(p_runtime);
	board = std::make_unique<crowdy::kit::HubState>(p_runtime, NODE_TYPE, hub.get_key(), "board");
	const KitCalls<CrowdyRatings>::EventQueue events = hub.get_calls().event_queue();
	board->subscribe([events]() {
		events([](CrowdyRatings &p_self) {
			p_self.emit_signal("board_changed", p_self.get_board());
		});
	});
}

void CrowdyRatings::detach() {
	board.reset();
	hub.detach();
}

Ref<CrowdyRequest> CrowdyRatings::me() {
	return hub.call("me");
}

Ref<CrowdyRequest> CrowdyRatings::lookup(const PackedInt64Array &p_players) {
	if (p_players.is_empty() || p_players.size() > MAX_PAGE) {
		return hub.get_calls().fail("INVALID_ARGUMENT", "lookup() takes 1 to 100 player ids; me() reads your own rating.");
	}
	Array players;
	for (int64_t i = 0; i < p_players.size(); ++i) {
		players.push_back(p_players[i]);
	}
	Dictionary args;
	args["players"] = players;
	return hub.call("lookup", args);
}

Ref<CrowdyRequest> CrowdyRatings::top(int64_t p_limit, int64_t p_offset) {
	if (p_limit < 1 || p_limit > MAX_PAGE || p_offset < 0) {
		return hub.get_calls().fail("INVALID_ARGUMENT", "top() takes a limit of 1 to 100 and an offset of 0 or more.");
	}
	Dictionary args;
	args["limit"] = p_limit;
	args["offset"] = p_offset;
	return hub.call("top", args);
}

Ref<CrowdyRequest> CrowdyRatings::around(int64_t p_radius) {
	if (p_radius < 0 || p_radius > MAX_PAGE / 2) {
		return hub.get_calls().fail("INVALID_ARGUMENT", "around() takes a radius of 0 to 50.");
	}
	Dictionary args;
	args["radius"] = p_radius;
	return hub.call("around", args);
}

Ref<CrowdyRequest> CrowdyRatings::history(int64_t p_limit) {
	if (p_limit < 1 || p_limit > MAX_PAGE) {
		return hub.get_calls().fail("INVALID_ARGUMENT", "history() takes a limit of 1 to 100.");
	}
	Dictionary args;
	args["limit"] = p_limit;
	return hub.call("history", args);
}

Ref<CrowdyRequest> CrowdyRatings::watch() {
	if (!board) {
		return hub.get_calls().fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before watching ratings.");
	}
	auto [request, done] = hub.get_calls().begin();
	board->start(std::move(done));
	return request;
}

void CrowdyRatings::unwatch() {
	if (board) {
		board->stop();
	}
}

Dictionary CrowdyRatings::get_board() const {
	return board ? to_dictionary(board->get()) : Dictionary();
}

void CrowdyRatings::_bind_methods() {
	ClassDB::bind_method(D_METHOD("me"), &CrowdyRatings::me);
	ClassDB::bind_method(D_METHOD("lookup", "players"), &CrowdyRatings::lookup);
	ClassDB::bind_method(D_METHOD("top", "limit", "offset"), &CrowdyRatings::top, DEFVAL(10), DEFVAL(0));
	ClassDB::bind_method(D_METHOD("around", "radius"), &CrowdyRatings::around, DEFVAL(5));
	ClassDB::bind_method(D_METHOD("history", "limit"), &CrowdyRatings::history, DEFVAL(20));
	ClassDB::bind_method(D_METHOD("watch"), &CrowdyRatings::watch);
	ClassDB::bind_method(D_METHOD("unwatch"), &CrowdyRatings::unwatch);
	ClassDB::bind_method(D_METHOD("get_board"), &CrowdyRatings::get_board);
	ClassDB::bind_method(D_METHOD("get_pool"), &CrowdyRatings::get_pool);

	ADD_SIGNAL(MethodInfo("board_changed", PropertyInfo(Variant::DICTIONARY, "board")));
}

} // namespace crowdy_godot
