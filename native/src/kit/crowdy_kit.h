#pragma once

#include "kit/crowdy_hub_topic.h"
#include "kit/crowdy_kit_session.h"
#include "kit/crowdy_leaderboard.h"
#include "kit/crowdy_match_queue.h"
#include "kit/crowdy_ratings.h"
#include "kit/crowdy_room.h"
#include "kit/crowdy_room_directory.h"
#include "kit/hub_endpoint.h"
#include "session/crowdy_game_session.h"

#include <crowdy/client.hpp>
#include <crowdy/kit/genres.hpp>
#include <crowdy/kit/modules.hpp>
#include <crowdy/kit/runtime.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/variant.hpp>

#include <cstdint>
#include <map>
#include <memory>
#include <string>
#include <tuple>

namespace crowdy_godot {

// CrowdyCPP's Game Kit for one app: the hubs a game calls on the platform's compute (ck-exec).
// start() takes a started CrowdyGameSession and uses its client, so the kit signs in with the
// same app token and refreshes it with the session. Every kit object shares one hub connection
// (a KitRuntime), opened on the first call; it is not the realtime connection.
//
// queue(), ranked_queue(), session(), ratings(), leaderboard(), rooms(), room() and topic() hand
// out one object per name, kept across stop() and start(); call_hub() reaches any hub by name.
// Call poll() once per frame on the main thread; every signal and request completion is
// delivered from it.
class CrowdyKit : public godot::RefCounted {
	GDCLASS(CrowdyKit, godot::RefCounted)

public:
	~CrowdyKit();

	godot::Error start(const godot::Ref<CrowdyGameSession> &p_session);
	void stop();
	bool is_started() const { return runtime != nullptr; }
	void poll();

	godot::Ref<CrowdyMatchQueue> queue(const godot::String &p_name);
	godot::Ref<CrowdyMatchQueue> ranked_queue(const godot::String &p_pool);
	godot::Ref<CrowdyKitSession> session(const godot::String &p_key);
	godot::Ref<CrowdyRatings> ratings(const godot::String &p_pool);
	godot::Ref<CrowdyLeaderboard> leaderboard(const godot::String &p_name);
	godot::Ref<CrowdyRoomDirectory> rooms(const godot::String &p_directory);
	godot::Ref<CrowdyRoom> room(const godot::String &p_key);
	godot::Ref<CrowdyHubTopic> topic(const godot::String &p_node_type, const godot::String &p_key, const godot::String &p_topic);
	godot::Ref<CrowdyRequest> call_hub(const godot::String &p_node_type, const godot::String &p_key, const godot::String &p_method,
			const godot::Variant &p_args, bool p_action);
	int64_t get_player_id() const { return player_id; }

protected:
	static void _bind_methods();

private:
	// Destroyed in reverse order: the modules, then the runtime, then the client whose domains
	// they use.
	std::shared_ptr<crowdy::CrowdyClient> client;
	std::shared_ptr<crowdy::kit::KitRuntime> runtime;
	std::unique_ptr<crowdy::kit::MatchmakingKit> matchmaking;
	// The app's `ranked` hub speaks the matchmaker's protocol, so the same kit module drives it.
	std::unique_ptr<crowdy::kit::MatchmakingKit> ranked_matchmaking;
	std::unique_ptr<crowdy::kit::SessionsKit> sessions_kit;
	std::unique_ptr<crowdy::kit::LeaderboardsKit> leaderboards_kit;
	int64_t player_id = 0;

	std::map<std::string, godot::Ref<CrowdyMatchQueue>> queues;
	std::map<std::string, godot::Ref<CrowdyMatchQueue>> ranked_queues;
	std::map<std::string, godot::Ref<CrowdyKitSession>> sessions;
	std::map<std::string, godot::Ref<CrowdyRatings>> pools;
	std::map<std::string, godot::Ref<CrowdyLeaderboard>> boards;
	std::map<std::string, godot::Ref<CrowdyRoomDirectory>> directories;
	std::map<std::string, godot::Ref<CrowdyRoom>> room_objects;
	std::map<std::tuple<std::string, std::string, std::string>, godot::Ref<CrowdyHubTopic>> topics;
	// The requests of call_hub(): no object of their own.
	KitCalls<CrowdyKit> calls;
};

} // namespace crowdy_godot
