#include "kit/crowdy_room.h"

#include "core/conversions.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>

#include <string>
#include <utility>
#include <vector>

using namespace godot;

namespace crowdy_godot {

namespace {

const char *const ROOM_TOPIC = "room";
// The `changed` message's `what`, and the call that reads the room for its caller.
const char *const ROOM_WHAT = "room";
const char *const STATE_METHOD = "state";
// The same for the caller's hidden information: their own piles and data.
const char *const PRIVATE_WHAT = "private";
const char *const PRIVATE_METHOD = "private";

// A PrivateState of the room that reads with `p_method` and again on `changed` naming `p_what`.
std::unique_ptr<crowdy::kit::PrivateState> room_reader(const std::shared_ptr<crowdy::kit::KitRuntime> &p_runtime,
		const std::string &p_key, const char *p_what, const char *p_method) {
	std::weak_ptr<crowdy::kit::KitRuntime> weak_runtime = p_runtime;
	return std::make_unique<crowdy::kit::PrivateState>(p_runtime, CrowdyRoom::NODE_TYPE, p_key, ROOM_TOPIC,
			std::vector<std::string>{ p_what },
			[weak_runtime, p_key, p_method](crowdy::kit::KitCallback p_done) {
				if (const std::shared_ptr<crowdy::kit::KitRuntime> runtime = weak_runtime.lock()) {
					runtime->call(CrowdyRoom::NODE_TYPE, p_key, p_method, crowdy::graphql::JVal(), std::move(p_done));
				}
			});
}

bool holds(const Variant &p_list, int64_t p_player) {
	if (p_list.get_type() != Variant::ARRAY) {
		return false;
	}
	const Array list = p_list;
	for (int64_t i = 0; i < list.size(); ++i) {
		if (list[i].get_type() == Variant::INT && int64_t(list[i]) == p_player) {
			return true;
		}
	}
	return false;
}

int64_t int_or_zero(const Variant &p_value) {
	return p_value.get_type() == Variant::INT ? int64_t(p_value) : 0;
}

} // namespace

void CrowdyRoom::setup(const String &p_key) {
	key = p_key;
	hub.setup(NODE_TYPE, to_std(p_key));
}

void CrowdyRoom::attach(const std::shared_ptr<crowdy::kit::KitRuntime> &p_runtime, int64_t p_player_id) {
	player_id = p_player_id;
	hub.attach(p_runtime);
	state = room_reader(p_runtime, hub.get_key(), ROOM_WHAT, STATE_METHOD);
	private_view = room_reader(p_runtime, hub.get_key(), PRIVATE_WHAT, PRIVATE_METHOD);
	const KitCalls<CrowdyRoom>::EventQueue events = hub.get_calls().event_queue();
	// Read when emitted: several changes in one poll emit the latest state each time.
	state->subscribe([events]() {
		events([](CrowdyRoom &p_self) {
			p_self.emit_signal("state_changed", p_self.get_state());
		});
	});
	private_view->subscribe([events]() {
		events([](CrowdyRoom &p_self) {
			p_self.emit_signal("private_changed", p_self.get_private());
		});
	});
}

void CrowdyRoom::detach() {
	private_view.reset();
	state.reset();
	hub.detach();
	player_id = 0;
}

Ref<CrowdyRequest> CrowdyRoom::call_with_code(const char *p_method, const String &p_code) {
	Dictionary args;
	if (!p_code.strip_edges().is_empty()) {
		args["code"] = p_code.strip_edges().to_upper();
	}
	return hub.call(p_method, args, true);
}

Ref<CrowdyRequest> CrowdyRoom::call_with_player(const char *p_method, int64_t p_player, Dictionary p_args) {
	if (p_player <= 0) {
		return hub.get_calls().fail("INVALID_ARGUMENT", "A player id is a positive number, as CrowdyKit.get_player_id() gives.");
	}
	p_args["player"] = p_player;
	return hub.call(p_method, p_args, true);
}

Ref<CrowdyRequest> CrowdyRoom::join(const String &p_code) {
	return call_with_code("join", p_code);
}

Ref<CrowdyRequest> CrowdyRoom::spectate(const String &p_code) {
	return call_with_code("spectate", p_code);
}

Ref<CrowdyRequest> CrowdyRoom::leave() {
	return hub.call("leave", Variant(), true);
}

Ref<CrowdyRequest> CrowdyRoom::invite(int64_t p_player, bool p_as_spectator) {
	Dictionary args;
	args["role"] = p_as_spectator ? "spectator" : "player";
	return call_with_player("invite", p_player, args);
}

Ref<CrowdyRequest> CrowdyRoom::uninvite(int64_t p_player) {
	return call_with_player("uninvite", p_player);
}

Ref<CrowdyRequest> CrowdyRoom::kick(int64_t p_player) {
	return call_with_player("kick", p_player);
}

Ref<CrowdyRequest> CrowdyRoom::configure(const Dictionary &p_config) {
	return hub.call("configure", p_config, true);
}

Ref<CrowdyRequest> CrowdyRoom::ready(bool p_ready) {
	Dictionary args;
	args["ready"] = p_ready;
	return hub.call("ready", args, true);
}

Ref<CrowdyRequest> CrowdyRoom::start_game() {
	return hub.call("start", Variant(), true);
}

Ref<CrowdyRequest> CrowdyRoom::act(const Dictionary &p_action) {
	return hub.call("act", p_action, true);
}

Ref<CrowdyRequest> CrowdyRoom::report_result(const Dictionary &p_result) {
	if (p_result.is_empty()) {
		return hub.get_calls().fail("INVALID_ARGUMENT", "A result names a winner, a draw, a ranking or the winning side: {\"winner\": id}, {\"draw\": true}, {\"ranking\": [ids]} or {\"winners\": [ids]}.");
	}
	return hub.call("report", p_result, true);
}

Ref<CrowdyRequest> CrowdyRoom::resign() {
	return hub.call("resign", Variant(), true);
}

Ref<CrowdyRequest> CrowdyRoom::watch() {
	if (!state) {
		return hub.get_calls().fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before watching a room.");
	}
	auto [request, done] = hub.get_calls().begin();
	state->start(std::move(done));
	// A player with nothing hidden reads an empty view; the request follows the room's read.
	private_view->start();
	return request;
}

void CrowdyRoom::unwatch() {
	if (state) {
		state->stop();
		private_view->stop();
	}
}

Ref<CrowdyRequest> CrowdyRoom::refresh() {
	if (!state) {
		return hub.get_calls().fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before reading a room.");
	}
	auto [request, done] = hub.get_calls().begin();
	state->refresh(std::move(done));
	private_view->refresh();
	return request;
}

Dictionary CrowdyRoom::get_state() const {
	return state ? to_dictionary(state->get()) : Dictionary();
}

Dictionary CrowdyRoom::get_private() const {
	return private_view ? to_dictionary(private_view->get()) : Dictionary();
}

String CrowdyRoom::get_role() const {
	if (player_id == 0) {
		return String();
	}
	const Dictionary room = get_state();
	if (holds(room.get("players", Variant()), player_id)) {
		return "player";
	}
	if (holds(room.get("spectators", Variant()), player_id)) {
		return "spectator";
	}
	const Variant invited = room.get("invited", Variant());
	if (invited.get_type() == Variant::ARRAY) {
		const Array list = invited;
		for (int64_t i = 0; i < list.size(); ++i) {
			if (list[i].get_type() != Variant::DICTIONARY) {
				continue;
			}
			const Dictionary invite = list[i];
			if (int_or_zero(invite.get("player", Variant())) == player_id) {
				return "invited";
			}
		}
	}
	return String();
}

bool CrowdyRoom::is_host() const {
	return player_id != 0 && int_or_zero(get_state().get("host", Variant())) == player_id;
}

bool CrowdyRoom::is_my_turn() const {
	if (player_id == 0) {
		return false;
	}
	const Dictionary room = get_state();
	// Several players may wait to move at once (simultaneous turns); `turn` names only the first.
	return String(room.get("phase", String())) == "playing" && holds(room.get("waiting", Variant()), player_id);
}

int64_t CrowdyRoom::current_turn() const {
	const Dictionary room = get_state();
	return String(room.get("phase", String())) == "playing" ? int_or_zero(room.get("turn", Variant())) : 0;
}

void CrowdyRoom::_bind_methods() {
	ClassDB::bind_method(D_METHOD("join", "code"), &CrowdyRoom::join, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("spectate", "code"), &CrowdyRoom::spectate, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("leave"), &CrowdyRoom::leave);
	ClassDB::bind_method(D_METHOD("invite", "player", "as_spectator"), &CrowdyRoom::invite, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("uninvite", "player"), &CrowdyRoom::uninvite);
	ClassDB::bind_method(D_METHOD("kick", "player"), &CrowdyRoom::kick);
	ClassDB::bind_method(D_METHOD("configure", "config"), &CrowdyRoom::configure);
	ClassDB::bind_method(D_METHOD("ready", "ready"), &CrowdyRoom::ready, DEFVAL(true));
	ClassDB::bind_method(D_METHOD("start_game"), &CrowdyRoom::start_game);
	ClassDB::bind_method(D_METHOD("act", "action"), &CrowdyRoom::act);
	ClassDB::bind_method(D_METHOD("report_result", "result"), &CrowdyRoom::report_result);
	ClassDB::bind_method(D_METHOD("resign"), &CrowdyRoom::resign);
	ClassDB::bind_method(D_METHOD("watch"), &CrowdyRoom::watch);
	ClassDB::bind_method(D_METHOD("unwatch"), &CrowdyRoom::unwatch);
	ClassDB::bind_method(D_METHOD("refresh"), &CrowdyRoom::refresh);
	ClassDB::bind_method(D_METHOD("get_state"), &CrowdyRoom::get_state);
	ClassDB::bind_method(D_METHOD("get_private"), &CrowdyRoom::get_private);
	ClassDB::bind_method(D_METHOD("get_role"), &CrowdyRoom::get_role);
	ClassDB::bind_method(D_METHOD("is_host"), &CrowdyRoom::is_host);
	ClassDB::bind_method(D_METHOD("is_my_turn"), &CrowdyRoom::is_my_turn);
	ClassDB::bind_method(D_METHOD("current_turn"), &CrowdyRoom::current_turn);
	ClassDB::bind_method(D_METHOD("get_key"), &CrowdyRoom::get_key);

	ADD_SIGNAL(MethodInfo("state_changed", PropertyInfo(Variant::DICTIONARY, "state")));
	ADD_SIGNAL(MethodInfo("private_changed", PropertyInfo(Variant::DICTIONARY, "view")));
}

} // namespace crowdy_godot
