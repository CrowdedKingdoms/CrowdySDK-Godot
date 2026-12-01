#pragma once

#include "core/crowdy_request.h"
#include "core/crowdy_result.h"

#include <crowdy/kit/protocol.hpp>

#include <godot_cpp/variant/string.hpp>

#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <unordered_set>
#include <utility>

namespace crowdy_godot {

// The Game Kit calls and listener events of one kit object (CrowdyMatchQueue,
// CrowdyKitSession), held until its flush() delivers them from CrowdyKit.poll().
//
// What is handed to CrowdyCPP holds only a weak link to an inbox of plain C++ values, never the
// owner: the kit runs callbacks still queued when it closes, on a later poll, after the owner may
// have been detached or freed, and they must then do nothing. CrowdyCPP runs every kit callback
// from CrowdyClient::poll() on the main thread, so the inbox needs no lock.
template <typename Owner>
class KitCalls {
public:
	using Event = std::function<void(Owner &)>;
	// Queues an event for the next flush(); safe to call after cancel_all() (it then does nothing).
	using EventQueue = std::function<void(Event)>;

	// A request, and the callback that completes it with the kit's reply.
	std::pair<godot::Ref<CrowdyRequest>, crowdy::kit::KitCallback> begin() {
		auto [id, request] = requests.create();
		open_ids.insert(id);
		crowdy::kit::KitCallback done = [weak = std::weak_ptr<Inbox>(inbox), id](crowdy::kit::KitReply p_reply) {
			if (const std::shared_ptr<Inbox> alive = weak.lock()) {
				alive->replies.emplace_back(id, std::move(p_reply));
			}
		};
		return { request, std::move(done) };
	}

	// A request that fails on the next flush(), for a call refused before anything is sent.
	godot::Ref<CrowdyRequest> fail(const godot::String &p_code, const godot::String &p_message) {
		auto [id, request] = requests.create();
		requests.resolve(id, CrowdyResult::failure(p_code, p_message));
		return request;
	}

	// For listeners handed to CrowdyCPP: they capture this queue, never the owner.
	EventQueue event_queue() const {
		return [weak = std::weak_ptr<Inbox>(inbox)](Event p_event) {
			if (const std::shared_ptr<Inbox> alive = weak.lock()) {
				alive->events.push_back(std::move(p_event));
			}
		};
	}

	// Fails every open request with p_code and drops what is queued: what the kit sends from now
	// on, for calls made before, is ignored.
	void cancel_all(const godot::String &p_code, const godot::String &p_message) {
		for (const uint64_t id : open_ids) {
			requests.resolve(id, CrowdyResult::failure(p_code, p_message));
		}
		open_ids.clear();
		inbox = std::make_shared<Inbox>();
	}

	// Emits the queued events, then completes the answered requests, so a script resuming after
	// `await request.completed` already sees the state the answer brought.
	void flush(Owner &p_owner) {
		// A script reacting to an event may cancel_all(), which replaces the inbox.
		const std::shared_ptr<Inbox> current = inbox;
		while (current == inbox && !current->events.empty()) {
			const Event event = std::move(current->events.front());
			current->events.pop_front();
			event(p_owner);
		}
		while (current == inbox && !current->replies.empty()) {
			auto [id, reply] = std::move(current->replies.front());
			current->replies.pop_front();
			if (open_ids.erase(id) != 0) {
				requests.resolve(id, CrowdyResult::from_kit_reply(reply));
			}
		}
		requests.flush();
	}

private:
	struct Inbox {
		std::deque<Event> events;
		std::deque<std::pair<uint64_t, crowdy::kit::KitReply>> replies;
	};

	std::shared_ptr<Inbox> inbox = std::make_shared<Inbox>();
	// Requests sent to the kit and not yet answered or cancelled.
	std::unordered_set<uint64_t> open_ids;
	PendingRequests requests;
};

} // namespace crowdy_godot
