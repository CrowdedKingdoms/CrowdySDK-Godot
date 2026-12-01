#include "kit/crowdy_hub_topic.h"

#include "core/conversions.h"

#include <godot_cpp/core/class_db.hpp>

#include <utility>

using namespace godot;

namespace crowdy_godot {

void CrowdyHubTopic::setup(const std::string &p_node_type, const std::string &p_key, const std::string &p_topic) {
	node_type = p_node_type;
	key = p_key;
	topic = p_topic;
}

void CrowdyHubTopic::attach(const std::shared_ptr<crowdy::kit::KitRuntime> &p_runtime) {
	mirror = std::make_unique<crowdy::kit::HubState>(p_runtime, node_type, key, topic);
	const KitCalls<CrowdyHubTopic>::EventQueue events = calls.event_queue();
	// Read when emitted: several changes in one poll emit the latest state each time.
	mirror->subscribe([events]() {
		events([](CrowdyHubTopic &p_self) {
			p_self.emit_signal("state_changed", p_self.get_state());
		});
	});
	mirror->onEvent([events](const crowdy::graphql::Json &p_body, const crowdy::kit::KitHeader &) {
		events([p_body](CrowdyHubTopic &p_self) {
			p_self.emit_signal("event_received", to_dictionary(p_body));
		});
	});
}

void CrowdyHubTopic::detach() {
	mirror.reset();
	calls.cancel_all("NOT_STARTED", "Crowdy.kit was stopped before the hub answered.");
}

Ref<CrowdyRequest> CrowdyHubTopic::watch() {
	if (!mirror) {
		return calls.fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before watching a topic.");
	}
	auto [request, done] = calls.begin();
	mirror->start(std::move(done));
	return request;
}

void CrowdyHubTopic::unwatch() {
	if (mirror) {
		mirror->stop();
	}
}

Ref<CrowdyRequest> CrowdyHubTopic::resync() {
	if (!mirror) {
		return calls.fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before watching a topic.");
	}
	auto [request, done] = calls.begin();
	mirror->resync(std::move(done));
	return request;
}

bool CrowdyHubTopic::is_watching() const {
	return mirror && mirror->started();
}

Dictionary CrowdyHubTopic::get_state() const {
	return mirror ? to_dictionary(mirror->get()) : Dictionary();
}

String CrowdyHubTopic::get_node_type() const {
	return to_godot(node_type);
}

String CrowdyHubTopic::get_key() const {
	return to_godot(key);
}

String CrowdyHubTopic::get_topic() const {
	return to_godot(topic);
}

void CrowdyHubTopic::_bind_methods() {
	ClassDB::bind_method(D_METHOD("watch"), &CrowdyHubTopic::watch);
	ClassDB::bind_method(D_METHOD("unwatch"), &CrowdyHubTopic::unwatch);
	ClassDB::bind_method(D_METHOD("resync"), &CrowdyHubTopic::resync);
	ClassDB::bind_method(D_METHOD("is_watching"), &CrowdyHubTopic::is_watching);
	ClassDB::bind_method(D_METHOD("get_state"), &CrowdyHubTopic::get_state);
	ClassDB::bind_method(D_METHOD("get_node_type"), &CrowdyHubTopic::get_node_type);
	ClassDB::bind_method(D_METHOD("get_key"), &CrowdyHubTopic::get_key);
	ClassDB::bind_method(D_METHOD("get_topic"), &CrowdyHubTopic::get_topic);

	ADD_SIGNAL(MethodInfo("state_changed", PropertyInfo(Variant::DICTIONARY, "state")));
	ADD_SIGNAL(MethodInfo("event_received", PropertyInfo(Variant::DICTIONARY, "event")));
}

} // namespace crowdy_godot
