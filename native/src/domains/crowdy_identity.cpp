#include "domains/crowdy_identity.h"

#include "core/client_config.h"
#include "core/conversions.h"
#include "domains/crowdy_app_token.h"

#include <crowdy/default_origin.hpp>
#include <crowdy/graphql/auth_state.hpp>

#include <godot_cpp/classes/project_settings.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>

#include <string>
#include <vector>

using namespace godot;

namespace crowdy_godot {

namespace {

using crowdy::graphql::GraphQLOutcome;

Dictionary user_of(const crowdy::domains::AuthResponse &p_auth) {
	Dictionary user;
	user["user_id"] = to_godot(p_auth.userId);
	user["email"] = to_godot(p_auth.email.valueOrEmpty());
	user["gamertag"] = to_godot(p_auth.gamertag.valueOrEmpty());
	return user;
}

Dictionary profile_of(const crowdy::graphql::Json &p_me) {
	Dictionary profile;
	profile["user_id"] = to_godot(p_me["userId"].asBigIntString());
	profile["email"] = to_godot(p_me["email"].asStringView());
	profile["gamertag"] = to_godot(p_me["gamertag"].asStringView());
	profile["disambiguation"] = to_godot(p_me["disambiguation"].asStringView());
	profile["is_confirmed"] = p_me["isConfirmed"].asBool();
	// "unknown", "under_13", "13_15", "16_17" or "18_plus": for game logic, never shown to players.
	profile["age_bracket"] = to_godot(p_me["ageBracket"].asStringView());
	profile["country"] = to_godot(p_me["country"].asStringView());
	return profile;
}

// {<player id>: {gamertag, disambiguation}} from the platform's list of public profiles.
Dictionary player_profiles_of(const crowdy::graphql::Json &p_profiles) {
	Dictionary profiles;
	for (std::size_t i = 0; i < p_profiles.size(); ++i) {
		const crowdy::graphql::Json entry = p_profiles.at(i);
		Dictionary profile;
		profile["gamertag"] = to_godot(entry["gamertag"].asStringView());
		profile["disambiguation"] = to_godot(entry["disambiguation"].asStringView());
		profiles[entry["userId"].asBigInt()] = profile;
	}
	return profiles;
}

// A linked sign-in method, as myIdentities and linkIdentity answer it.
Dictionary identity_of(const crowdy::graphql::Json &p_identity) {
	Dictionary identity;
	identity["identity_id"] = to_godot(p_identity["identityId"].asStringView());
	// "google", "apple", "discord", "email" (emailed link) or "password".
	identity["provider"] = to_godot(p_identity["provider"].asStringView());
	identity["email"] = to_godot(p_identity["email"].asStringView());
	identity["email_verified"] = p_identity["emailVerified"].asBool();
	identity["created_at"] = to_godot(p_identity["createdAt"].asStringView());
	identity["last_sign_in_at"] = to_godot(p_identity["lastLoginAt"].asStringView());
	return identity;
}

Array documents_of(const std::vector<crowdy::domains::LegalDocument> &p_documents) {
	Array documents;
	for (const crowdy::domains::LegalDocument &document : p_documents) {
		Dictionary entry;
		entry["document_id"] = to_godot(document.documentId);
		entry["version"] = to_godot(document.version);
		entry["title"] = to_godot(document.title);
		entry["url"] = to_godot(document.url);
		// Empty for the platform's documents, the app's id for an app's own.
		entry["app_id"] = to_godot(document.appId.valueOrEmpty());
		documents.push_back(entry);
	}
	return documents;
}

// The platform's limits on a gamertag and its disambiguation, checked first so a script learns of
// a mistake without a round trip.
constexpr int64_t MAX_GAMERTAG = 64;
constexpr int64_t MAX_DISAMBIGUATION = 128;

} // namespace

Ref<CrowdyIdentity> CrowdyIdentity::create(const String &p_api_url, bool p_persist_session) {
	crowdy::ClientConfig config = make_client_config();
	config.httpUrl = to_std(p_api_url.strip_edges());

	if (p_persist_session) {
		// One session file per origin, as the SDK names it, so games sharing an origin share
		// the sign-in.
		const std::string origin = config.httpUrl.empty() ? std::string(crowdy::kDefaultHttpOrigin) : config.httpUrl;
		const String directory = ProjectSettings::get_singleton()->globalize_path("user://");
		config.tokenStore = std::make_shared<crowdy::graphql::FileTokenStore>(
				crowdy::graphql::FileTokenStore::sessionPath(to_std(directory), origin));
	}

	return create_with(std::move(config));
}

Ref<CrowdyIdentity> CrowdyIdentity::create_with(crowdy::ClientConfig p_config) {
	const bool restores = p_config.tokenStore != nullptr;
	Ref<CrowdyIdentity> identity;
	identity.instantiate();
	identity->client = std::make_unique<crowdy::CrowdyClient>(std::move(p_config));
	if (restores) {
		identity->client->restoreSession();
	}
	return identity;
}

void CrowdyIdentity::poll() {
	// A script reacting to a result may drop its last reference to this object.
	const Ref<CrowdyIdentity> keep_alive(this);
	client->poll();
	requests.flush();
}

bool CrowdyIdentity::is_signed_in() const {
	return client->authState().hasToken();
}

Ref<CrowdyRequest> CrowdyIdentity::fail(const String &p_code, const String &p_message) {
	auto [id, request] = requests.create();
	requests.resolve(id, CrowdyResult::failure(p_code, p_message));
	return request;
}

std::function<void(GraphQLOutcome, crowdy::domains::AuthResponse)> CrowdyIdentity::signed_in(uint64_t p_id) {
	return [this, p_id](GraphQLOutcome p_outcome, crowdy::domains::AuthResponse p_auth) {
		requests.resolve(p_id, p_outcome.ok() ? CrowdyResult::success(user_of(p_auth)) : CrowdyResult::failure_from(p_outcome));
	};
}

std::function<void(GraphQLOutcome, bool)> CrowdyIdentity::done(uint64_t p_id) {
	return [this, p_id](GraphQLOutcome p_outcome, bool) {
		requests.resolve(p_id, p_outcome.ok() ? CrowdyResult::success() : CrowdyResult::failure_from(p_outcome));
	};
}

Ref<CrowdyRequest> CrowdyIdentity::sign_in(const String &p_email, const String &p_password) {
	auto [id, request] = requests.create();
	client->auth().loginAsync(to_std(p_email), to_std(p_password), signed_in(id));
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::register_user(const String &p_email, const String &p_password, const String &p_gamertag) {
	auto [id, request] = requests.create();
	client->auth().registerUserAsync(to_std(p_email), to_std(p_password), to_std(p_gamertag), signed_in(id));
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::sign_out() {
	auto [id, request] = requests.create();
	// The request carries the session token from the moment it is built, so the local session
	// ends now whatever the server answers.
	client->auth().logoutAsync(done(id));
	client->authState().clearToken();
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::sign_out_everywhere() {
	auto [id, request] = requests.create();
	client->auth().logoutAllDevicesAsync([this, id](GraphQLOutcome p_outcome, bool) {
		if (!p_outcome.ok()) {
			requests.resolve(id, CrowdyResult::failure_from(p_outcome));
			return;
		}
		// The platform deleted this session's token with the others.
		client->authState().clearToken();
		requests.resolve(id, CrowdyResult::success());
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::fetch_sign_in_providers() {
	auto [id, request] = requests.create();
	client->auth().availableLoginProvidersAsync([this, id](GraphQLOutcome p_outcome, std::vector<std::string> p_providers) {
		if (!p_outcome.ok()) {
			requests.resolve(id, CrowdyResult::failure_from(p_outcome));
			return;
		}
		PackedStringArray providers;
		for (const std::string &provider : p_providers) {
			providers.push_back(to_godot(provider));
		}
		requests.resolve(id, CrowdyResult::success(providers));
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::start_social_sign_in(const String &p_provider, const String &p_redirect_uri) {
	if (p_provider.strip_edges().is_empty() || p_redirect_uri.strip_edges().is_empty()) {
		return fail("INVALID_ARGUMENT", "start_social_sign_in() needs a provider from fetch_sign_in_providers() and a redirect URI registered for the app.");
	}
	auto [id, request] = requests.create();
	client->auth().socialLoginStartAsync(to_std(p_provider.strip_edges()), to_std(p_redirect_uri.strip_edges()), [this, id](GraphQLOutcome p_outcome) {
		if (!p_outcome.ok()) {
			requests.resolve(id, CrowdyResult::failure_from(p_outcome));
			return;
		}
		Dictionary start;
		start["authorize_url"] = to_godot(p_outcome.data["authorizeUrl"].asStringView());
		start["state"] = to_godot(p_outcome.data["state"].asStringView());
		requests.resolve(id, CrowdyResult::success(start));
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::complete_social_sign_in(const String &p_provider, const String &p_code, const String &p_state) {
	auto [id, request] = requests.create();
	client->auth().socialLoginCompleteAsync(to_std(p_provider.strip_edges()), to_std(p_code), to_std(p_state), signed_in(id));
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::request_sign_in_link(const String &p_email, const String &p_redirect_uri) {
	auto [id, request] = requests.create();
	client->auth().requestLoginLinkAsync(to_std(p_email.strip_edges()), to_std(p_redirect_uri.strip_edges()), [this, id](GraphQLOutcome p_outcome) {
		requests.resolve(id, p_outcome.ok() ? CrowdyResult::success() : CrowdyResult::failure_from(p_outcome));
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::complete_sign_in_link(const String &p_token) {
	if (p_token.strip_edges().is_empty()) {
		return fail("INVALID_ARGUMENT", "complete_sign_in_link() needs the token of the emailed link.");
	}
	auto [id, request] = requests.create();
	client->auth().completeLoginLinkAsync(to_std(p_token.strip_edges()), signed_in(id));
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::fetch_profile() {
	auto [id, request] = requests.create();
	client->users().meAsync([this, id](GraphQLOutcome p_outcome) {
		requests.resolve(id, p_outcome.ok() ? CrowdyResult::success(profile_of(p_outcome.data)) : CrowdyResult::failure_from(p_outcome));
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::fetch_player_profiles(const PackedInt64Array &p_players) {
	auto [id, request] = requests.create();
	std::vector<std::string> user_ids;
	user_ids.reserve(p_players.size());
	for (int64_t i = 0; i < p_players.size(); ++i) {
		user_ids.push_back(std::to_string(p_players[i]));
	}
	client->users().playerProfilesAsync(user_ids, [this, id](GraphQLOutcome p_outcome) {
		requests.resolve(id, p_outcome.ok() ? CrowdyResult::success(player_profiles_of(p_outcome.data)) : CrowdyResult::failure_from(p_outcome));
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::change_gamertag(const String &p_gamertag, const String &p_disambiguation) {
	const String gamertag = p_gamertag.strip_edges();
	const String disambiguation = p_disambiguation.strip_edges();
	if (gamertag.is_empty() || gamertag.length() > MAX_GAMERTAG) {
		return fail("INVALID_ARGUMENT", "A gamertag is 1 to 64 characters.");
	}
	if (disambiguation.length() > MAX_DISAMBIGUATION) {
		return fail("INVALID_ARGUMENT", "A disambiguation is at most 128 characters.");
	}
	auto [id, request] = requests.create();
	client->users().updateGamertagAsync(to_std(gamertag), to_std(disambiguation), [this, id](GraphQLOutcome p_outcome) {
		if (!p_outcome.ok()) {
			requests.resolve(id, CrowdyResult::failure_from(p_outcome));
			return;
		}
		Dictionary handle;
		handle["gamertag"] = to_godot(p_outcome.data["gamertag"].asStringView());
		handle["disambiguation"] = to_godot(p_outcome.data["disambiguation"].asStringView());
		requests.resolve(id, CrowdyResult::success(handle));
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::change_password(const String &p_current_password, const String &p_new_password) {
	auto [id, request] = requests.create();
	client->auth().changePasswordAsync(to_std(p_current_password), to_std(p_new_password), done(id));
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::set_password(const String &p_password) {
	auto [id, request] = requests.create();
	client->auth().setInitialPasswordAsync(to_std(p_password), done(id));
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::fetch_linked_identities() {
	auto [id, request] = requests.create();
	client->auth().myIdentitiesAsync([this, id](GraphQLOutcome p_outcome) {
		if (!p_outcome.ok()) {
			requests.resolve(id, CrowdyResult::failure_from(p_outcome));
			return;
		}
		Array identities;
		p_outcome.data.forEach([&identities](crowdy::graphql::Json p_identity) {
			identities.push_back(identity_of(p_identity));
		});
		requests.resolve(id, CrowdyResult::success(identities));
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::link_identity(const String &p_provider, const String &p_code, const String &p_state) {
	auto [id, request] = requests.create();
	client->auth().linkIdentityAsync(to_std(p_provider.strip_edges()), to_std(p_code), to_std(p_state), [this, id](GraphQLOutcome p_outcome) {
		requests.resolve(id, p_outcome.ok() ? CrowdyResult::success(identity_of(p_outcome.data)) : CrowdyResult::failure_from(p_outcome));
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::unlink_identity(const String &p_identity_id) {
	if (p_identity_id.strip_edges().is_empty()) {
		return fail("INVALID_ARGUMENT", "unlink_identity() needs an identity_id from fetch_linked_identities().");
	}
	auto [id, request] = requests.create();
	client->auth().unlinkIdentityAsync(to_std(p_identity_id.strip_edges()), [this, id](GraphQLOutcome p_outcome, bool p_removed) {
		requests.resolve(id, p_outcome.ok() ? CrowdyResult::success(p_removed) : CrowdyResult::failure_from(p_outcome));
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::delete_account() {
	auto [id, request] = requests.create();
	client->users().deleteMyAccountAsync([this, id](GraphQLOutcome p_outcome, bool) {
		if (!p_outcome.ok()) {
			requests.resolve(id, CrowdyResult::failure_from(p_outcome));
			return;
		}
		// Every session of the account ended with it.
		client->authState().clearToken();
		requests.resolve(id, CrowdyResult::success());
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::resend_confirmation_email(const String &p_email) {
	auto [id, request] = requests.create();
	client->auth().resendConfirmationEmailAsync(to_std(p_email), done(id));
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::request_password_reset(const String &p_email) {
	auto [id, request] = requests.create();
	client->auth().requestPasswordResetAsync(to_std(p_email), done(id));
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::fetch_legal_documents(const String &p_app_id) {
	auto [id, request] = requests.create();
	const std::string app_id = to_std(p_app_id.strip_edges());
	client->auth().playerLegalDocumentsAsync(
			[this, id, app_id](GraphQLOutcome p_outcome, std::vector<crowdy::domains::LegalDocument> p_documents) {
				if (!p_outcome.ok()) {
					requests.resolve(id, CrowdyResult::failure_from(p_outcome));
					return;
				}
				if (app_id.empty()) {
					requests.resolve(id, CrowdyResult::success(documents_of(p_documents)));
					return;
				}
				// The app's own documents are accepted together with the platform's.
				client->auth().appRequiredDocumentsAsync(app_id,
						[this, id, documents = std::move(p_documents)](GraphQLOutcome p_app_outcome, std::vector<crowdy::domains::LegalDocument> p_app_documents) mutable {
							if (!p_app_outcome.ok()) {
								requests.resolve(id, CrowdyResult::failure_from(p_app_outcome));
								return;
							}
							documents.insert(documents.end(), p_app_documents.begin(), p_app_documents.end());
							requests.resolve(id, CrowdyResult::success(documents_of(documents)));
						});
			});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::accept_legal_documents(const String &p_app_id) {
	auto [id, request] = requests.create();
	crowdy::domains::PlayerConsents consents;
	consents.acceptLegal = true;
	consents.appId = to_std(p_app_id.strip_edges());
	consents.method = crowdy::gen::LegalAcceptanceMethod::IN_GAME;
	client->auth().recordPlayerConsentsAsync(consents, done(id));
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::record_player_age(const String &p_birth_date, const String &p_country, bool p_parental_confirmation) {
	auto [id, request] = requests.create();
	crowdy::domains::PlayerAgeInput input;
	input.birthDate = to_std(p_birth_date.strip_edges());
	input.country = to_std(p_country.strip_edges().to_upper());
	input.parentalConfirmation = p_parental_confirmation;
	client->auth().recordPlayerAgeAsync(input, [this, id](GraphQLOutcome p_outcome, crowdy::domains::PlayerAge p_age) {
		if (!p_outcome.ok()) {
			requests.resolve(id, CrowdyResult::failure_from(p_outcome));
			return;
		}
		Dictionary age;
		age["age_bracket"] = to_godot(p_age.ageBracket.valueOrEmpty());
		age["country"] = to_godot(p_age.country.valueOrEmpty());
		requests.resolve(id, CrowdyResult::success(age));
	});
	return request;
}

Ref<CrowdyRequest> CrowdyIdentity::mint_app_token(const String &p_app_id) {
	auto [id, request] = requests.create();
	client->portal().mintAppTokenAsync(to_std(p_app_id.strip_edges()),
			[this, id](GraphQLOutcome p_outcome, crowdy::domains::AppTokenResponse p_token) {
				if (!p_outcome.ok()) {
					requests.resolve(id, CrowdyResult::failure_from(p_outcome));
					return;
				}
				requests.resolve(id, CrowdyResult::success(CrowdyAppToken::wrap(std::move(p_token), client->config().httpUrl)));
			});
	return request;
}

void CrowdyIdentity::_bind_methods() {
	ClassDB::bind_static_method("CrowdyIdentity", D_METHOD("create", "api_url", "persist_session"), &CrowdyIdentity::create, DEFVAL(true));

	ClassDB::bind_method(D_METHOD("poll"), &CrowdyIdentity::poll);
	ClassDB::bind_method(D_METHOD("is_signed_in"), &CrowdyIdentity::is_signed_in);

	ClassDB::bind_method(D_METHOD("sign_in", "email", "password"), &CrowdyIdentity::sign_in);
	ClassDB::bind_method(D_METHOD("register_user", "email", "password", "gamertag"), &CrowdyIdentity::register_user, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("sign_out"), &CrowdyIdentity::sign_out);
	ClassDB::bind_method(D_METHOD("sign_out_everywhere"), &CrowdyIdentity::sign_out_everywhere);

	ClassDB::bind_method(D_METHOD("fetch_sign_in_providers"), &CrowdyIdentity::fetch_sign_in_providers);
	ClassDB::bind_method(D_METHOD("start_social_sign_in", "provider", "redirect_uri"), &CrowdyIdentity::start_social_sign_in);
	ClassDB::bind_method(D_METHOD("complete_social_sign_in", "provider", "code", "state"), &CrowdyIdentity::complete_social_sign_in);
	ClassDB::bind_method(D_METHOD("request_sign_in_link", "email", "redirect_uri"), &CrowdyIdentity::request_sign_in_link, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("complete_sign_in_link", "token"), &CrowdyIdentity::complete_sign_in_link);

	ClassDB::bind_method(D_METHOD("fetch_profile"), &CrowdyIdentity::fetch_profile);
	ClassDB::bind_method(D_METHOD("fetch_player_profiles", "players"), &CrowdyIdentity::fetch_player_profiles);
	ClassDB::bind_method(D_METHOD("change_gamertag", "gamertag", "disambiguation"), &CrowdyIdentity::change_gamertag, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("change_password", "current_password", "new_password"), &CrowdyIdentity::change_password);
	ClassDB::bind_method(D_METHOD("set_password", "password"), &CrowdyIdentity::set_password);
	ClassDB::bind_method(D_METHOD("fetch_linked_identities"), &CrowdyIdentity::fetch_linked_identities);
	ClassDB::bind_method(D_METHOD("link_identity", "provider", "code", "state"), &CrowdyIdentity::link_identity);
	ClassDB::bind_method(D_METHOD("unlink_identity", "identity_id"), &CrowdyIdentity::unlink_identity);
	ClassDB::bind_method(D_METHOD("delete_account"), &CrowdyIdentity::delete_account);

	ClassDB::bind_method(D_METHOD("resend_confirmation_email", "email"), &CrowdyIdentity::resend_confirmation_email);
	ClassDB::bind_method(D_METHOD("request_password_reset", "email"), &CrowdyIdentity::request_password_reset);
	ClassDB::bind_method(D_METHOD("fetch_legal_documents", "app_id"), &CrowdyIdentity::fetch_legal_documents, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("accept_legal_documents", "app_id"), &CrowdyIdentity::accept_legal_documents, DEFVAL(String()));
	ClassDB::bind_method(D_METHOD("record_player_age", "birth_date", "country", "parental_confirmation"), &CrowdyIdentity::record_player_age, DEFVAL(false));

	ClassDB::bind_method(D_METHOD("mint_app_token", "app_id"), &CrowdyIdentity::mint_app_token);
}

} // namespace crowdy_godot
