#pragma once

#include "core/crowdy_request.h"

#include <crowdy/client.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>
#include <functional>
#include <memory>

namespace crowdy_godot {

// The player's platform account: signing in (password, emailed link or a social provider), the
// gates a new account passes before it may play (email confirmation, legal documents, age),
// managing the account (gamertag, password, linked sign-ins, sessions, deletion), and minting
// the app tokens that start game sessions. Wraps the identity CrowdyClient on the shared API
// origin; game sessions run on their own per-app client (see CrowdyGameSession).
//
// Every operation is asynchronous and returns a CrowdyRequest. Results are delivered from
// poll(), which the owner calls once per frame on the main thread.
class CrowdyIdentity : public godot::RefCounted {
	GDCLASS(CrowdyIdentity, godot::RefCounted)

public:
	// An empty api_url selects the SDK's default origin. With persist_session the session token
	// is kept in user:// so the player stays signed in across launches.
	static godot::Ref<CrowdyIdentity> create(const godot::String &p_api_url, bool p_persist_session);
	// An identity on a client of p_config, signed in when its token store holds a session
	// (CrowdyAdmin, which keeps its session elsewhere).
	static godot::Ref<CrowdyIdentity> create_with(crowdy::ClientConfig p_config);

	// The client the sign-in belongs to, for C++ that sends other calls with it.
	crowdy::CrowdyClient &get_client() { return *client; }

	void poll();
	bool is_signed_in() const;

	godot::Ref<CrowdyRequest> sign_in(const godot::String &p_email, const godot::String &p_password);
	godot::Ref<CrowdyRequest> register_user(const godot::String &p_email, const godot::String &p_password, const godot::String &p_gamertag);
	godot::Ref<CrowdyRequest> sign_out();
	godot::Ref<CrowdyRequest> sign_out_everywhere();

	godot::Ref<CrowdyRequest> fetch_sign_in_providers();
	godot::Ref<CrowdyRequest> start_social_sign_in(const godot::String &p_provider, const godot::String &p_redirect_uri);
	godot::Ref<CrowdyRequest> complete_social_sign_in(const godot::String &p_provider, const godot::String &p_code, const godot::String &p_state);
	godot::Ref<CrowdyRequest> request_sign_in_link(const godot::String &p_email, const godot::String &p_redirect_uri);
	godot::Ref<CrowdyRequest> complete_sign_in_link(const godot::String &p_token);

	godot::Ref<CrowdyRequest> fetch_profile();
	godot::Ref<CrowdyRequest> fetch_player_profiles(const godot::PackedInt64Array &p_players);
	godot::Ref<CrowdyRequest> change_gamertag(const godot::String &p_gamertag, const godot::String &p_disambiguation);
	godot::Ref<CrowdyRequest> change_password(const godot::String &p_current_password, const godot::String &p_new_password);
	godot::Ref<CrowdyRequest> set_password(const godot::String &p_password);
	godot::Ref<CrowdyRequest> fetch_linked_identities();
	godot::Ref<CrowdyRequest> link_identity(const godot::String &p_provider, const godot::String &p_code, const godot::String &p_state);
	godot::Ref<CrowdyRequest> unlink_identity(const godot::String &p_identity_id);
	godot::Ref<CrowdyRequest> delete_account();

	godot::Ref<CrowdyRequest> resend_confirmation_email(const godot::String &p_email);
	godot::Ref<CrowdyRequest> request_password_reset(const godot::String &p_email);
	godot::Ref<CrowdyRequest> fetch_legal_documents(const godot::String &p_app_id);
	godot::Ref<CrowdyRequest> accept_legal_documents(const godot::String &p_app_id);
	godot::Ref<CrowdyRequest> record_player_age(const godot::String &p_birth_date, const godot::String &p_country, bool p_parental_confirmation);

	godot::Ref<CrowdyRequest> mint_app_token(const godot::String &p_app_id);

protected:
	static void _bind_methods();

private:
	// A request that fails on the next poll(), for a call refused before anything is sent.
	godot::Ref<CrowdyRequest> fail(const godot::String &p_code, const godot::String &p_message);
	// The callback of a call that signs in: answers the user, whose session token CrowdyCPP stored.
	std::function<void(crowdy::graphql::GraphQLOutcome, crowdy::domains::AuthResponse)> signed_in(uint64_t p_id);
	// The callback of a call whose answer is only whether it was done.
	std::function<void(crowdy::graphql::GraphQLOutcome, bool)> done(uint64_t p_id);

	std::unique_ptr<crowdy::CrowdyClient> client;
	PendingRequests requests;
};

} // namespace crowdy_godot
