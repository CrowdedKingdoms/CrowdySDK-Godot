#include "kit/crowdy_match_queue.h"

#include "core/conversions.h"

#include <godot_cpp/core/class_db.hpp>

#include <string>
#include <utility>

using namespace godot;

namespace crowdy_godot {

namespace {

// CrowdyCPP's floor for the place poll.
constexpr int MIN_WATCH_INTERVAL_MS = 500;

} // namespace

void CrowdyMatchQueue::attach(crowdy::kit::MatchQueue &p_queue) {
	queue = &p_queue;
	const KitCalls<CrowdyMatchQueue>::EventQueue events = calls.event_queue();
	queue->onPlace([events](const crowdy::graphql::Json &p_place) {
		events([p_place](CrowdyMatchQueue &p_self) {
			p_self.emit_signal("place_changed", to_dictionary(p_place));
		});
	});
	queue->onMatched([events](const std::string &p_session) {
		events([p_session](CrowdyMatchQueue &p_self) {
			p_self.emit_signal("matched", to_godot(p_session));
		});
	});
}

void CrowdyMatchQueue::detach() {
	// The kit's queue goes with the kit, its listeners and watch with it.
	queue = nullptr;
	calls.cancel_all("NOT_STARTED", "Crowdy.kit was stopped before the queue answered.");
}

template <typename Call>
Ref<CrowdyRequest> CrowdyMatchQueue::send(Call p_call) {
	if (!queue) {
		return calls.fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before using a queue.");
	}
	auto [request, done] = calls.begin();
	p_call(*queue, std::move(done));
	return request;
}

Ref<CrowdyRequest> CrowdyMatchQueue::join(int64_t p_rating, const PackedInt64Array &p_party) {
	crowdy::kit::MatchJoin request;
	request.rating = p_rating;
	request.party.assign(p_party.ptr(), p_party.ptr() + p_party.size());
	return send([&request](crowdy::kit::MatchQueue &p_queue, crowdy::kit::KitCallback p_done) {
		p_queue.join(request, std::move(p_done));
	});
}

Ref<CrowdyRequest> CrowdyMatchQueue::leave() {
	return send([](crowdy::kit::MatchQueue &p_queue, crowdy::kit::KitCallback p_done) { p_queue.leave(std::move(p_done)); });
}

Ref<CrowdyRequest> CrowdyMatchQueue::accept() {
	return send([](crowdy::kit::MatchQueue &p_queue, crowdy::kit::KitCallback p_done) { p_queue.accept(std::move(p_done)); });
}

Ref<CrowdyRequest> CrowdyMatchQueue::decline() {
	return send([](crowdy::kit::MatchQueue &p_queue, crowdy::kit::KitCallback p_done) { p_queue.decline(std::move(p_done)); });
}

Ref<CrowdyRequest> CrowdyMatchQueue::status() {
	return send([](crowdy::kit::MatchQueue &p_queue, crowdy::kit::KitCallback p_done) { p_queue.status(std::move(p_done)); });
}

void CrowdyMatchQueue::watch(int p_interval_ms) {
	ERR_FAIL_COND_MSG(p_interval_ms < MIN_WATCH_INTERVAL_MS, "The watch interval is at least 500 ms.");
	ERR_FAIL_NULL_MSG(queue, "Start Crowdy.kit before watching a queue.");
	queue->watch(p_interval_ms);
}

void CrowdyMatchQueue::unwatch() {
	if (queue) {
		queue->unwatch();
	}
}

Dictionary CrowdyMatchQueue::get_place() const {
	return queue ? to_dictionary(queue->place()) : Dictionary();
}

void CrowdyMatchQueue::_bind_methods() {
	ClassDB::bind_method(D_METHOD("join", "rating", "party"), &CrowdyMatchQueue::join, DEFVAL(0), DEFVAL(PackedInt64Array()));
	ClassDB::bind_method(D_METHOD("leave"), &CrowdyMatchQueue::leave);
	ClassDB::bind_method(D_METHOD("accept"), &CrowdyMatchQueue::accept);
	ClassDB::bind_method(D_METHOD("decline"), &CrowdyMatchQueue::decline);
	ClassDB::bind_method(D_METHOD("status"), &CrowdyMatchQueue::status);
	ClassDB::bind_method(D_METHOD("watch", "interval_ms"), &CrowdyMatchQueue::watch, DEFVAL(2000));
	ClassDB::bind_method(D_METHOD("unwatch"), &CrowdyMatchQueue::unwatch);
	ClassDB::bind_method(D_METHOD("get_place"), &CrowdyMatchQueue::get_place);
	ClassDB::bind_method(D_METHOD("get_name"), &CrowdyMatchQueue::get_name);

	ADD_SIGNAL(MethodInfo("place_changed", PropertyInfo(Variant::DICTIONARY, "place")));
	ADD_SIGNAL(MethodInfo("matched", PropertyInfo(Variant::STRING, "session_key")));
}

} // namespace crowdy_godot
