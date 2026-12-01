#pragma once

#include "core/conversions.h"
#include "core/crowdy_request.h"
#include "kit/kit_calls.h"

#include <crowdy/kit/runtime.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/variant.hpp>

#include <memory>
#include <string>
#include <utility>

namespace crowdy_godot {

// One hub (node type and key) that a kit object calls by method name, over the started kit's
// runtime: what CrowdyRatings, CrowdyRoomDirectory, CrowdyRoom and CrowdyKit.call() share.
// Calls made while no runtime is attached fail with NOT_STARTED on the next flush.
template <typename Owner>
class HubEndpoint {
public:
	void setup(std::string p_node_type, std::string p_key) {
		node_type = std::move(p_node_type);
		key = std::move(p_key);
	}
	void attach(std::shared_ptr<crowdy::kit::KitRuntime> p_runtime) { runtime = std::move(p_runtime); }
	// Fails the open calls: what the kit answers for them from now on is ignored.
	void detach() {
		runtime.reset();
		calls.cancel_all("NOT_STARTED", "Crowdy.kit was stopped before the hub answered.");
	}
	void flush(Owner &p_owner) { calls.flush(p_owner); }

	// Calls `p_method` with `p_args` (null, or hub data); `p_action` adds an action id, so a call
	// resent after a lost reply is played once. INVALID_ARGUMENT when p_args cannot be hub data.
	godot::Ref<CrowdyRequest> call(const std::string &p_method, const godot::Variant &p_args = godot::Variant(), bool p_action = false) {
		crowdy::graphql::JVal args;
		godot::String error;
		if (!to_jval(p_args, args, error)) {
			return calls.fail("INVALID_ARGUMENT", error);
		}
		if (!runtime) {
			return calls.fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before calling a hub.");
		}
		auto [request, done] = calls.begin();
		crowdy::kit::KitCallOptions options;
		options.action = p_action;
		runtime->call(node_type, key, p_method, std::move(args), std::move(done), options);
		return request;
	}

	bool is_attached() const { return runtime != nullptr; }
	const std::shared_ptr<crowdy::kit::KitRuntime> &get_runtime() const { return runtime; }
	const std::string &get_node_type() const { return node_type; }
	const std::string &get_key() const { return key; }
	KitCalls<Owner> &get_calls() { return calls; }

private:
	std::string node_type;
	std::string key;
	std::shared_ptr<crowdy::kit::KitRuntime> runtime;
	KitCalls<Owner> calls;
};

} // namespace crowdy_godot
