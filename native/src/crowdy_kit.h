#pragma once

#include "crowdy_game_session.h"
#include "crowdy_kit_session.h"
#include "crowdy_match_queue.h"

#include <crowdy/client.hpp>
#include <crowdy/kit/kit.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>
#include <map>
#include <memory>
#include <string>

namespace crowdy_godot {

// CrowdyCPP's Game Kit for one app: the hubs a game calls on the platform's compute (ck-exec),
// here matchmaking queues and game sessions. start() takes a started CrowdyGameSession and uses
// its client, so the kit signs in with the same app token and refreshes it with the session.
// The kit opens its own hub connection on the first call; it is not the realtime connection.
//
// queue() and session() hand out one object per name, kept across stop() and start(). Call
// poll() once per frame on the main thread; every signal and request completion of those
// objects is delivered from it.
class CrowdyKit : public godot::RefCounted {
	GDCLASS(CrowdyKit, godot::RefCounted)

public:
	~CrowdyKit();

	godot::Error start(const godot::Ref<CrowdyGameSession> &p_session);
	void stop();
	bool is_started() const { return kit != nullptr; }
	void poll();

	godot::Ref<CrowdyMatchQueue> queue(const godot::String &p_name);
	godot::Ref<CrowdyKitSession> session(const godot::String &p_key);
	int64_t get_player_id() const { return player_id; }

protected:
	static void _bind_methods();

private:
	// Destroyed in reverse order: the kit before the client whose domains it uses.
	std::shared_ptr<crowdy::CrowdyClient> client;
	std::unique_ptr<crowdy::kit::GameKitClient> kit;
	int64_t player_id = 0;

	std::map<std::string, godot::Ref<CrowdyMatchQueue>> queues;
	std::map<std::string, godot::Ref<CrowdyKitSession>> sessions;
};

} // namespace crowdy_godot
