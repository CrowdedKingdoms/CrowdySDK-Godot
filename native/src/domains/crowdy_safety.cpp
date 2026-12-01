#include "domains/crowdy_safety.h"

#include "core/conversions.h"

#include <crowdy/core/uuid.hpp>
#include <crowdy/domains/safety.hpp>
#include <crowdy/graphql/json.hpp>

#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>

#include <optional>
#include <string>
#include <utility>
#include <vector>

using namespace godot;

namespace crowdy_godot {

namespace {

using crowdy::gen::CommScope;
using crowdy::graphql::GraphQLOutcome;

// The platform's limit on a report's own words, checked first so a script learns of it without
// a round trip.
constexpr int64_t MAX_REPORT_DETAILS = 1000;

// The keys of a settings Dictionary, one per medium and direction.
const char *const VOICE_SEND = "voice_send";
const char *const VOICE_RECEIVE = "voice_receive";
const char *const VIDEO_SEND = "video_send";
const char *const VIDEO_RECEIVE = "video_receive";

CrowdySafety::Scope scope_of(CommScope p_scope) {
	switch (p_scope) {
		case CommScope::CONTACTS:
			return CrowdySafety::SCOPE_CONTACTS;
		case CommScope::EVERYONE:
			return CrowdySafety::SCOPE_EVERYONE;
		case CommScope::OFF:
			break;
	}
	return CrowdySafety::SCOPE_OFF;
}

int64_t player_of(const std::string &p_user_id) {
	return crowdy::graphql::parseBigInt(p_user_id).value_or(0);
}

Dictionary settings_of(const crowdy::domains::CommSettings &p_settings) {
	Dictionary settings;
	settings["is_minor"] = p_settings.isMinor;
	settings[VOICE_SEND] = scope_of(p_settings.voiceSend);
	settings[VOICE_RECEIVE] = scope_of(p_settings.voiceReceive);
	settings[VIDEO_SEND] = scope_of(p_settings.videoSend);
	settings[VIDEO_RECEIVE] = scope_of(p_settings.videoReceive);
	// Only what the player picked: a medium left at the default (everyone) has no key.
	Dictionary choices;
	const std::pair<const char *, const std::optional<CommScope> &> picked[] = {
		{ VOICE_SEND, p_settings.choices.voiceSend },
		{ VOICE_RECEIVE, p_settings.choices.voiceReceive },
		{ VIDEO_SEND, p_settings.choices.videoSend },
		{ VIDEO_RECEIVE, p_settings.choices.videoReceive },
	};
	for (const auto &[key, choice] : picked) {
		if (choice) {
			choices[key] = scope_of(*choice);
		}
	}
	settings["choices"] = choices;
	settings["voice_allowed"] = scope_of(p_settings.voiceAllowed);
	settings["video_allowed"] = scope_of(p_settings.videoAllowed);
	settings["voice_consent"] = p_settings.voiceConsent;
	settings["video_consent"] = p_settings.videoConsent;
	settings["updated_at"] = to_godot(p_settings.updatedAt.valueOrEmpty());
	return settings;
}

Dictionary contact_of(const crowdy::domains::PlayerContact &p_contact) {
	Dictionary contact;
	contact["player"] = player_of(p_contact.userId);
	contact["accepted"] = p_contact.state == crowdy::gen::ContactState::ACCEPTED;
	contact["created_at"] = to_godot(p_contact.createdAt);
	contact["accepted_at"] = to_godot(p_contact.acceptedAt.valueOrEmpty());
	return contact;
}

Dictionary contact_request_of(const crowdy::domains::ContactRequest &p_request) {
	Dictionary request;
	request["player"] = player_of(p_request.userId);
	request["incoming"] = p_request.direction == crowdy::gen::ContactRequestDirection::INCOMING;
	request["created_at"] = to_godot(p_request.createdAt);
	return request;
}

Dictionary block_of(const crowdy::domains::PlayerBlock &p_block) {
	Dictionary block;
	block["player"] = player_of(p_block.userId);
	block["created_at"] = to_godot(p_block.createdAt);
	return block;
}

template <typename T, typename Convert>
Array array_of(const std::vector<T> &p_values, Convert p_convert) {
	Array values;
	for (const T &value : p_values) {
		values.push_back(p_convert(value));
	}
	return values;
}

// The CommScope a settings value names; false for anything but a Scope.
bool parse_scope(const Variant &p_value, CommScope &r_scope) {
	if (p_value.get_type() != Variant::INT) {
		return false;
	}
	switch (static_cast<int64_t>(p_value)) {
		case CrowdySafety::SCOPE_OFF:
			r_scope = CommScope::OFF;
			return true;
		case CrowdySafety::SCOPE_CONTACTS:
			r_scope = CommScope::CONTACTS;
			return true;
		case CrowdySafety::SCOPE_EVERYONE:
			r_scope = CommScope::EVERYONE;
			return true;
	}
	return false;
}

// The choices of set_settings(); false with r_error for a key or value it does not take.
bool parse_choices(const Dictionary &p_choices, crowdy::domains::CommChoicesInput &r_input, String &r_error) {
	const Array keys = p_choices.keys();
	for (int64_t i = 0; i < keys.size(); ++i) {
		const String key = keys[i];
		std::optional<CommScope> *field = nullptr;
		if (key == VOICE_SEND) {
			field = &r_input.voiceSend;
		} else if (key == VOICE_RECEIVE) {
			field = &r_input.voiceReceive;
		} else if (key == VIDEO_SEND) {
			field = &r_input.videoSend;
		} else if (key == VIDEO_RECEIVE) {
			field = &r_input.videoReceive;
		} else {
			r_error = vformat("set_settings() takes voice_send, voice_receive, video_send and video_receive, not \"%s\".", key);
			return false;
		}
		CommScope scope;
		if (!parse_scope(p_choices[keys[i]], scope)) {
			r_error = vformat("set_settings() takes a CrowdySafety.Scope for %s.", key);
			return false;
		}
		*field = scope;
	}
	return true;
}

std::optional<crowdy::gen::ParentalConsentFeature> feature_of(CrowdySafety::Medium p_medium) {
	switch (p_medium) {
		case CrowdySafety::MEDIUM_VOICE:
			return crowdy::gen::ParentalConsentFeature::VOICE;
		case CrowdySafety::MEDIUM_VIDEO:
			return crowdy::gen::ParentalConsentFeature::VIDEO;
	}
	return std::nullopt;
}

CrowdySafety::ConsentStatus consent_status_of(crowdy::gen::ParentalConsentRequestStatus p_status) {
	switch (p_status) {
		case crowdy::gen::ParentalConsentRequestStatus::ALREADY_GRANTED:
			return CrowdySafety::CONSENT_ALREADY_GRANTED;
		case crowdy::gen::ParentalConsentRequestStatus::NOT_REQUIRED:
			return CrowdySafety::CONSENT_NOT_REQUIRED;
		case crowdy::gen::ParentalConsentRequestStatus::REQUESTED:
			break;
	}
	return CrowdySafety::CONSENT_REQUESTED;
}

std::optional<crowdy::gen::SafetyReportReason> reason_of(CrowdySafety::ReportReason p_reason) {
	switch (p_reason) {
		case CrowdySafety::REASON_CHILD_SAFETY:
			return crowdy::gen::SafetyReportReason::CHILD_SAFETY;
		case CrowdySafety::REASON_HARASSMENT:
			return crowdy::gen::SafetyReportReason::HARASSMENT;
		case CrowdySafety::REASON_SEXUAL_CONTENT:
			return crowdy::gen::SafetyReportReason::SEXUAL_CONTENT;
		case CrowdySafety::REASON_HATE:
			return crowdy::gen::SafetyReportReason::HATE;
		case CrowdySafety::REASON_SELF_HARM:
			return crowdy::gen::SafetyReportReason::SELF_HARM;
		case CrowdySafety::REASON_CHEATING:
			return crowdy::gen::SafetyReportReason::CHEATING;
		case CrowdySafety::REASON_OTHER:
			return crowdy::gen::SafetyReportReason::OTHER;
	}
	return std::nullopt;
}

// The callback of a call answering one value: converts it on success.
template <typename T, typename Convert>
auto answer(ClientCalls::Resolve p_resolve, Convert p_convert) {
	return [resolve = std::move(p_resolve), p_convert](GraphQLOutcome p_outcome, T p_value) {
		resolve(p_outcome.ok() ? CrowdyResult::success(p_convert(p_value)) : CrowdyResult::failure_from(p_outcome));
	};
}

} // namespace

Error CrowdySafety::start(const Ref<CrowdyGameSession> &p_session) {
	ERR_FAIL_COND_V_MSG(p_session.is_null(), ERR_INVALID_PARAMETER, "CrowdySafety.start() needs a CrowdyGameSession.");
	const crowdy::GameSession &game = p_session->get_game();
	if (!game.ok()) {
		return ERR_UNCONFIGURED;
	}
	stop();
	client = game.client;
	app_id = game.token.appId;
	return OK;
}

void CrowdySafety::stop() {
	calls.cancel_all("NOT_STARTED", "Crowdy.safety was stopped before the platform answered.");
	client.reset();
	app_id.clear();
}

void CrowdySafety::poll() {
	// A script reacting to a result may drop its last reference to this object.
	const Ref<CrowdySafety> keep_alive(this);
	// The session polls the same client; polling it here too answers requests after it stops.
	if (client) {
		client->poll();
	}
	calls.flush();
}

template <typename Send>
Ref<CrowdyRequest> CrowdySafety::send(Send p_send) {
	if (!client) {
		return calls.fail("NOT_STARTED", "Start Crowdy.safety (Crowdy.start_session() does) before using it.");
	}
	auto [request, resolve] = calls.begin();
	p_send(client->safety(), app_id, std::move(resolve));
	return request;
}

template <typename Send>
Ref<CrowdyRequest> CrowdySafety::send_about(int64_t p_player, Send p_send) {
	if (p_player <= 0) {
		return calls.fail("INVALID_ARGUMENT", "Name a player by their id, such as Crowdy.kit.get_player_id() gives.");
	}
	const std::string user_id = std::to_string(p_player);
	return send([&](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, ClientCalls::Resolve p_resolve) {
		p_send(p_safety, p_app_id, user_id, std::move(p_resolve));
	});
}

Ref<CrowdyRequest> CrowdySafety::fetch_settings() {
	return send([](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, ClientCalls::Resolve p_resolve) {
		p_safety.commSettingsAsync(p_app_id, answer<crowdy::domains::CommSettings>(std::move(p_resolve), settings_of));
	});
}

Ref<CrowdyRequest> CrowdySafety::set_settings(const Dictionary &p_choices) {
	crowdy::domains::CommChoicesInput input;
	String error;
	if (!parse_choices(p_choices, input, error)) {
		return calls.fail("INVALID_ARGUMENT", error);
	}
	return send([&input](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, ClientCalls::Resolve p_resolve) {
		p_safety.setCommSettingsAsync(p_app_id, input, answer<crowdy::domains::CommSettings>(std::move(p_resolve), settings_of));
	});
}

Ref<CrowdyRequest> CrowdySafety::request_parental_consent(Medium p_medium, const String &p_parent_email) {
	const std::optional<crowdy::gen::ParentalConsentFeature> feature = feature_of(p_medium);
	if (!feature) {
		return calls.fail("INVALID_ARGUMENT", "request_parental_consent() takes CrowdySafety.MEDIUM_VOICE or MEDIUM_VIDEO.");
	}
	const std::string parent_email = to_std(p_parent_email.strip_edges());
	if (parent_email.empty()) {
		return calls.fail("INVALID_ARGUMENT", "request_parental_consent() needs the parent's email address.");
	}
	return send([&](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, ClientCalls::Resolve p_resolve) {
		p_safety.requestParentalConsentAsync(p_app_id, *feature, parent_email,
				answer<crowdy::domains::ParentalConsentRequest>(std::move(p_resolve), [](const crowdy::domains::ParentalConsentRequest &p_request) {
					Dictionary consent;
					consent["status"] = consent_status_of(p_request.status);
					return consent;
				}));
	});
}

Ref<CrowdyRequest> CrowdySafety::fetch_contacts() {
	return send([](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, ClientCalls::Resolve p_resolve) {
		p_safety.contactsAsync(p_app_id, answer<std::vector<crowdy::domains::PlayerContact>>(std::move(p_resolve), [](const auto &p_contacts) {
			return array_of(p_contacts, contact_of);
		}));
	});
}

Ref<CrowdyRequest> CrowdySafety::fetch_contact_requests() {
	return send([](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, ClientCalls::Resolve p_resolve) {
		p_safety.contactRequestsAsync(p_app_id, answer<std::vector<crowdy::domains::ContactRequest>>(std::move(p_resolve), [](const auto &p_requests) {
			return array_of(p_requests, contact_request_of);
		}));
	});
}

Ref<CrowdyRequest> CrowdySafety::request_contact(int64_t p_player) {
	return send_about(p_player, [](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, const std::string &p_user_id, ClientCalls::Resolve p_resolve) {
		p_safety.requestContactAsync(p_app_id, p_user_id, answer<crowdy::domains::PlayerContact>(std::move(p_resolve), contact_of));
	});
}

Ref<CrowdyRequest> CrowdySafety::accept_contact(int64_t p_player) {
	return send_about(p_player, [](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, const std::string &p_user_id, ClientCalls::Resolve p_resolve) {
		p_safety.acceptContactAsync(p_app_id, p_user_id, answer<crowdy::domains::PlayerContact>(std::move(p_resolve), contact_of));
	});
}

Ref<CrowdyRequest> CrowdySafety::remove_contact(int64_t p_player) {
	return send_about(p_player, [](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, const std::string &p_user_id, ClientCalls::Resolve p_resolve) {
		p_safety.removeContactAsync(p_app_id, p_user_id, answer<bool>(std::move(p_resolve), [](bool p_removed) { return p_removed; }));
	});
}

Ref<CrowdyRequest> CrowdySafety::fetch_blocks() {
	return send([](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, ClientCalls::Resolve p_resolve) {
		p_safety.blocksAsync(p_app_id, answer<std::vector<crowdy::domains::PlayerBlock>>(std::move(p_resolve), [](const auto &p_blocks) {
			return array_of(p_blocks, block_of);
		}));
	});
}

Ref<CrowdyRequest> CrowdySafety::block_player(int64_t p_player) {
	return send_about(p_player, [](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, const std::string &p_user_id, ClientCalls::Resolve p_resolve) {
		p_safety.blockAsync(p_app_id, p_user_id, answer<crowdy::domains::PlayerBlock>(std::move(p_resolve), block_of));
	});
}

Ref<CrowdyRequest> CrowdySafety::unblock_player(int64_t p_player) {
	return send_about(p_player, [](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, const std::string &p_user_id, ClientCalls::Resolve p_resolve) {
		p_safety.unblockAsync(p_app_id, p_user_id, answer<bool>(std::move(p_resolve), [](bool p_unblocked) { return p_unblocked; }));
	});
}

Ref<CrowdyRequest> CrowdySafety::report_player(int64_t p_player, ReportReason p_reason, const String &p_details,
		const String &p_occurred_at, const String &p_actor_id) {
	crowdy::domains::SafetyReportFiling report;
	const std::optional<crowdy::gen::SafetyReportReason> reason = reason_of(p_reason);
	if (!reason) {
		return calls.fail("INVALID_ARGUMENT", "report_player() takes a CrowdySafety.ReportReason.");
	}
	report.reason = *reason;
	if (p_details.length() > MAX_REPORT_DETAILS) {
		return calls.fail("INVALID_ARGUMENT", "A report's details are at most 1,000 characters.");
	}
	if (!p_details.strip_edges().is_empty()) {
		report.details = to_std(p_details.strip_edges());
	}
	if (!p_actor_id.is_empty()) {
		crowdy::core::ActorUuid uuid;
		if (!parse_actor_id(p_actor_id, uuid)) {
			return calls.fail("INVALID_ARGUMENT", "actor_id is a 32-character actor id, as CrowdyGameSession names actors.");
		}
		report.reportedActorUuid = to_std(to_actor_id(uuid));
	}
	// The platform takes ISO-8601; Godot's UTC date and time lack only the zone.
	report.occurredAt = p_occurred_at.is_empty()
			? to_std(Time::get_singleton()->get_datetime_string_from_system(true) + "Z")
			: to_std(p_occurred_at);
	return send_about(p_player, [&report](crowdy::domains::SafetyAPI &p_safety, const std::string &p_app_id, const std::string &p_user_id, ClientCalls::Resolve p_resolve) {
		report.appId = p_app_id;
		report.reportedUserId = p_user_id;
		p_safety.fileReportAsync(report, answer<crowdy::domains::SafetyReportReceipt>(std::move(p_resolve), [](const crowdy::domains::SafetyReportReceipt &p_receipt) {
			Dictionary receipt;
			receipt["report_id"] = to_godot(p_receipt.reportId);
			receipt["filed_at"] = to_godot(p_receipt.filedAt);
			return receipt;
		}));
	});
}

void CrowdySafety::_bind_methods() {
	ClassDB::bind_method(D_METHOD("start", "session"), &CrowdySafety::start);
	ClassDB::bind_method(D_METHOD("stop"), &CrowdySafety::stop);
	ClassDB::bind_method(D_METHOD("is_started"), &CrowdySafety::is_started);
	ClassDB::bind_method(D_METHOD("poll"), &CrowdySafety::poll);

	ClassDB::bind_method(D_METHOD("fetch_settings"), &CrowdySafety::fetch_settings);
	ClassDB::bind_method(D_METHOD("set_settings", "choices"), &CrowdySafety::set_settings);
	ClassDB::bind_method(D_METHOD("request_parental_consent", "medium", "parent_email"), &CrowdySafety::request_parental_consent);

	ClassDB::bind_method(D_METHOD("fetch_contacts"), &CrowdySafety::fetch_contacts);
	ClassDB::bind_method(D_METHOD("fetch_contact_requests"), &CrowdySafety::fetch_contact_requests);
	ClassDB::bind_method(D_METHOD("request_contact", "player"), &CrowdySafety::request_contact);
	ClassDB::bind_method(D_METHOD("accept_contact", "player"), &CrowdySafety::accept_contact);
	ClassDB::bind_method(D_METHOD("remove_contact", "player"), &CrowdySafety::remove_contact);

	ClassDB::bind_method(D_METHOD("fetch_blocks"), &CrowdySafety::fetch_blocks);
	ClassDB::bind_method(D_METHOD("block_player", "player"), &CrowdySafety::block_player);
	ClassDB::bind_method(D_METHOD("unblock_player", "player"), &CrowdySafety::unblock_player);

	ClassDB::bind_method(D_METHOD("report_player", "player", "reason", "details", "occurred_at", "actor_id"), &CrowdySafety::report_player,
			DEFVAL(String()), DEFVAL(String()), DEFVAL(String()));

	BIND_ENUM_CONSTANT(SCOPE_OFF);
	BIND_ENUM_CONSTANT(SCOPE_CONTACTS);
	BIND_ENUM_CONSTANT(SCOPE_EVERYONE);
	BIND_ENUM_CONSTANT(MEDIUM_VOICE);
	BIND_ENUM_CONSTANT(MEDIUM_VIDEO);
	BIND_ENUM_CONSTANT(CONSENT_REQUESTED);
	BIND_ENUM_CONSTANT(CONSENT_ALREADY_GRANTED);
	BIND_ENUM_CONSTANT(CONSENT_NOT_REQUIRED);
	BIND_ENUM_CONSTANT(REASON_CHILD_SAFETY);
	BIND_ENUM_CONSTANT(REASON_HARASSMENT);
	BIND_ENUM_CONSTANT(REASON_SEXUAL_CONTENT);
	BIND_ENUM_CONSTANT(REASON_HATE);
	BIND_ENUM_CONSTANT(REASON_SELF_HARM);
	BIND_ENUM_CONSTANT(REASON_CHEATING);
	BIND_ENUM_CONSTANT(REASON_OTHER);
}

} // namespace crowdy_godot
