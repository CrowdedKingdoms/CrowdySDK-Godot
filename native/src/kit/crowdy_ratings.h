#pragma once

#include "core/crowdy_request.h"
#include "kit/hub_endpoint.h"

#include <crowdy/kit/mirror.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>
#include <memory>

namespace crowdy_godot {

// One rating pool of the app's `rating` hub (Elo per game and mode, such as "chess:ranked"), as
// CrowdyKit.ratings(pool) returns it. Players only read ratings: the hub changes them from the
// results the room hub reports. One object per pool, kept across CrowdyKit.stop() and start().
// See docs/hubs.md for what the hub answers.
class CrowdyRatings : public godot::RefCounted {
	GDCLASS(CrowdyRatings, godot::RefCounted)

public:
	static constexpr const char *NODE_TYPE = "rating";

	void setup(const godot::String &p_pool);
	void attach(const std::shared_ptr<crowdy::kit::KitRuntime> &p_runtime);
	void detach();
	void flush() { hub.flush(*this); }

	godot::Ref<CrowdyRequest> me();
	godot::Ref<CrowdyRequest> lookup(const godot::PackedInt64Array &p_players);
	godot::Ref<CrowdyRequest> top(int64_t p_limit, int64_t p_offset);
	godot::Ref<CrowdyRequest> around(int64_t p_radius);
	godot::Ref<CrowdyRequest> history(int64_t p_limit);

	godot::Ref<CrowdyRequest> watch();
	void unwatch();
	godot::Dictionary get_board() const;
	godot::String get_pool() const { return pool; }

protected:
	static void _bind_methods();

private:
	godot::String pool;
	HubEndpoint<CrowdyRatings> hub;
	// The `board` topic of the started kit; null while the kit is stopped.
	std::unique_ptr<crowdy::kit::HubState> board;
};

} // namespace crowdy_godot
