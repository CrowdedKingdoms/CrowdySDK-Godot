#include "studio/session_file_store.h"

#include "core/conversions.h"

#include <crowdy/core/base64.hpp>

#include <godot_cpp/classes/dir_access.hpp>
#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/core/error_macros.hpp>

#include <optional>
#include <string_view>
#include <vector>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <dpapi.h>
#endif

using namespace godot;

namespace crowdy_godot {

namespace {

// What the file starts with says how the rest is stored, so one written in plain text is never
// taken for an encrypted one.
constexpr std::string_view ENCRYPTED_PREFIX = "dpapi:";
constexpr std::string_view PLAIN_PREFIX = "plain:";

#ifdef _WIN32
// Both DPAPI calls take and answer a DATA_BLOB whose answer the caller frees.
template <typename Call>
std::optional<std::vector<uint8_t>> with_dpapi(const uint8_t *p_data, std::size_t p_size, Call p_call) {
	DATA_BLOB input{ static_cast<DWORD>(p_size), const_cast<BYTE *>(p_data) };
	DATA_BLOB output{};
	if (!p_call(&input, &output)) {
		return std::nullopt;
	}
	std::vector<uint8_t> result(output.pbData, output.pbData + output.cbData);
	SecureZeroMemory(output.pbData, output.cbData);
	LocalFree(output.pbData);
	return result;
}

std::optional<std::string> encode(const std::string &p_token) {
	const auto encrypted = with_dpapi(reinterpret_cast<const uint8_t *>(p_token.data()), p_token.size(),
			[](DATA_BLOB *p_input, DATA_BLOB *p_output) {
				return CryptProtectData(p_input, L"Crowdy Studio session", nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, p_output);
			});
	if (!encrypted) {
		return std::nullopt;
	}
	return std::string(ENCRYPTED_PREFIX) + crowdy::core::base64Encode(crowdy::Bytes(encrypted->data(), encrypted->size()));
}

std::string decode(std::string_view p_stored) {
	if (!p_stored.starts_with(ENCRYPTED_PREFIX)) {
		return {};
	}
	const auto encrypted = crowdy::core::base64Decode(p_stored.substr(ENCRYPTED_PREFIX.size()));
	if (!encrypted) {
		return {};
	}
	const auto token = with_dpapi(encrypted->data(), encrypted->size(), [](DATA_BLOB *p_input, DATA_BLOB *p_output) {
		return CryptUnprotectData(p_input, nullptr, nullptr, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, p_output);
	});
	return token ? std::string(token->begin(), token->end()) : std::string();
}
#else
std::optional<std::string> encode(const std::string &p_token) {
	return std::string(PLAIN_PREFIX) + p_token;
}

std::string decode(std::string_view p_stored) {
	return p_stored.starts_with(PLAIN_PREFIX) ? std::string(p_stored.substr(PLAIN_PREFIX.size())) : std::string();
}
#endif

} // namespace

SessionFileStore::SessionFileStore(const String &p_path) :
		path(p_path) {}

bool SessionFileStore::encrypts() {
#ifdef _WIN32
	return true;
#else
	return false;
#endif
}

std::string SessionFileStore::load() {
	if (!FileAccess::file_exists(path)) {
		return {};
	}
	return decode(to_std(FileAccess::get_file_as_string(path)));
}

void SessionFileStore::save(const std::string &p_token) {
	const std::optional<std::string> stored = encode(p_token);
	ERR_FAIL_COND_MSG(!stored, "The Crowdy Studio session could not be encrypted; it lasts until the editor closes.");

	DirAccess::make_dir_recursive_absolute(path.get_base_dir());
	const Ref<FileAccess> file = FileAccess::open(path, FileAccess::WRITE);
	ERR_FAIL_COND_MSG(file.is_null(), "The Crowdy Studio session could not be written to " + path + "; it lasts until the editor closes.");
#ifndef _WIN32
	// Before the token is in it.
	FileAccess::set_unix_permissions(path, FileAccess::UNIX_READ_OWNER | FileAccess::UNIX_WRITE_OWNER);
#endif
	file->store_string(to_godot(*stored));
}

void SessionFileStore::clear() {
	if (FileAccess::file_exists(path)) {
		DirAccess::remove_absolute(path);
	}
}

} // namespace crowdy_godot
