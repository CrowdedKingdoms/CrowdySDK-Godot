#pragma once

#include <crowdy/graphql/auth_state.hpp>

#include <godot_cpp/variant/string.hpp>

#include <string>

namespace crowdy_godot {

// Keeps a developer's session token in one file of their user profile. A developer session can
// deploy and archive apps, so unlike a player's (CrowdyCPP's FileTokenStore) it is encrypted
// where the system offers it: on Windows with DPAPI, for the signed-in Windows user only.
// Elsewhere it is plain text, readable by its owner only.
//
// CrowdyCPP calls it from CrowdyClient::poll() and from calls scripts make: the main thread.
class SessionFileStore final : public crowdy::graphql::ITokenStore {
public:
	explicit SessionFileStore(const godot::String &p_path);

	static bool encrypts();

	// Empty when there is no session, or the file is not one this user on this machine can read.
	std::string load() override;
	void save(const std::string &p_token) override;
	void clear() override;

private:
	godot::String path;
};

} // namespace crowdy_godot
