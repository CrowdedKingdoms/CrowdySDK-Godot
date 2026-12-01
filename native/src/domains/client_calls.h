#pragma once

#include "core/crowdy_request.h"
#include "core/crowdy_result.h"

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>
#include <deque>
#include <functional>
#include <memory>
#include <unordered_set>
#include <utility>

namespace crowdy_godot {

// The GraphQL requests an object sends through a CrowdyClient it shares but does not own (the
// game session's client), held until its flush() delivers them.
//
// The callbacks handed to CrowdyCPP hold only a weak link to an inbox of results, never the
// owner: the shared client may run them after the owner stopped or was freed, and they must then
// do nothing. CrowdyCPP runs them from CrowdyClient::poll() on the main thread, so the inbox
// needs no lock.
class ClientCalls {
public:
	// Completes one request; safe to call after cancel_all() (it then does nothing).
	using Resolve = std::function<void(godot::Ref<CrowdyResult>)>;

	std::pair<godot::Ref<CrowdyRequest>, Resolve> begin() {
		auto [id, request] = requests.create();
		open_ids.insert(id);
		Resolve resolve = [weak = std::weak_ptr<Inbox>(inbox), id](godot::Ref<CrowdyResult> p_result) {
			if (const std::shared_ptr<Inbox> alive = weak.lock()) {
				alive->results.emplace_back(id, std::move(p_result));
			}
		};
		return { request, std::move(resolve) };
	}

	// A request that fails on the next flush(), for a call refused before anything is sent.
	godot::Ref<CrowdyRequest> fail(const godot::String &p_code, const godot::String &p_message) {
		auto [id, request] = requests.create();
		requests.resolve(id, CrowdyResult::failure(p_code, p_message));
		return request;
	}

	// Fails every open request with p_code on the next flush(); what the client answers for them
	// from now on is ignored.
	void cancel_all(const godot::String &p_code, const godot::String &p_message) {
		for (const uint64_t id : open_ids) {
			requests.resolve(id, CrowdyResult::failure(p_code, p_message));
		}
		open_ids.clear();
		inbox = std::make_shared<Inbox>();
	}

	void flush() {
		// A script reacting to a completion may cancel_all(), which replaces the inbox.
		const std::shared_ptr<Inbox> current = inbox;
		while (current == inbox && !current->results.empty()) {
			auto [id, result] = std::move(current->results.front());
			current->results.pop_front();
			if (open_ids.erase(id) != 0) {
				requests.resolve(id, result);
			}
		}
		requests.flush();
	}

private:
	struct Inbox {
		std::deque<std::pair<uint64_t, godot::Ref<CrowdyResult>>> results;
	};

	std::shared_ptr<Inbox> inbox = std::make_shared<Inbox>();
	// Requests sent and not yet answered or cancelled.
	std::unordered_set<uint64_t> open_ids;
	PendingRequests requests;
};

} // namespace crowdy_godot
