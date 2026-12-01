#pragma once

#include "core/crowdy_request.h"
#include "kit/kit_calls.h"

#include <crowdy/kit/mirror.hpp>
#include <crowdy/kit/runtime.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

#include <memory>
#include <string>

namespace crowdy_godot {

// One public topic of any hub (a `snapshot` topic: each message is the hub's whole public
// state), as CrowdyKit.topic(node_type, key, topic) returns it: for the app's own hubs, which
// have no typed class. One object per node type, key and topic, kept across CrowdyKit.stop()
// and start(); after a restart, watch() again.
class CrowdyHubTopic : public godot::RefCounted {
	GDCLASS(CrowdyHubTopic, godot::RefCounted)

public:
	void setup(const std::string &p_node_type, const std::string &p_key, const std::string &p_topic);
	void attach(const std::shared_ptr<crowdy::kit::KitRuntime> &p_runtime);
	void detach();
	void flush() { calls.flush(*this); }

	godot::Ref<CrowdyRequest> watch();
	void unwatch();
	godot::Ref<CrowdyRequest> resync();
	bool is_watching() const;
	godot::Dictionary get_state() const;

	godot::String get_node_type() const;
	godot::String get_key() const;
	godot::String get_topic() const;

protected:
	static void _bind_methods();

private:
	std::string node_type, key, topic;
	// The started kit's mirror; null while the kit is stopped.
	std::unique_ptr<crowdy::kit::HubState> mirror;
	KitCalls<CrowdyHubTopic> calls;
};

} // namespace crowdy_godot
