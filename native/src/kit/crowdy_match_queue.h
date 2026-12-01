#pragma once

#include "core/crowdy_request.h"
#include "kit/kit_calls.h"

#include <crowdy/kit/modules.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>

namespace crowdy_godot {

// One matchmaking queue, as CrowdyKit.queue(name) (the app's `matchmaker` hub) or
// CrowdyKit.ranked_queue(pool) (its `ranked` hub, same protocol) returns it: one object per
// name, kept across CrowdyKit.stop() and start() so connected signals stay connected.
// While the kit is stopped its calls fail with NOT_STARTED.
class CrowdyMatchQueue : public godot::RefCounted {
	GDCLASS(CrowdyMatchQueue, godot::RefCounted)

public:
	// What CrowdyKit calls: attach() to the started kit's queue, detach() before that kit goes.
	void setup(const godot::String &p_name) { name = p_name; }
	void attach(crowdy::kit::MatchQueue &p_queue);
	void detach();
	void flush() { calls.flush(*this); }

	godot::Ref<CrowdyRequest> join(int64_t p_rating, const godot::PackedInt64Array &p_party);
	godot::Ref<CrowdyRequest> leave();
	godot::Ref<CrowdyRequest> accept();
	godot::Ref<CrowdyRequest> decline();
	godot::Ref<CrowdyRequest> status();
	void watch(int p_interval_ms);
	void unwatch();

	godot::Dictionary get_place() const;
	godot::String get_name() const { return name; }

protected:
	static void _bind_methods();

private:
	template <typename Call>
	godot::Ref<CrowdyRequest> send(Call p_call);

	godot::String name;
	// The started kit's queue; null while the kit is stopped.
	crowdy::kit::MatchQueue *queue = nullptr;
	KitCalls<CrowdyMatchQueue> calls;
};

} // namespace crowdy_godot
