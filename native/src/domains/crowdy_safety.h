#pragma once

#include "core/crowdy_request.h"
#include "domains/client_calls.h"
#include "session/crowdy_game_session.h"

#include <crowdy/client.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>
#include <memory>
#include <string>

namespace crowdy_godot {

// The player's own safety controls in the app being played (CrowdyCPP's client.safety()): who
// hears and sees the player, contacts, blocks, a parent's consent to voice or video, and reports
// to the app's moderators. The realtime servers enforce all of it; a change reaches the player's
// live sessions within a second.
//
// These calls need the app token, so start() takes a started CrowdyGameSession and uses its
// client, as CrowdyKit does. Call poll() once per frame on the main thread; every request
// completes from it.
class CrowdySafety : public godot::RefCounted {
	GDCLASS(CrowdySafety, godot::RefCounted)

public:
	// The platform's CommScope: how far one medium (voice or video, sent or received) reaches.
	enum Scope {
		SCOPE_OFF,
		SCOPE_CONTACTS,
		SCOPE_EVERYONE,
	};

	// What a parent consents to (the platform's ParentalConsentFeature).
	enum Medium {
		MEDIUM_VOICE,
		MEDIUM_VIDEO,
	};

	// The answer to request_parental_consent().
	enum ConsentStatus {
		CONSENT_REQUESTED,
		CONSENT_ALREADY_GRANTED,
		CONSENT_NOT_REQUIRED,
	};

	// Why a player is reported (the platform's SafetyReportReason).
	enum ReportReason {
		REASON_CHILD_SAFETY,
		REASON_HARASSMENT,
		REASON_SEXUAL_CONTENT,
		REASON_HATE,
		REASON_SELF_HARM,
		REASON_CHEATING,
		REASON_OTHER,
	};

	godot::Error start(const godot::Ref<CrowdyGameSession> &p_session);
	void stop();
	bool is_started() const { return client != nullptr; }
	void poll();

	godot::Ref<CrowdyRequest> fetch_settings();
	godot::Ref<CrowdyRequest> set_settings(const godot::Dictionary &p_choices);
	godot::Ref<CrowdyRequest> request_parental_consent(Medium p_medium, const godot::String &p_parent_email);

	godot::Ref<CrowdyRequest> fetch_contacts();
	godot::Ref<CrowdyRequest> fetch_contact_requests();
	godot::Ref<CrowdyRequest> request_contact(int64_t p_player);
	godot::Ref<CrowdyRequest> accept_contact(int64_t p_player);
	godot::Ref<CrowdyRequest> remove_contact(int64_t p_player);

	godot::Ref<CrowdyRequest> fetch_blocks();
	godot::Ref<CrowdyRequest> block_player(int64_t p_player);
	godot::Ref<CrowdyRequest> unblock_player(int64_t p_player);

	godot::Ref<CrowdyRequest> report_player(int64_t p_player, ReportReason p_reason, const godot::String &p_details,
			const godot::String &p_occurred_at, const godot::String &p_actor_id);

protected:
	static void _bind_methods();

private:
	// Runs p_send with the safety API and the app id, or fails NOT_STARTED while stopped.
	template <typename Send>
	godot::Ref<CrowdyRequest> send(Send p_send);
	// A call about another player: refuses an id that names nobody before sending.
	template <typename Send>
	godot::Ref<CrowdyRequest> send_about(int64_t p_player, Send p_send);

	// The game session's client, shared so requests in flight finish after the session stops.
	std::shared_ptr<crowdy::CrowdyClient> client;
	std::string app_id;
	ClientCalls calls;
};

} // namespace crowdy_godot

VARIANT_ENUM_CAST(crowdy_godot::CrowdySafety::Scope);
VARIANT_ENUM_CAST(crowdy_godot::CrowdySafety::Medium);
VARIANT_ENUM_CAST(crowdy_godot::CrowdySafety::ConsentStatus);
VARIANT_ENUM_CAST(crowdy_godot::CrowdySafety::ReportReason);
