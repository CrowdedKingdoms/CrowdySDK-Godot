#include "media/voice_chat.h"

#include <algorithm>
#include <cmath>
#include <utility>

using namespace godot;

namespace crowdy_godot {

namespace {

constexpr uint8_t FRAME_MS = 20;

int16_t to_pcm16(float p_sample) {
	return static_cast<int16_t>(std::lround(std::clamp(p_sample, -1.0f, 1.0f) * 32767.0f));
}

PackedVector2Array to_stereo(const std::vector<int16_t> &p_pcm) {
	PackedVector2Array samples;
	samples.resize(static_cast<int64_t>(p_pcm.size()));
	Vector2 *write = samples.ptrw();
	for (size_t i = 0; i < p_pcm.size(); i++) {
		const float sample = p_pcm[i] / 32768.0f;
		write[i] = Vector2(sample, sample);
	}
	return samples;
}

} // namespace

std::unique_ptr<VoiceChat> VoiceChat::create() {
	crowdy::media::OpusVoiceEncoderOptions options;
	options.frameMs = FRAME_MS;
	crowdy::Result<crowdy::media::OpusVoiceEncoder> encoder = crowdy::media::OpusVoiceEncoder::create(options);
	if (!encoder.ok()) {
		return nullptr;
	}
	return std::unique_ptr<VoiceChat>(new VoiceChat(std::move(encoder.value())));
}

VoiceChat::VoiceChat(crowdy::media::OpusVoiceEncoder p_encoder) :
		encoder(std::move(p_encoder)),
		packetizer({ static_cast<uint8_t>(crowdy::media::VoiceCodec::Opus), FRAME_MS }) {}

std::vector<std::vector<uint8_t>> VoiceChat::capture(const PackedVector2Array &p_samples, double p_mix_rate, int64_t p_now_ms) {
	if (!talking) {
		talking = true;
		// The convention's timestamps keep counting through the frames not sent.
		if (silent_since_ms) {
			packetizer.skip(static_cast<uint32_t>((p_now_ms - *silent_since_ms) / FRAME_MS));
		}
		resample_position = 0.0;
		previous_sample = 0.0f;
	}
	resample(p_samples, p_mix_rate);

	std::vector<std::vector<uint8_t>> packets;
	while (pending.size() >= encoder.frameSamples()) {
		std::vector<uint8_t> packet = encode_frame(false);
		if (!packet.empty()) {
			packets.push_back(std::move(packet));
		}
	}
	return packets;
}

std::vector<uint8_t> VoiceChat::end_talk(int64_t p_now_ms) {
	if (!talking) {
		return {};
	}
	talking = false;
	silent_since_ms = p_now_ms;
	pending.resize(encoder.frameSamples(), 0);
	return encode_frame(true);
}

void VoiceChat::resample(const PackedVector2Array &p_samples, double p_mix_rate) {
	const int64_t count = p_samples.size();
	if (count == 0 || p_mix_rate <= 0.0) {
		return;
	}
	const Vector2 *read = p_samples.ptr();
	const auto mono = [read](int64_t p_index) {
		return (read[p_index].x + read[p_index].y) * 0.5f;
	};
	const double step = p_mix_rate / SAMPLE_RATE;
	// Each output sample lies between input samples i and i + 1; i = -1 is the previous call's last.
	while (resample_position < double(count - 1)) {
		const int64_t i = static_cast<int64_t>(std::floor(resample_position));
		const float from = i < 0 ? previous_sample : mono(i);
		const float to = mono(i + 1);
		const float weight = static_cast<float>(resample_position - double(i));
		pending.push_back(to_pcm16(from + (to - from) * weight));
		resample_position += step;
	}
	resample_position -= double(count);
	previous_sample = mono(count - 1);
}

std::vector<uint8_t> VoiceChat::encode_frame(bool p_last) {
	const size_t frame_samples = encoder.frameSamples();
	crowdy::Result<std::vector<uint8_t>> frame = encoder.encode(std::span<const int16_t>(pending.data(), frame_samples));
	pending.erase(pending.begin(), pending.begin() + static_cast<std::ptrdiff_t>(frame_samples));
	if (!frame.ok()) {
		packetizer.skip();
		return {};
	}
	return packetizer.packetize(frame.value(), p_last);
}

void VoiceChat::receive(std::string_view p_sender, crowdy::Bytes p_packet, int64_t p_now_ms) {
	jitter.push(p_sender, p_packet, p_now_ms);
}

std::vector<VoiceChat::Playout> VoiceChat::play(int64_t p_now_ms) {
	std::vector<Playout> played;
	for (crowdy::media::VoicePlayout &slot : jitter.poll(p_now_ms)) {
		if (slot.codec != static_cast<uint8_t>(crowdy::media::VoiceCodec::Opus)) {
			continue; // Another app's format: nothing here decodes it.
		}
		auto decoder = decoders.find(slot.key);
		if (decoder == decoders.end()) {
			crowdy::Result<crowdy::media::OpusVoiceDecoder> created = crowdy::media::OpusVoiceDecoder::create();
			if (!created.ok()) {
				continue;
			}
			decoder = decoders.emplace(slot.key, std::move(created.value())).first;
		}
		crowdy::Result<std::vector<int16_t>> pcm = slot.gap ? decoder->second.conceal(slot.frameMs) : decoder->second.decode(slot.frame);
		if (pcm.ok()) {
			played.push_back({ std::move(slot.key), to_stereo(pcm.value()) });
		}
	}
	return played;
}

void VoiceChat::forget(std::string_view p_sender) {
	jitter.forget(p_sender);
	decoders.erase(std::string(p_sender));
}

} // namespace crowdy_godot
