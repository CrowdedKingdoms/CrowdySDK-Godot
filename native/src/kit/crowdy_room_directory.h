#pragma once

#include "core/crowdy_request.h"
#include "kit/hub_endpoint.h"

#include <crowdy/kit/mirror.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

#include <memory>

namespace crowdy_godot {

// The app's `rooms` hub, as CrowdyKit.rooms(directory) returns it: creates rooms, lists the
// public ones (of every game, or one), finds a room by its invite code, and holds each player's
// invites, and finds players by gamertag. Games are told apart by the `game` id each room carries, so one directory serves
// every game of an app. One object per directory, kept across CrowdyKit.stop() and start().
// See docs/hubs.md for what the hub answers.
class CrowdyRoomDirectory : public godot::RefCounted {
	GDCLASS(CrowdyRoomDirectory, godot::RefCounted)

public:
	static constexpr const char *NODE_TYPE = "rooms";

	void setup(const godot::String &p_directory);
	void attach(const std::shared_ptr<crowdy::kit::KitRuntime> &p_runtime);
	void detach();
	void flush() { hub.flush(*this); }

	godot::Ref<CrowdyRequest> create(const godot::Dictionary &p_options);
	godot::Ref<CrowdyRequest> list(const godot::Dictionary &p_filter);
	godot::Ref<CrowdyRequest> find(const godot::String &p_code);
	godot::Ref<CrowdyRequest> decline(const godot::String &p_room);
	godot::Ref<CrowdyRequest> find_player(const godot::String &p_gamertag, const godot::String &p_disambiguation);

	godot::Ref<CrowdyRequest> watch();
	godot::Ref<CrowdyRequest> watch_invites();
	void unwatch();
	godot::Array get_rooms() const;
	godot::Array get_invites() const;
	godot::String get_directory() const { return directory; }

protected:
	static void _bind_methods();

private:
	godot::String directory;
	HubEndpoint<CrowdyRoomDirectory> hub;
	// The started kit's mirrors; null while the kit is stopped. The listing is public (a
	// topic); invites are the caller's own (read with a call, again when the hub says so).
	std::unique_ptr<crowdy::kit::HubState> listing;
	std::unique_ptr<crowdy::kit::PrivateState> invites;
};

} // namespace crowdy_godot
