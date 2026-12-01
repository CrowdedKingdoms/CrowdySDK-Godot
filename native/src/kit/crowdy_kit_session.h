#pragma once

#include "core/crowdy_request.h"
#include "kit/kit_calls.h"

#include <crowdy/kit/modules.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>

namespace crowdy_godot {

// One game session of the app's `session` hub (lobby, ready check, turns, scores, winner), as
// CrowdyKit.session(key) returns it: one object per key, kept across CrowdyKit.stop() and start()
// so connected signals stay connected. While the kit is stopped its calls fail with NOT_STARTED.
class CrowdyKitSession : public godot::RefCounted {
	GDCLASS(CrowdyKitSession, godot::RefCounted)

public:
	// What CrowdyKit calls: attach() to the started kit's session, detach() before that kit goes.
	void setup(const godot::String &p_key) { key = p_key; }
	void attach(crowdy::kit::GameSessionHandle &p_handle);
	void detach();
	void flush() { calls.flush(*this); }

	godot::Ref<CrowdyRequest> join();
	godot::Ref<CrowdyRequest> leave();
	godot::Ref<CrowdyRequest> ready(bool p_ready);
	godot::Ref<CrowdyRequest> start_game();
	godot::Ref<CrowdyRequest> act(const godot::Dictionary &p_action);
	godot::Ref<CrowdyRequest> configure(const godot::Dictionary &p_config);
	godot::Ref<CrowdyRequest> watch();
	void unwatch();

	bool is_my_turn() const;
	int64_t current_turn() const;
	godot::Dictionary get_state() const;
	godot::String get_key() const { return key; }

protected:
	static void _bind_methods();

private:
	template <typename Call>
	godot::Ref<CrowdyRequest> send(Call p_call);
	// send() with p_data as the call's arguments; INVALID_ARGUMENT when it cannot be hub data.
	template <typename Call>
	godot::Ref<CrowdyRequest> send_with(const godot::Dictionary &p_data, Call p_call);

	godot::String key;
	// The started kit's session; null while the kit is stopped.
	crowdy::kit::GameSessionHandle *handle = nullptr;
	KitCalls<CrowdyKitSession> calls;
};

} // namespace crowdy_godot
