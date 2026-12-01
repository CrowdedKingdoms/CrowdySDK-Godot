#pragma once

// Conversions between CrowdyCPP's types and Godot's, in one place so every class marshals
// the same way: text is UTF-8, binary payloads stay binary (PackedByteArray, never base64),
// actor ids are the 32-character strings the Replication API uses, hub data is plain
// Dictionary/Array/int/float/bool/String values, and errors are named with stable
// SCREAMING_SNAKE_CASE codes that GDScript can compare against.

#include <crowdy/core/bytes.hpp>
#include <crowdy/core/result.hpp>
#include <crowdy/core/uuid.hpp>
#include <crowdy/domains/exec.hpp>
#include <crowdy/graphql/json.hpp>
#include <crowdy/wire/codec.hpp>
#include <crowdy/wire/protocol.hpp>

#include <godot_cpp/classes/global_constants.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/variant.hpp>
#include <godot_cpp/variant/vector3i.hpp>

#include <string>
#include <string_view>

namespace crowdy_godot {

godot::String to_godot(std::string_view p_text);
std::string to_std(const godot::String &p_text);

godot::PackedByteArray to_packed_bytes(crowdy::Bytes p_bytes);
// The span is valid only while p_bytes is alive and unmodified.
crowdy::Bytes as_bytes(const godot::PackedByteArray &p_bytes);

// Godot's Vector3i is 32-bit; chunk coordinates beyond that range are not supported.
godot::Vector3i to_vector3i(const crowdy::wire::ChunkCoord &p_chunk);
crowdy::wire::ChunkCoord to_chunk(const godot::Vector3i &p_chunk);

godot::String to_actor_id(const crowdy::core::ActorUuid &p_uuid);
// Notifications carry the actor uuid as 32 bytes that are not null-terminated.
godot::String to_actor_id(const char *p_uuid);
bool parse_actor_id(const godot::String &p_actor_id, crowdy::core::ActorUuid &r_uuid);

// What a Game Kit hub answered (MessagePack read as Json) as a Godot value: objects become
// Dictionaries, arrays Arrays, and a null or absent value null. Json does not say whether a
// number was written as an integer or a float, so a whole number arrives as int (2.0 as 2) and
// any other number as float.
godot::Variant to_variant(const crowdy::graphql::Json &p_json);
// to_variant() of a hub object; an empty Dictionary for anything else (null before a first answer).
godot::Dictionary to_dictionary(const crowdy::graphql::Json &p_json);
// A Godot value as hub call arguments. Takes null, bool, int, float, String, StringName, Array
// and Dictionary with String or StringName keys, nested at most 64 deep; anything else returns
// false with r_error naming what was refused.
bool to_jval(const godot::Variant &p_value, crowdy::graphql::JVal &r_value, godot::String &r_error);

const char *error_code_of(crowdy::Errc p_code);
const char *error_code_of(crowdy::wire::ErrorCode p_code);
const char *error_code_of(crowdy::domains::ExecStatus p_status);

// For the synchronous send methods, which return godot::Error like Godot's own network peers.
godot::Error to_godot_error(crowdy::Errc p_code);

} // namespace crowdy_godot
