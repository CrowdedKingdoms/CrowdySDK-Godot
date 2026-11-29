#pragma once

#include <crowdy/core/bytes.hpp>
#include <crowdy/media/opus.hpp>
#include <crowdy/media/voice_frames.hpp>

#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace crowdy_godot {

// The codec side of proximity voice, without the network: Godot audio in, voice packets out, and
// the reverse. It follows CrowdyCPP's voice convention (crowdy/media/voice_frames.hpp): Opus at
// 48 kHz mono in 20 ms frames, each packet numbered by a VoicePacketizer, and every sender's
// packets put back in order by a VoiceJitterBuffer. Single-threaded: call it from the main thread.
class VoiceChat {
public:
	// The rate of the samples play() returns, and of what Opus encodes.
	static constexpr int SAMPLE_RATE = 48000;

	// One played frame of a sender's voice: SAMPLE_RATE stereo frames, both channels the same.
	struct Playout {
		std::string sender; // The sender's 32-byte actor uuid.
		godot::PackedVector2Array samples;
	};

	// Null when libopus refuses to create an encoder.
	static std::unique_ptr<VoiceChat> create();

	// Takes microphone samples (stereo, at p_mix_rate, any number) and returns the packets of
	// every 20 ms frame they complete.
	std::vector<std::vector<uint8_t>> capture(const godot::PackedVector2Array &p_samples, double p_mix_rate, int64_t p_now_ms);
	// Ends the talk spurt: the last packet, with what capture() still holds padded with silence.
	// Empty when no spurt is running.
	std::vector<uint8_t> end_talk(int64_t p_now_ms);

	// Buffers one received packet from p_sender (its 32-byte actor uuid).
	void receive(std::string_view p_sender, crowdy::Bytes p_packet, int64_t p_now_ms);
	// Every sender's frames due by p_now_ms, decoded; lost frames are concealed.
	std::vector<Playout> play(int64_t p_now_ms);
	// Drops a sender that left.
	void forget(std::string_view p_sender);

private:
	explicit VoiceChat(crowdy::media::OpusVoiceEncoder p_encoder);

	// Downmixes to mono and converts p_mix_rate to SAMPLE_RATE (linear), appending to pending.
	void resample(const godot::PackedVector2Array &p_samples, double p_mix_rate);
	std::vector<uint8_t> encode_frame(bool p_last);

	crowdy::media::OpusVoiceEncoder encoder;
	crowdy::media::VoicePacketizer packetizer;
	// Mono samples at SAMPLE_RATE not yet encoded, less than one frame between calls.
	std::vector<int16_t> pending;
	// Resampler state: where the next output sample falls, counted in input samples from the
	// start of the next capture() (-1 is the last sample of the previous one), and that sample.
	double resample_position = 0.0;
	float previous_sample = 0.0f;
	bool talking = false;
	// When the last spurt ended, so the next one moves the timestamp past the silence.
	std::optional<int64_t> silent_since_ms;

	crowdy::media::VoiceJitterBuffer jitter;
	std::unordered_map<std::string, crowdy::media::OpusVoiceDecoder> decoders;
};

} // namespace crowdy_godot
