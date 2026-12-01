#include "core/conversions.h"

#include <godot_cpp/variant/array.hpp>

#include <cstring>
#include <optional>

using namespace godot;

namespace crowdy_godot {

namespace {

// As deep as CrowdyCPP's MessagePack reader goes; it also stops a Dictionary that contains
// itself.
constexpr int MAX_JVAL_DEPTH = 64;

bool to_jval_at(const Variant &p_value, int p_depth, crowdy::graphql::JVal &r_value, String &r_error) {
	if (p_depth > MAX_JVAL_DEPTH) {
		r_error = vformat("Hub data is nested more than %d deep.", MAX_JVAL_DEPTH);
		return false;
	}
	switch (p_value.get_type()) {
		case Variant::NIL:
			r_value = nullptr;
			return true;
		case Variant::BOOL:
			r_value = bool(p_value);
			return true;
		case Variant::INT:
			r_value = int64_t(p_value);
			return true;
		case Variant::FLOAT:
			r_value = double(p_value);
			return true;
		case Variant::STRING:
		case Variant::STRING_NAME:
			r_value = to_std(p_value);
			return true;
		case Variant::ARRAY: {
			const Array array = p_value;
			crowdy::graphql::JArray items;
			items.reserve(static_cast<size_t>(array.size()));
			for (int64_t i = 0; i < array.size(); i++) {
				crowdy::graphql::JVal item;
				if (!to_jval_at(array[i], p_depth + 1, item, r_error)) {
					return false;
				}
				items.push_back(std::move(item));
			}
			r_value = std::move(items);
			return true;
		}
		case Variant::DICTIONARY: {
			const Dictionary dictionary = p_value;
			const Array keys = dictionary.keys();
			crowdy::graphql::JObject fields;
			for (int64_t i = 0; i < keys.size(); i++) {
				const Variant key = keys[i];
				if (key.get_type() != Variant::STRING && key.get_type() != Variant::STRING_NAME) {
					r_error = vformat("Hub data keys must be Strings, not %s.", Variant::get_type_name(key.get_type()));
					return false;
				}
				crowdy::graphql::JVal field;
				if (!to_jval_at(dictionary[key], p_depth + 1, field, r_error)) {
					return false;
				}
				fields.insert_or_assign(to_std(key), std::move(field));
			}
			r_value = std::move(fields);
			return true;
		}
		default:
			r_error = vformat("Hub data cannot hold a %s.", Variant::get_type_name(p_value.get_type()));
			return false;
	}
}

} // namespace

String to_godot(std::string_view p_text) {
	return String::utf8(p_text.data(), static_cast<int64_t>(p_text.size()));
}

std::string to_std(const String &p_text) {
	const CharString utf8 = p_text.utf8();
	return std::string(utf8.get_data(), static_cast<size_t>(utf8.length()));
}

PackedByteArray to_packed_bytes(crowdy::Bytes p_bytes) {
	PackedByteArray packed;
	packed.resize(static_cast<int64_t>(p_bytes.size()));
	if (!p_bytes.empty()) {
		std::memcpy(packed.ptrw(), p_bytes.data(), p_bytes.size());
	}
	return packed;
}

crowdy::Bytes as_bytes(const PackedByteArray &p_bytes) {
	return crowdy::Bytes(p_bytes.ptr(), static_cast<size_t>(p_bytes.size()));
}

Vector3i to_vector3i(const crowdy::wire::ChunkCoord &p_chunk) {
	return Vector3i(static_cast<int32_t>(p_chunk.x), static_cast<int32_t>(p_chunk.y), static_cast<int32_t>(p_chunk.z));
}

crowdy::wire::ChunkCoord to_chunk(const Vector3i &p_chunk) {
	return crowdy::wire::ChunkCoord{ p_chunk.x, p_chunk.y, p_chunk.z };
}

String to_actor_id(const crowdy::core::ActorUuid &p_uuid) {
	return to_godot(std::string_view(p_uuid.data(), p_uuid.size()));
}

String to_actor_id(const char *p_uuid) {
	return to_godot(std::string_view(p_uuid, crowdy::wire::kUuidSize));
}

bool parse_actor_id(const String &p_actor_id, crowdy::core::ActorUuid &r_uuid) {
	return crowdy::core::actorUuidFromString(to_std(p_actor_id), r_uuid);
}

Variant to_variant(const crowdy::graphql::Json &p_json) {
	if (!p_json.ok() || p_json.isNull()) {
		return Variant();
	}
	if (p_json.isBool()) {
		return p_json.asBool();
	}
	if (p_json.isNumber()) {
		// tryAsBigInt() reads integers and whole floats, and refuses fractions and out-of-range
		// values, which stay float.
		const std::optional<int64_t> integer = p_json.tryAsBigInt();
		return integer ? Variant(*integer) : Variant(p_json.asDouble());
	}
	if (p_json.isString()) {
		return to_godot(p_json.asStringView());
	}
	if (p_json.isArray()) {
		Array array;
		p_json.forEach([&array](const crowdy::graphql::Json &p_item) {
			array.push_back(to_variant(p_item));
		});
		return array;
	}
	Dictionary dictionary;
	p_json.forEachMember([&dictionary](std::string_view p_key, const crowdy::graphql::Json &p_value) {
		dictionary[to_godot(p_key)] = to_variant(p_value);
	});
	return dictionary;
}

Dictionary to_dictionary(const crowdy::graphql::Json &p_json) {
	return p_json.isObject() ? Dictionary(to_variant(p_json)) : Dictionary();
}

bool to_jval(const Variant &p_value, crowdy::graphql::JVal &r_value, String &r_error) {
	return to_jval_at(p_value, 0, r_value, r_error);
}

const char *error_code_of(crowdy::Errc p_code) {
	switch (p_code) {
		case crowdy::Errc::Ok:
			return "OK";
		case crowdy::Errc::InvalidArgument:
			return "INVALID_ARGUMENT";
		case crowdy::Errc::BufferTooSmall:
			return "BUFFER_TOO_SMALL";
		case crowdy::Errc::Malformed:
			return "MALFORMED";
		case crowdy::Errc::HmacMismatch:
			return "HMAC_MISMATCH";
		case crowdy::Errc::NotConnected:
			return "NOT_CONNECTED";
		case crowdy::Errc::SocketError:
			return "SOCKET_ERROR";
		case crowdy::Errc::Timeout:
			return "TIMEOUT";
		case crowdy::Errc::TokenExpired:
			return "TOKEN_EXPIRED";
		case crowdy::Errc::Rejected:
			return "REJECTED";
		case crowdy::Errc::Closed:
			return "CLOSED";
		case crowdy::Errc::CryptoUnavailable:
			return "CRYPTO_UNAVAILABLE";
		case crowdy::Errc::WouldBlock:
			return "WOULD_BLOCK";
		case crowdy::Errc::Cancelled:
			return "CANCELLED";
		case crowdy::Errc::ResponseTooLarge:
			return "RESPONSE_TOO_LARGE";
	}
	return "UNKNOWN_ERROR";
}

const char *error_code_of(crowdy::wire::ErrorCode p_code) {
	using crowdy::wire::ErrorCode;
	switch (p_code) {
		case ErrorCode::NoError:
			return "OK";
		case ErrorCode::UnknownError:
			return "UNKNOWN_ERROR";
		case ErrorCode::InvalidToken:
			return "INVALID_TOKEN";
		case ErrorCode::AppNotFound:
			return "APP_NOT_FOUND";
		case ErrorCode::Unauthorized:
			return "UNAUTHORIZED";
		case ErrorCode::GameTokenWrongSize:
			return "GAME_TOKEN_WRONG_SIZE";
		case ErrorCode::InvalidRequest:
			return "INVALID_REQUEST";
		case ErrorCode::InvalidAppId:
			return "INVALID_APP_ID";
		case ErrorCode::UserNotAuthenticated:
			return "USER_NOT_AUTHENTICATED";
		case ErrorCode::TokenExpired:
			return "TOKEN_EXPIRED";
		case ErrorCode::AppPaused:
			return "APP_PAUSED";
	}
	// A code added by a newer replication server.
	return "UNKNOWN_ERROR";
}

const char *error_code_of(crowdy::domains::ExecStatus p_status) {
	using crowdy::domains::ExecStatus;
	switch (p_status) {
		case ExecStatus::Ok:
			return "OK";
		case ExecStatus::AppError:
			return "APP_ERROR";
		case ExecStatus::Busy:
			return "BUSY";
		case ExecStatus::Moved:
			return "MOVED";
		case ExecStatus::NotFound:
			return "NOT_FOUND";
		case ExecStatus::DeadlineExceeded:
			return "TIMEOUT";
		case ExecStatus::Denied:
			return "DENIED";
		case ExecStatus::RateLimited:
			return "RATE_LIMITED";
		case ExecStatus::Unavailable:
			return "UNAVAILABLE";
		case ExecStatus::Internal:
			return "INTERNAL";
		case ExecStatus::Trapped:
			return "TRAPPED";
		case ExecStatus::BadRequest:
			return "BAD_REQUEST";
		case ExecStatus::AppPaused:
			return "APP_PAUSED";
		case ExecStatus::AppDisabled:
			return "APP_DISABLED";
		case ExecStatus::TypeDisabled:
			return "TYPE_DISABLED";
		case ExecStatus::Unknown:
			break;
	}
	return "UNKNOWN_ERROR";
}

Error to_godot_error(crowdy::Errc p_code) {
	switch (p_code) {
		case crowdy::Errc::Ok:
			return OK;
		case crowdy::Errc::InvalidArgument:
		case crowdy::Errc::BufferTooSmall:
		case crowdy::Errc::Malformed:
			return ERR_INVALID_PARAMETER;
		case crowdy::Errc::WouldBlock:
			return ERR_BUSY;
		case crowdy::Errc::NotConnected:
		case crowdy::Errc::Closed:
		case crowdy::Errc::SocketError:
			return ERR_CONNECTION_ERROR;
		case crowdy::Errc::Timeout:
			return ERR_TIMEOUT;
		case crowdy::Errc::TokenExpired:
			return ERR_UNAUTHORIZED;
		case crowdy::Errc::CryptoUnavailable:
			return ERR_UNAVAILABLE;
		case crowdy::Errc::HmacMismatch:
		case crowdy::Errc::ResponseTooLarge:
			return ERR_INVALID_DATA;
		case crowdy::Errc::Rejected:
		case crowdy::Errc::Cancelled:
			return FAILED;
	}
	return FAILED;
}

} // namespace crowdy_godot
