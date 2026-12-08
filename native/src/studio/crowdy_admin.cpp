#include "studio/crowdy_admin.h"

#include "core/client_config.h"
#include "core/conversions.h"
#include "studio/parallel_transport.h"
#include "studio/session_file_store.h"

#include <crowdy/generated/operations.hpp>

#include <godot_cpp/core/class_db.hpp>

#include <string_view>
#include <utility>

using namespace godot;

namespace crowdy_godot {

namespace {

using crowdy::graphql::GraphQLOutcome;

// A deploy uploads sources and answers once its modules are stored, and losing that answer
// leaves the developer not knowing what is live: wait longer than a game would. Closing the
// editor waits as long for a request in flight, so not much longer.
constexpr long REQUEST_TIMEOUT_MS = 30000;

// What both clients start from. Studio's pages read several things at once.
crowdy::ClientConfig make_admin_config() {
	crowdy::ClientConfig config = make_client_config();
	config.asyncTransport = make_parallel_transport(config.transport);
	return config;
}

// The document of an operation in the domains a developer manages; empty for any other.
std::string_view document_of(std::string_view p_operation) {
	using Lookup = std::string_view (*)(std::string_view);
	constexpr Lookup DOMAINS[] = {
		crowdy::gen::organizations::documentFor,
		crowdy::gen::platform::documentFor,
		crowdy::gen::apps::documentFor,
		crowdy::gen::appAccess::documentFor,
		crowdy::gen::auth::documentFor,
		crowdy::gen::exec::documentFor,
		crowdy::gen::teams::documentFor,
		crowdy::gen::channels::documentFor,
		crowdy::gen::gameApps::documentFor,
	};
	for (const Lookup lookup : DOMAINS) {
		const std::string_view document = lookup(p_operation);
		if (!document.empty()) {
			return document;
		}
	}
	return {};
}

// Every operation selects one root field; its value is the answer.
Variant answer_of(const crowdy::graphql::Json &p_data) {
	Variant answer;
	p_data.forEachMember([&answer](std::string_view, const crowdy::graphql::Json &p_value) {
		answer = to_variant(p_value);
	});
	return answer;
}

} // namespace

Ref<CrowdyAdmin> CrowdyAdmin::create(const String &p_api_url, const String &p_session_file) {
	crowdy::ClientConfig config = make_admin_config();
	config.httpUrl = to_std(p_api_url.strip_edges());
	config.timeoutMs = REQUEST_TIMEOUT_MS;
	config.tokenStore = std::make_shared<SessionFileStore>(p_session_file);

	Ref<CrowdyAdmin> admin;
	admin.instantiate();
	admin->identity = CrowdyIdentity::create_with(std::move(config));
	return admin;
}

bool CrowdyAdmin::encrypts_session() {
	return SessionFileStore::encrypts();
}

void CrowdyAdmin::poll() {
	// A script reacting to a result may drop its last reference to this object.
	const Ref<CrowdyAdmin> keep_alive(this);
	identity->poll();
	calls.flush();
	if (app_client) {
		app_client->poll();
	}
	app_calls.flush();
}

Ref<CrowdyRequest> CrowdyAdmin::request(const String &p_operation, const Dictionary &p_variables) {
	return send(identity->get_client(), calls, p_operation, p_variables);
}

Error CrowdyAdmin::enter_app(const Ref<CrowdyAppToken> &p_token) {
	ERR_FAIL_COND_V_MSG(p_token.is_null(), ERR_INVALID_PARAMETER, "enter_app() needs the token of CrowdyIdentity.mint_app_token().");
	const crowdy::domains::AppTokenResponse &token = p_token->get_response();
	if (app_client && p_token->get_app_id() == app_id) {
		app_client->setToken(token.token);
		return OK;
	}
	leave_app();

	const std::string app_origin = token.applicationApiUrl.valueOrEmpty();
	crowdy::ClientConfig config = make_admin_config();
	// The app's data is served from its own datacenter.
	config.httpUrl = app_origin.empty() ? p_token->get_issuing_origin() : app_origin;
	app_client = std::make_unique<crowdy::CrowdyClient>(std::move(config));
	app_client->setToken(token.token);
	app_id = p_token->get_app_id();
	return OK;
}

void CrowdyAdmin::leave_app() {
	app_calls.cancel_all("CANCELLED", "The app was left before the platform answered.");
	app_client.reset();
	app_id = String();
}

String CrowdyAdmin::get_app_id() const {
	return app_id;
}

Ref<CrowdyRequest> CrowdyAdmin::request_in_app(const String &p_operation, const Dictionary &p_variables) {
	if (!app_client) {
		return app_calls.fail("NOT_STARTED", "Call enter_app() first.");
	}
	return send(*app_client, app_calls, p_operation, p_variables);
}

Ref<CrowdyRequest> CrowdyAdmin::send(crowdy::CrowdyClient &p_client, ClientCalls &p_calls, const String &p_operation, const Dictionary &p_variables) {
	const std::string operation = to_std(p_operation);
	const std::string_view document = document_of(operation);
	if (document.empty()) {
		return p_calls.fail("INVALID_ARGUMENT", "CrowdyCPP has no management operation named \"" + p_operation + "\".");
	}
	crowdy::graphql::JVal variables;
	String error;
	if (!to_jval(p_variables, variables, error)) {
		return p_calls.fail("INVALID_ARGUMENT", error);
	}

	auto [request, resolve] = p_calls.begin();
	p_client.graphqlClient().requestAsync(document, variables, operation, [resolve = std::move(resolve)](GraphQLOutcome p_outcome) {
		resolve(p_outcome.ok() ? CrowdyResult::success(answer_of(p_outcome.data)) : CrowdyResult::failure_from(p_outcome));
	});
	return request;
}

void CrowdyAdmin::_bind_methods() {
	ClassDB::bind_static_method("CrowdyAdmin", D_METHOD("create", "api_url", "session_file"), &CrowdyAdmin::create);
	ClassDB::bind_static_method("CrowdyAdmin", D_METHOD("encrypts_session"), &CrowdyAdmin::encrypts_session);

	ClassDB::bind_method(D_METHOD("get_identity"), &CrowdyAdmin::get_identity);
	ClassDB::bind_method(D_METHOD("poll"), &CrowdyAdmin::poll);
	ClassDB::bind_method(D_METHOD("request", "operation", "variables"), &CrowdyAdmin::request, DEFVAL(Dictionary()));

	ClassDB::bind_method(D_METHOD("enter_app", "token"), &CrowdyAdmin::enter_app);
	ClassDB::bind_method(D_METHOD("leave_app"), &CrowdyAdmin::leave_app);
	ClassDB::bind_method(D_METHOD("get_app_id"), &CrowdyAdmin::get_app_id);
	ClassDB::bind_method(D_METHOD("request_in_app", "operation", "variables"), &CrowdyAdmin::request_in_app, DEFVAL(Dictionary()));
}

} // namespace crowdy_godot
