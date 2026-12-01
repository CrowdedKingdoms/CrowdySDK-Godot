#include "kit/crowdy_leaderboard.h"

#include "core/conversions.h"

#include <godot_cpp/core/class_db.hpp>

#include <utility>

using namespace godot;

namespace crowdy_godot {

void CrowdyLeaderboard::attach(crowdy::kit::LeaderboardHandle &p_board) {
	board = &p_board;
	const KitCalls<CrowdyLeaderboard>::EventQueue events = calls.event_queue();
	board->view().subscribe([events]() {
		events([](CrowdyLeaderboard &p_self) {
			p_self.emit_signal("board_changed", p_self.get_board());
		});
	});
}

void CrowdyLeaderboard::detach() {
	// The kit's board goes with the kit, its subscription and watch with it.
	board = nullptr;
	calls.cancel_all("NOT_STARTED", "Crowdy.kit was stopped before the leaderboard answered.");
}

template <typename Call>
Ref<CrowdyRequest> CrowdyLeaderboard::send(Call p_call) {
	if (!board) {
		return calls.fail("NOT_STARTED", "Start Crowdy.kit (Crowdy.start_session() does) before reading a leaderboard.");
	}
	auto [request, done] = calls.begin();
	p_call(*board, std::move(done));
	return request;
}

Ref<CrowdyRequest> CrowdyLeaderboard::top(int64_t p_limit, int64_t p_offset) {
	if (p_limit < 0 || p_offset < 0) {
		return calls.fail("INVALID_ARGUMENT", "top() takes a limit and an offset of 0 or more (a limit of 0 is the board's top size).");
	}
	crowdy::kit::LeaderboardPage page;
	if (p_limit > 0) {
		page.limit = p_limit;
	}
	page.offset = p_offset;
	return send([&page](crowdy::kit::LeaderboardHandle &p_board, crowdy::kit::KitCallback p_done) { p_board.top(std::move(p_done), page); });
}

Ref<CrowdyRequest> CrowdyLeaderboard::around(int64_t p_radius, int64_t p_player) {
	if (p_radius < 0 || p_player < 0) {
		return calls.fail("INVALID_ARGUMENT", "around() takes a radius of 0 or more, and a player id (0 for the player's own place).");
	}
	crowdy::kit::LeaderboardAround request;
	request.radius = p_radius;
	if (p_player > 0) {
		request.player = p_player;
	}
	return send([&request](crowdy::kit::LeaderboardHandle &p_board, crowdy::kit::KitCallback p_done) { p_board.around(std::move(p_done), request); });
}

Ref<CrowdyRequest> CrowdyLeaderboard::me() {
	return send([](crowdy::kit::LeaderboardHandle &p_board, crowdy::kit::KitCallback p_done) { p_board.me(std::move(p_done)); });
}

Ref<CrowdyRequest> CrowdyLeaderboard::season() {
	return send([](crowdy::kit::LeaderboardHandle &p_board, crowdy::kit::KitCallback p_done) { p_board.season(std::move(p_done)); });
}

Ref<CrowdyRequest> CrowdyLeaderboard::watch() {
	return send([](crowdy::kit::LeaderboardHandle &p_board, crowdy::kit::KitCallback p_done) { p_board.watch(std::move(p_done)); });
}

void CrowdyLeaderboard::unwatch() {
	if (board) {
		board->unwatch();
	}
}

Dictionary CrowdyLeaderboard::get_board() const {
	return board ? to_dictionary(board->view().get()) : Dictionary();
}

void CrowdyLeaderboard::_bind_methods() {
	ClassDB::bind_method(D_METHOD("top", "limit", "offset"), &CrowdyLeaderboard::top, DEFVAL(0), DEFVAL(0));
	ClassDB::bind_method(D_METHOD("around", "radius", "player"), &CrowdyLeaderboard::around, DEFVAL(5), DEFVAL(0));
	ClassDB::bind_method(D_METHOD("me"), &CrowdyLeaderboard::me);
	ClassDB::bind_method(D_METHOD("season"), &CrowdyLeaderboard::season);
	ClassDB::bind_method(D_METHOD("watch"), &CrowdyLeaderboard::watch);
	ClassDB::bind_method(D_METHOD("unwatch"), &CrowdyLeaderboard::unwatch);
	ClassDB::bind_method(D_METHOD("get_board"), &CrowdyLeaderboard::get_board);
	ClassDB::bind_method(D_METHOD("get_name"), &CrowdyLeaderboard::get_name);

	ADD_SIGNAL(MethodInfo("board_changed", PropertyInfo(Variant::DICTIONARY, "board")));
}

} // namespace crowdy_godot
