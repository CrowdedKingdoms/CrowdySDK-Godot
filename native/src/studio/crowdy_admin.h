#pragma once

#include "core/crowdy_request.h"
#include "domains/client_calls.h"
#include "domains/crowdy_app_token.h"
#include "domains/crowdy_identity.h"

#include <crowdy/client.hpp>

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

#include <memory>

namespace crowdy_godot {

// A developer's access to the platform: the organizations, apps, access tiers, teams, channels,
// grids and server code they manage. Crowdy Studio and its command line are built on it. It is
// registered only in editor builds of Godot, so exported games do not have it.
//
// Operations are named as CrowdyCPP names them (crowdy/generated/operations.hpp) and sent with
// its generated documents. There are some eighty of them, all "variables in, JSON out", so one
// call takes the name instead of one method wrapping each; those Studio uses, with their
// arguments, are in addons/crowdy_sdk/editor/platform/*_api.gd.
//
// The platform has two kinds of sign-in. Most management takes the account's session, which
// request() sends. Teams, channels and grids belong to one app's game data and take an app
// token: enter_app() connects with one, and request_in_app() sends it.
class CrowdyAdmin : public godot::RefCounted {
	GDCLASS(CrowdyAdmin, godot::RefCounted)

public:
	// An empty api_url selects the SDK's default origin. The session is kept in session_file
	// (see SessionFileStore) and restored from it.
	static godot::Ref<CrowdyAdmin> create(const godot::String &p_api_url, const godot::String &p_session_file);
	static bool encrypts_session();

	// Signs the developer in and out; its sign-in is the one request() uses. poll() polls it.
	godot::Ref<CrowdyIdentity> get_identity() const { return identity; }
	void poll();

	godot::Ref<CrowdyRequest> request(const godot::String &p_operation, const godot::Dictionary &p_variables);

	godot::Error enter_app(const godot::Ref<CrowdyAppToken> &p_token);
	void leave_app();
	// The app entered, empty for none.
	godot::String get_app_id() const;
	godot::Ref<CrowdyRequest> request_in_app(const godot::String &p_operation, const godot::Dictionary &p_variables);

protected:
	static void _bind_methods();

private:
	godot::Ref<CrowdyRequest> send(crowdy::CrowdyClient &p_client, ClientCalls &p_calls, const godot::String &p_operation, const godot::Dictionary &p_variables);

	godot::Ref<CrowdyIdentity> identity;
	ClientCalls calls;

	std::unique_ptr<crowdy::CrowdyClient> app_client;
	godot::String app_id;
	ClientCalls app_calls;
};

} // namespace crowdy_godot
