#pragma once

#include "core/crowdy_request.h"
#include "kit/hub_endpoint.h"

#include <crowdy/kit/mirror.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>
#include <memory>

namespace crowdy_godot {

// One room of the app's `room` hub, as CrowdyKit.room(key) returns it: a game of any kind
// (its `game` id says which) that players join and spectators watch, public or private, from
// lobby to result. The hub keeps the players, spectators, invites, turn order and the moves;
// the game's own rules run in the game (or in a hub of its own). One object per key, kept across
// CrowdyKit.stop() and start(); after a restart, watch() again. See docs/hubs.md.
//
// The room's state is read with a call the hub answers only for members and invited players,
// and read again when the hub says it changed, so a private room shows nothing to others (hub
// topics have no access control). Hidden information (a hand of cards) is a second read, the
// caller's own view, which the hub answers for each player alone.
class CrowdyRoom : public godot::RefCounted {
	GDCLASS(CrowdyRoom, godot::RefCounted)

public:
	static constexpr const char *NODE_TYPE = "room";

	void setup(const godot::String &p_key);
	void attach(const std::shared_ptr<crowdy::kit::KitRuntime> &p_runtime, int64_t p_player_id);
	void detach();
	void flush() { hub.flush(*this); }

	godot::Ref<CrowdyRequest> join(const godot::String &p_code);
	godot::Ref<CrowdyRequest> spectate(const godot::String &p_code);
	godot::Ref<CrowdyRequest> leave();
	godot::Ref<CrowdyRequest> invite(int64_t p_player, bool p_as_spectator);
	godot::Ref<CrowdyRequest> uninvite(int64_t p_player);
	godot::Ref<CrowdyRequest> kick(int64_t p_player);
	godot::Ref<CrowdyRequest> configure(const godot::Dictionary &p_config);
	godot::Ref<CrowdyRequest> ready(bool p_ready);
	godot::Ref<CrowdyRequest> start_game();
	godot::Ref<CrowdyRequest> act(const godot::Dictionary &p_action);
	godot::Ref<CrowdyRequest> report_result(const godot::Dictionary &p_result);
	godot::Ref<CrowdyRequest> resign();

	godot::Ref<CrowdyRequest> watch();
	void unwatch();
	godot::Ref<CrowdyRequest> refresh();
	godot::Dictionary get_state() const;
	godot::Dictionary get_private() const;

	godot::String get_role() const;
	bool is_host() const;
	bool is_my_turn() const;
	int64_t current_turn() const;
	godot::String get_key() const { return key; }

protected:
	static void _bind_methods();

private:
	godot::Ref<CrowdyRequest> call_with_player(const char *p_method, int64_t p_player, godot::Dictionary p_args = godot::Dictionary());
	godot::Ref<CrowdyRequest> call_with_code(const char *p_method, const godot::String &p_code);

	godot::String key;
	int64_t player_id = 0;
	HubEndpoint<CrowdyRoom> hub;
	// The started kit's mirrors of the room and of the caller's own view of it; null while the
	// kit is stopped.
	std::unique_ptr<crowdy::kit::PrivateState> state;
	std::unique_ptr<crowdy::kit::PrivateState> private_view;
};

} // namespace crowdy_godot
