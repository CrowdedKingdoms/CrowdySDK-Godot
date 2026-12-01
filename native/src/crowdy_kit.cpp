#include "crowdy_kit.h"

#include "conversions.h"

#include <crowdy/graphql/json.hpp>
#include <crowdy/graphql/websocket.hpp>

#include <godot_cpp/core/class_db.hpp>

#include <utility>
#include <vector>

using namespace godot;

namespace crowdy_godot {

CrowdyKit::~CrowdyKit() {
	// Scripts may hold queues and sessions longer than the kit: they must not keep pointers into it.
	stop();
}

Error CrowdyKit::start(const Ref<CrowdyGameSession> &p_session) {
	ERR_FAIL_COND_V_MSG(p_session.is_null(), ERR_INVALID_PARAMETER, "CrowdyKit.start() needs a CrowdyGameSession.");
	const crowdy::GameSession &game = p_session->get_game();
	if (!game.ok()) {
		return ERR_UNCONFIGURED;
	}
	// The hub connection is a WebSocket; without the transport every call would fail UNAVAILABLE.
	ERR_FAIL_COND_V_MSG(!crowdy::graphql::curlWebSocketTransportAvailable(), ERR_UNAVAILABLE,
			"This build of the Crowdy SDK has no WebSocket transport, which the Game Kit needs. Rebuild it with libcurl's WebSockets (vcpkg: curl[websockets]).");
	stop();

	client = game.client;
	crowdy::kit::GameKitOptions options;
	// Matches the session hub's turns to this player (is_my_turn()).
	options.runtime.playerId = game.token.userId;
	kit = crowdy::kit::makeKit(*client, game.token.appId, nullptr, std::move(options));
	player_id = crowdy::graphql::parseBigInt(game.token.userId).value_or(0);
	if (player_id == 0) {
		WARN_PRINT("The app token names no player: CrowdyKitSession.is_my_turn() stays false.");
	}

	for (auto &[name, queue] : queues) {
		queue->attach(kit->matchmaking().queue(name));
	}
	for (auto &[key, session] : sessions) {
		session->attach(kit->sessions().open(key));
	}
	return OK;
}

void CrowdyKit::stop() {
	for (auto &[name, queue] : queues) {
		queue->detach();
	}
	for (auto &[key, session] : sessions) {
		session->detach();
	}
	kit.reset();
	client.reset();
	player_id = 0;
}

void CrowdyKit::poll() {
	// A script reacting to a signal may drop its last reference to this object.
	const Ref<CrowdyKit> keep_alive(this);

	// The session polls the same client; polling it here too keeps the kit running after the
	// session stops.
	if (client) {
		client->poll();
	}
	// Taken first: a script reacting to a signal may ask for another queue or session.
	std::vector<Ref<CrowdyMatchQueue>> polled_queues;
	for (const auto &[name, queue] : queues) {
		polled_queues.push_back(queue);
	}
	std::vector<Ref<CrowdyKitSession>> polled_sessions;
	for (const auto &[key, session] : sessions) {
		polled_sessions.push_back(session);
	}
	for (const Ref<CrowdyMatchQueue> &queue : polled_queues) {
		queue->flush();
	}
	for (const Ref<CrowdyKitSession> &session : polled_sessions) {
		session->flush();
	}
}

Ref<CrowdyMatchQueue> CrowdyKit::queue(const String &p_name) {
	ERR_FAIL_COND_V_MSG(p_name.is_empty(), Ref<CrowdyMatchQueue>(), "A queue has a name, such as \"casual\".");
	const std::string name = to_std(p_name);
	Ref<CrowdyMatchQueue> &queue = queues[name];
	if (queue.is_null()) {
		queue.instantiate();
		queue->setup(p_name);
		if (kit) {
			queue->attach(kit->matchmaking().queue(name));
		}
	}
	return queue;
}

Ref<CrowdyKitSession> CrowdyKit::session(const String &p_key) {
	ERR_FAIL_COND_V_MSG(p_key.is_empty(), Ref<CrowdyKitSession>(), "A session has a key, such as the one CrowdyMatchQueue.matched gives.");
	const std::string key = to_std(p_key);
	Ref<CrowdyKitSession> &session = sessions[key];
	if (session.is_null()) {
		session.instantiate();
		session->setup(p_key);
		if (kit) {
			session->attach(kit->sessions().open(key));
		}
	}
	return session;
}

void CrowdyKit::_bind_methods() {
	ClassDB::bind_method(D_METHOD("start", "session"), &CrowdyKit::start);
	ClassDB::bind_method(D_METHOD("stop"), &CrowdyKit::stop);
	ClassDB::bind_method(D_METHOD("is_started"), &CrowdyKit::is_started);
	ClassDB::bind_method(D_METHOD("poll"), &CrowdyKit::poll);
	ClassDB::bind_method(D_METHOD("queue", "name"), &CrowdyKit::queue);
	ClassDB::bind_method(D_METHOD("session", "key"), &CrowdyKit::session);
	ClassDB::bind_method(D_METHOD("get_player_id"), &CrowdyKit::get_player_id);
}

} // namespace crowdy_godot
