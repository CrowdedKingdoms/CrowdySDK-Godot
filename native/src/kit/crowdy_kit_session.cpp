#include "kit/crowdy_kit_session.h"

#include "core/conversions.h"

#include <godot_cpp/core/class_db.hpp>

#include <utility>

using namespace godot;

namespace crowdy_godot {

using crowdy::kit::GameSessionHandle;
using crowdy::kit::KitCallback;

void CrowdyKitSession::attach(GameSessionHandle &p_handle) {
	handle = &p_handle;
	const KitCalls<CrowdyKitSession>::EventQueue events = calls.event_queue();
	// Read when the event is emitted: several changes in one poll emit the latest state each time.
	handle->state().subscribe([events]() {
		events([](CrowdyKitSession &p_self) {
			p_self.emit_signal("state_changed", p_self.get_state());
		});
	});
}

void CrowdyKitSession::detach() {
	// The kit's session goes with the kit, its listener and watch with it.
	handle = nullptr;
	calls.cancel_all("NOT_STARTED", "Crowdy.kit was stopped before the session answered.");
}

template <typename Call>
Ref<CrowdyRequest> CrowdyKitSession::send(Call p_call) {
	if (!handle) {
		return calls.fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before using a session.");
	}
	auto [request, done] = calls.begin();
	p_call(*handle, std::move(done));
	return request;
}

template <typename Call>
Ref<CrowdyRequest> CrowdyKitSession::send_with(const Dictionary &p_data, Call p_call) {
	crowdy::graphql::JVal data;
	String error;
	if (!to_jval(p_data, data, error)) {
		return calls.fail("INVALID_ARGUMENT", error);
	}
	return send([&data, &p_call](GameSessionHandle &p_handle, KitCallback p_done) {
		p_call(p_handle, data, std::move(p_done));
	});
}

Ref<CrowdyRequest> CrowdyKitSession::join() {
	return send([](GameSessionHandle &p_handle, KitCallback p_done) { p_handle.join(std::move(p_done)); });
}

Ref<CrowdyRequest> CrowdyKitSession::leave() {
	return send([](GameSessionHandle &p_handle, KitCallback p_done) { p_handle.leave(std::move(p_done)); });
}

Ref<CrowdyRequest> CrowdyKitSession::ready(bool p_ready) {
	return send([p_ready](GameSessionHandle &p_handle, KitCallback p_done) { p_handle.ready(p_ready, std::move(p_done)); });
}

Ref<CrowdyRequest> CrowdyKitSession::start_game() {
	return send([](GameSessionHandle &p_handle, KitCallback p_done) { p_handle.startGame(std::move(p_done)); });
}

Ref<CrowdyRequest> CrowdyKitSession::act(const Dictionary &p_action) {
	return send_with(p_action, [](GameSessionHandle &p_handle, const crowdy::graphql::JVal &p_data, KitCallback p_done) {
		p_handle.act(p_data, std::move(p_done));
	});
}

Ref<CrowdyRequest> CrowdyKitSession::configure(const Dictionary &p_config) {
	return send_with(p_config, [](GameSessionHandle &p_handle, const crowdy::graphql::JVal &p_data, KitCallback p_done) {
		p_handle.configure(p_data, std::move(p_done));
	});
}

Ref<CrowdyRequest> CrowdyKitSession::watch() {
	return send([](GameSessionHandle &p_handle, KitCallback p_done) { p_handle.watch(std::move(p_done)); });
}

void CrowdyKitSession::unwatch() {
	if (handle) {
		handle->unwatch();
	}
}

bool CrowdyKitSession::is_my_turn() const {
	return handle && handle->isMyTurn();
}

int64_t CrowdyKitSession::current_turn() const {
	return handle ? handle->currentTurn().value_or(0) : 0;
}

Dictionary CrowdyKitSession::get_state() const {
	return handle ? to_dictionary(handle->state().get()) : Dictionary();
}

void CrowdyKitSession::_bind_methods() {
	ClassDB::bind_method(D_METHOD("join"), &CrowdyKitSession::join);
	ClassDB::bind_method(D_METHOD("leave"), &CrowdyKitSession::leave);
	ClassDB::bind_method(D_METHOD("ready", "ready"), &CrowdyKitSession::ready, DEFVAL(true));
	ClassDB::bind_method(D_METHOD("start_game"), &CrowdyKitSession::start_game);
	ClassDB::bind_method(D_METHOD("act", "action"), &CrowdyKitSession::act);
	ClassDB::bind_method(D_METHOD("configure", "config"), &CrowdyKitSession::configure);
	ClassDB::bind_method(D_METHOD("watch"), &CrowdyKitSession::watch);
	ClassDB::bind_method(D_METHOD("unwatch"), &CrowdyKitSession::unwatch);
	ClassDB::bind_method(D_METHOD("is_my_turn"), &CrowdyKitSession::is_my_turn);
	ClassDB::bind_method(D_METHOD("current_turn"), &CrowdyKitSession::current_turn);
	ClassDB::bind_method(D_METHOD("get_state"), &CrowdyKitSession::get_state);
	ClassDB::bind_method(D_METHOD("get_key"), &CrowdyKitSession::get_key);

	ADD_SIGNAL(MethodInfo("state_changed", PropertyInfo(Variant::DICTIONARY, "state")));
}

} // namespace crowdy_godot
