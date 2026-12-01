#pragma once

#include "core/crowdy_request.h"
#include "kit/kit_calls.h"

#include <crowdy/kit/genres.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>

namespace crowdy_godot {

// One board of the app's `leaderboard` starter hub, as CrowdyKit.leaderboard(name) returns it.
// Players only read boards: the app's hubs submit the scores they decided. One object per name,
// kept across CrowdyKit.stop() and start() so connected signals stay connected; while the kit is
// stopped its calls fail with NOT_STARTED.
class CrowdyLeaderboard : public godot::RefCounted {
	GDCLASS(CrowdyLeaderboard, godot::RefCounted)

public:
	// What CrowdyKit calls: attach() to the started kit's board, detach() before that kit goes.
	void setup(const godot::String &p_name) { name = p_name; }
	void attach(crowdy::kit::LeaderboardHandle &p_board);
	void detach();
	void flush() { calls.flush(*this); }

	godot::Ref<CrowdyRequest> top(int64_t p_limit, int64_t p_offset);
	godot::Ref<CrowdyRequest> around(int64_t p_radius, int64_t p_player);
	godot::Ref<CrowdyRequest> me();
	godot::Ref<CrowdyRequest> season();

	godot::Ref<CrowdyRequest> watch();
	void unwatch();
	godot::Dictionary get_board() const;
	godot::String get_name() const { return name; }

protected:
	static void _bind_methods();

private:
	template <typename Call>
	godot::Ref<CrowdyRequest> send(Call p_call);

	godot::String name;
	// The started kit's board; null while the kit is stopped.
	crowdy::kit::LeaderboardHandle *board = nullptr;
	KitCalls<CrowdyLeaderboard> calls;
};

} // namespace crowdy_godot
