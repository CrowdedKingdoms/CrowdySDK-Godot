#include "kit/crowdy_kit.h"

#include "core/conversions.h"

#include <crowdy/graphql/json.hpp>
#include <crowdy/graphql/websocket.hpp>

#include <godot_cpp/core/class_db.hpp>

#include <utility>
#include <vector>

using namespace godot;

namespace crowdy_godot {

namespace {

// The starter hubs' node types, as CrowdyCPP's GameKitNodeTypes names them.
const char *const MATCHMAKER_NODE = "matchmaker";
const char *const SESSION_NODE = "session";
// The app's ranked matchmaker (hubs/ranked), keyed by rating pool.
const char *const RANKED_NODE = "ranked";
// The leaderboard starter, keyed by board name.
const char *const LEADERBOARD_NODE = "leaderboard";

// The values of a map of kit objects, copied first: a script reacting to a signal may ask for
// another object, which changes the map.
template <typename Map>
auto values_of(const Map &p_map) {
	std::vector<typename Map::mapped_type> values;
	values.reserve(p_map.size());
	for (const auto &[name, object] : p_map) {
		values.push_back(object);
	}
	return values;
}

} // namespace

CrowdyKit::~CrowdyKit() {
	// Scripts may hold kit objects longer than the kit: they must not keep pointers into it.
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
	crowdy::kit::KitRuntimeOptions options;
	// Matches turns and `changed` messages to this player (is_my_turn(), rooms, invites).
	options.playerId = game.token.userId;
	// The runtime makeKit() would make, kept here so every kit object can share it.
	runtime = std::make_shared<crowdy::kit::KitRuntime>(game.token.appId, &client->exec(),
			client->graphqlClient().dispatcher(), std::move(options));
	matchmaking = std::make_unique<crowdy::kit::MatchmakingKit>(runtime, MATCHMAKER_NODE);
	ranked_matchmaking = std::make_unique<crowdy::kit::MatchmakingKit>(runtime, RANKED_NODE);
	sessions_kit = std::make_unique<crowdy::kit::SessionsKit>(runtime, SESSION_NODE);
	leaderboards_kit = std::make_unique<crowdy::kit::LeaderboardsKit>(runtime, LEADERBOARD_NODE);
	player_id = crowdy::graphql::parseBigInt(game.token.userId).value_or(0);
	if (player_id == 0) {
		WARN_PRINT("The app token names no player: is_my_turn() and CrowdyRoom.get_role() stay empty.");
	}

	for (auto &[name, queue] : queues) {
		queue->attach(matchmaking->queue(name));
	}
	for (auto &[pool, queue] : ranked_queues) {
		queue->attach(ranked_matchmaking->queue(pool));
	}
	for (auto &[key, session] : sessions) {
		session->attach(sessions_kit->open(key));
	}
	for (auto &[name, pool] : pools) {
		pool->attach(runtime);
	}
	for (auto &[name, board] : boards) {
		board->attach(leaderboards_kit->board(name));
	}
	for (auto &[name, directory] : directories) {
		directory->attach(runtime);
	}
	for (auto &[key, room] : room_objects) {
		room->attach(runtime, player_id);
	}
	for (auto &[id, topic] : topics) {
		topic->attach(runtime);
	}
	return OK;
}

void CrowdyKit::stop() {
	for (auto &[name, queue] : queues) {
		queue->detach();
	}
	for (auto &[pool, queue] : ranked_queues) {
		queue->detach();
	}
	for (auto &[key, session] : sessions) {
		session->detach();
	}
	for (auto &[name, pool] : pools) {
		pool->detach();
	}
	for (auto &[name, board] : boards) {
		board->detach();
	}
	for (auto &[name, directory] : directories) {
		directory->detach();
	}
	for (auto &[key, room] : room_objects) {
		room->detach();
	}
	for (auto &[id, topic] : topics) {
		topic->detach();
	}
	calls.cancel_all("NOT_STARTED", "Crowdy.kit was stopped before the hub answered.");
	// As GameKitClient does: close the runtime (its queued callbacks run once, into inboxes
	// already replaced), then drop the modules and the runtime.
	if (runtime) {
		runtime->close();
	}
	leaderboards_kit.reset();
	sessions_kit.reset();
	ranked_matchmaking.reset();
	matchmaking.reset();
	runtime.reset();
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
	for (const Ref<CrowdyMatchQueue> &queue : values_of(queues)) {
		queue->flush();
	}
	for (const Ref<CrowdyMatchQueue> &queue : values_of(ranked_queues)) {
		queue->flush();
	}
	for (const Ref<CrowdyKitSession> &session : values_of(sessions)) {
		session->flush();
	}
	for (const Ref<CrowdyRatings> &pool : values_of(pools)) {
		pool->flush();
	}
	for (const Ref<CrowdyLeaderboard> &board : values_of(boards)) {
		board->flush();
	}
	for (const Ref<CrowdyRoomDirectory> &directory : values_of(directories)) {
		directory->flush();
	}
	for (const Ref<CrowdyRoom> &room : values_of(room_objects)) {
		room->flush();
	}
	for (const Ref<CrowdyHubTopic> &topic : values_of(topics)) {
		topic->flush();
	}
	calls.flush(*this);
}

Ref<CrowdyMatchQueue> CrowdyKit::queue(const String &p_name) {
	ERR_FAIL_COND_V_MSG(p_name.is_empty(), Ref<CrowdyMatchQueue>(), "A queue has a name, such as \"chess:ranked\".");
	const std::string name = to_std(p_name);
	Ref<CrowdyMatchQueue> &queue = queues[name];
	if (queue.is_null()) {
		queue.instantiate();
		queue->setup(p_name);
		if (matchmaking) {
			queue->attach(matchmaking->queue(name));
		}
	}
	return queue;
}

Ref<CrowdyMatchQueue> CrowdyKit::ranked_queue(const String &p_pool) {
	ERR_FAIL_COND_V_MSG(!p_pool.contains(":"), Ref<CrowdyMatchQueue>(), "A ranked queue is named by its rating pool, <game>:<queue>, such as \"chess:ranked\".");
	const std::string pool = to_std(p_pool);
	Ref<CrowdyMatchQueue> &queue = ranked_queues[pool];
	if (queue.is_null()) {
		queue.instantiate();
		queue->setup(p_pool);
		if (ranked_matchmaking) {
			queue->attach(ranked_matchmaking->queue(pool));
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
		if (sessions_kit) {
			session->attach(sessions_kit->open(key));
		}
	}
	return session;
}

Ref<CrowdyRatings> CrowdyKit::ratings(const String &p_pool) {
	ERR_FAIL_COND_V_MSG(p_pool.is_empty(), Ref<CrowdyRatings>(), "A rating pool has a name, usually its queue's, such as \"chess:ranked\".");
	Ref<CrowdyRatings> &pool = pools[to_std(p_pool)];
	if (pool.is_null()) {
		pool.instantiate();
		pool->setup(p_pool);
		if (runtime) {
			pool->attach(runtime);
		}
	}
	return pool;
}

Ref<CrowdyLeaderboard> CrowdyKit::leaderboard(const String &p_name) {
	ERR_FAIL_COND_V_MSG(p_name.is_empty(), Ref<CrowdyLeaderboard>(), "A leaderboard has a name, such as \"weekly\".");
	const std::string name = to_std(p_name);
	Ref<CrowdyLeaderboard> &board = boards[name];
	if (board.is_null()) {
		board.instantiate();
		board->setup(p_name);
		if (leaderboards_kit) {
			board->attach(leaderboards_kit->board(name));
		}
	}
	return board;
}

Ref<CrowdyRoomDirectory> CrowdyKit::rooms(const String &p_directory) {
	ERR_FAIL_COND_V_MSG(p_directory.is_empty(), Ref<CrowdyRoomDirectory>(), "A room directory has a name; the default is \"main\".");
	Ref<CrowdyRoomDirectory> &directory = directories[to_std(p_directory)];
	if (directory.is_null()) {
		directory.instantiate();
		directory->setup(p_directory);
		if (runtime) {
			directory->attach(runtime);
		}
	}
	return directory;
}

Ref<CrowdyRoom> CrowdyKit::room(const String &p_key) {
	ERR_FAIL_COND_V_MSG(p_key.is_empty(), Ref<CrowdyRoom>(), "A room has a key, such as the one CrowdyRoomDirectory.create() or find() gives.");
	Ref<CrowdyRoom> &room = room_objects[to_std(p_key)];
	if (room.is_null()) {
		room.instantiate();
		room->setup(p_key);
		if (runtime) {
			room->attach(runtime, player_id);
		}
	}
	return room;
}

Ref<CrowdyHubTopic> CrowdyKit::topic(const String &p_node_type, const String &p_key, const String &p_topic) {
	ERR_FAIL_COND_V_MSG(p_node_type.is_empty() || p_key.is_empty() || p_topic.is_empty(), Ref<CrowdyHubTopic>(),
			"A topic is named by its hub's node type and key, and its own name.");
	const auto id = std::make_tuple(to_std(p_node_type), to_std(p_key), to_std(p_topic));
	Ref<CrowdyHubTopic> &topic = topics[id];
	if (topic.is_null()) {
		topic.instantiate();
		topic->setup(std::get<0>(id), std::get<1>(id), std::get<2>(id));
		if (runtime) {
			topic->attach(runtime);
		}
	}
	return topic;
}

Ref<CrowdyRequest> CrowdyKit::call_hub(const String &p_node_type, const String &p_key, const String &p_method, const Variant &p_args, bool p_action) {
	if (p_node_type.is_empty() || p_key.is_empty() || p_method.is_empty()) {
		return calls.fail("INVALID_ARGUMENT", "call_hub() needs the hub's node type and key, and the method.");
	}
	crowdy::graphql::JVal args;
	String error;
	if (!to_jval(p_args, args, error)) {
		return calls.fail("INVALID_ARGUMENT", error);
	}
	if (!runtime) {
		return calls.fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before calling a hub.");
	}
	auto [request, done] = calls.begin();
	crowdy::kit::KitCallOptions options;
	options.action = p_action;
	runtime->call(to_std(p_node_type), to_std(p_key), to_std(p_method), std::move(args), std::move(done), options);
	return request;
}

void CrowdyKit::_bind_methods() {
	ClassDB::bind_method(D_METHOD("start", "session"), &CrowdyKit::start);
	ClassDB::bind_method(D_METHOD("stop"), &CrowdyKit::stop);
	ClassDB::bind_method(D_METHOD("is_started"), &CrowdyKit::is_started);
	ClassDB::bind_method(D_METHOD("poll"), &CrowdyKit::poll);
	ClassDB::bind_method(D_METHOD("queue", "name"), &CrowdyKit::queue);
	ClassDB::bind_method(D_METHOD("ranked_queue", "pool"), &CrowdyKit::ranked_queue);
	ClassDB::bind_method(D_METHOD("session", "key"), &CrowdyKit::session);
	ClassDB::bind_method(D_METHOD("ratings", "pool"), &CrowdyKit::ratings);
	ClassDB::bind_method(D_METHOD("leaderboard", "name"), &CrowdyKit::leaderboard);
	ClassDB::bind_method(D_METHOD("rooms", "directory"), &CrowdyKit::rooms, DEFVAL("main"));
	ClassDB::bind_method(D_METHOD("room", "key"), &CrowdyKit::room);
	ClassDB::bind_method(D_METHOD("topic", "node_type", "key", "topic"), &CrowdyKit::topic);
	ClassDB::bind_method(D_METHOD("call_hub", "node_type", "key", "method", "args", "action"), &CrowdyKit::call_hub, DEFVAL(Variant()), DEFVAL(false));
	ClassDB::bind_method(D_METHOD("get_player_id"), &CrowdyKit::get_player_id);
}

} // namespace crowdy_godot
