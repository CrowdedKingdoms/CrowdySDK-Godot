//! The `room` hub: one game, from lobby to result, keyed by the key the `rooms` directory made
//! for it. One deployment serves every game of the app: the hub keeps seats, turns, results and
//! hidden information, and the game's own client checks the moves (`docs/hubs.md`).
//!
//! - `room.rs`: who may join, read and act; turns; results.
//! - `hidden.rs`: piles, counters, dice and shuffles.
//! - this file: calls, timers, and telling everyone concerned what changed.
//!
//! Nothing private is ever published: the `room` topic carries only `changed` messages
//! (`what: "room"` or `"private"`) naming who should read again, with the `state` and
//! `private` calls, which answer each caller only what they may see.

mod hidden;
mod room;
mod secure_rng;

use std::collections::BTreeSet;

use ckx_sdk::kit::{self, Publisher, Receipts, codes};
use ckx_sdk::prelude::*;

use room::{Configure, GameResult, Invited, Options, Phase, Role, Room};
use secure_rng::SecureRng;

/// The topic of `changed` messages.
pub const TOPIC: &str = "room";
const WHAT_ROOM: &str = "room";
const WHAT_PRIVATE: &str = "private";
/// The timers: the lobby (or a finished game) sitting idle, a turn running out, and a retry
/// of a rating the rating hub did not take.
const IDLE: &str = "idle";
const TURN: &str = "turn";
const RECORD: &str = "record";
const RECORD_RETRY_MS: u64 = 30_000;

#[derive(Deserialize, Default)]
#[serde(default)]
struct CodeArgs {
    code: Option<String>,
}

#[derive(Deserialize)]
struct PlayerArgs {
    player: u64,
}

#[derive(Deserialize)]
struct InviteArgs {
    player: u64,
    role: Role,
}

#[derive(Deserialize)]
struct ReadyArgs {
    ready: bool,
}

#[derive(Serialize)]
struct RecordArgs<'a> {
    room: &'a str,
    players: &'a [u64],
    result: &'a GameResult,
}

#[derive(Serialize)]
struct DirectoryInvite<'a> {
    room: &'a str,
    player: u64,
    role: Role,
    from: u64,
}

#[derive(Serialize)]
struct DirectoryUninvite<'a> {
    room: &'a str,
    player: u64,
}

#[derive(Serialize)]
struct DirectoryClose<'a> {
    key: &'a str,
}

/// What a change is measured against: the room as it was before it.
struct Before {
    audience: BTreeSet<u64>,
    invited: Vec<Invited>,
    phase: Phase,
    waiting: Vec<u64>,
    moves: usize,
}

impl Before {
    fn of(room: &Room) -> Self {
        Before {
            audience: room.audience(),
            invited: room.invited.clone(),
            phase: room.phase,
            waiting: room.waiting.clone(),
            moves: room.moves.len(),
        }
    }

    /// Whether a new turn began, which restarts the turn clock: someone new waits to move, or
    /// the same player moves again. One of several players moving at once does not: the
    /// others keep the time they had.
    fn turn_began(&self, room: &Room) -> bool {
        let shrank = room.waiting.len() < self.waiting.len()
            && room.waiting.iter().all(|p| self.waiting.contains(p));
        let changed = room.waiting != self.waiting || room.moves.len() != self.moves;
        !room.waiting.is_empty() && changed && !shrank
    }
}

/// The hub: the room (none until the directory opens it), its random source, and what the
/// kit protocol keeps beside them.
#[derive(Serialize, Deserialize, Default, Debug)]
pub struct RoomHub {
    pub room: Option<Room>,
    rng: SecureRng,
    kit: Publisher,
    receipts: Receipts,
}

fn not_found() -> Error {
    kit::error(codes::NOT_FOUND, "no room has this key")
}

fn hub_only(call: &Call<'_>) -> Result<()> {
    match call.caller {
        Caller::Instance(_) => Ok(()),
        _ => Err(kit::error(
            codes::FORBIDDEN,
            format!("{} is for the app's other hubs", call.method),
        )),
    }
}

impl RoomHub {
    fn room(&self) -> Result<&Room> {
        self.room.as_ref().ok_or_else(not_found)
    }

    /// The directory opens the room, once.
    fn open(&mut self, ctx: &Ctx, call: &Call<'_>) -> Result<Vec<u8>> {
        hub_only(call)?;
        if self.room.is_some() {
            return Err(kit::error(codes::CONFLICT, "the room is already open"));
        }
        let options: Options = kit::args(call)?;
        let room = Room::open(&ctx.key, options)?;
        ctx.timer_after(IDLE, room.rules().lobby_idle_ms())?;
        let summary = encode(&room.summary());
        self.room = Some(room);
        ctx.persist_now();
        summary
    }

    /// Calls that change the room: run once per action id.
    fn act(&mut self, ctx: &Ctx, call: &Call<'_>) -> Result<Vec<u8>> {
        let rng = &mut self.rng;
        let room = self.room.as_mut().ok_or_else(not_found)?;
        let before = Before::of(room);
        let mut touched = BTreeSet::new();
        match call.method {
            "join" => room.join(
                call.player()?,
                kit::args_or_default::<CodeArgs>(call)?.code.as_deref(),
            )?,
            "spectate" => room.spectate(
                call.player()?,
                kit::args_or_default::<CodeArgs>(call)?.code.as_deref(),
            )?,
            "leave" => room.leave(call.player()?, ctx.now_ms())?,
            "invite" => {
                let args: InviteArgs = kit::args(call)?;
                room.invite(call.player()?, args.player, args.role)?;
            }
            "uninvite" => room.uninvite(call.player()?, kit::args::<PlayerArgs>(call)?.player)?,
            "kick" => room.kick(call.player()?, kit::args::<PlayerArgs>(call)?.player)?,
            "configure" => room.configure(call.player()?, kit::args::<Configure>(call)?)?,
            "ready" => room.set_ready(call.player()?, kit::args::<ReadyArgs>(call)?.ready)?,
            "start" => room.start(call.player()?, rng)?,
            "act" => touched = room.act(call.player()?, kit::args(call)?, rng, ctx.now_ms())?,
            "report" => room.report(call.player()?, kit::args(call)?)?,
            "resign" => room.resign(call.player()?, ctx.now_ms())?,
            "declined" => {
                hub_only(call)?;
                room.declined(kit::args::<PlayerArgs>(call)?.player);
            }
            other => return Err(Error::unknown_method(other)),
        }
        self.changed(ctx, before, &touched)?;
        encode(&true)
    }

    /// Tells everyone concerned what changed since `before`, and sets the timers to match.
    fn changed(&mut self, ctx: &Ctx, before: Before, touched: &BTreeSet<u64>) -> Result<()> {
        let room = self.room.as_mut().ok_or_else(not_found)?;
        // A room nobody is in closes, unless a game is on (it ends when its last player goes).
        if room.is_empty() && matches!(room.phase, Phase::Lobby | Phase::Finished) {
            room.phase = Phase::Closed;
        }
        let room = self.room.as_ref().ok_or_else(not_found)?;

        // Who to tell: everyone concerned before or after (a kicked player learns it too).
        let who: Vec<u64> = before.audience.union(&room.audience()).copied().collect();
        self.kit.changed(ctx, TOPIC, &who, WHAT_ROOM)?;
        self.kit.changed(
            ctx,
            TOPIC,
            &touched.iter().copied().collect::<Vec<_>>(),
            WHAT_PRIVATE,
        )?;

        // The directory: new and withdrawn invites, then the room's summary or its closing.
        let from = room.host.unwrap_or_default();
        for invite in room.invited.iter().filter(|i| !before.invited.contains(i)) {
            let args = DirectoryInvite {
                room: &room.key,
                player: invite.player,
                role: invite.role,
                from,
            };
            ctx.send("rooms", &room.directory, "invite", &encode(&args)?)?;
        }
        for gone in before
            .invited
            .iter()
            .filter(|b| !room.invited.iter().any(|i| i.player == b.player))
        {
            ctx.send(
                "rooms",
                &room.directory,
                "uninvite",
                &encode(&DirectoryUninvite {
                    room: &room.key,
                    player: gone.player,
                })?,
            )?;
        }
        if room.phase == Phase::Closed {
            ctx.send(
                "rooms",
                &room.directory,
                "close",
                &encode(&DirectoryClose { key: &room.key })?,
            )?;
        } else {
            ctx.send(
                "rooms",
                &room.directory,
                "update",
                &encode(&room.summary())?,
            )?;
        }

        // Timers: idle in the lobby or once finished; a clock on each new turn.
        match room.phase {
            Phase::Lobby | Phase::Finished => {
                ctx.timer_after(IDLE, room.rules().lobby_idle_ms())?
            }
            Phase::Playing | Phase::Closed => {
                ctx.cancel_timer(IDLE);
            }
        }
        match (room.phase, room.rules().turn_ms) {
            (Phase::Playing, Some(ms)) if before.turn_began(room) => ctx.timer_after(TURN, ms)?,
            (Phase::Playing, _) => {}
            _ => {
                ctx.cancel_timer(TURN);
            }
        }

        if before.phase == Phase::Playing && room.phase == Phase::Finished {
            self.record(ctx);
        }
        ctx.persist_now();
        Ok(())
    }

    /// Sends a ranked game's result to its rating pool; tries again later if it is not taken.
    fn record(&self, ctx: &Ctx) {
        let Some(room) = &self.room else { return };
        let Some((pool, players, result)) = room.rated() else {
            return;
        };
        let args = RecordArgs {
            room: &room.key,
            players,
            result,
        };
        if let Err(e) =
            ctx.call_typed::<_, ckx_sdk::serde_json::Value>("rating", pool, "record", &args)
        {
            ctx.log(
                Level::Warn,
                &format!(
                    "rating {pool} did not take room {}: {e}; trying again",
                    room.key
                ),
            );
            // A timer error is logged by the platform; the result stays to record.
            let _ = ctx.timer_after(RECORD, RECORD_RETRY_MS);
        }
    }
}

impl Hub for RoomHub {
    fn spawn(ctx: &Ctx, seed: &[u8]) -> Result<Self> {
        if seed.len() < 32 {
            ctx.log(Level::Warn, "the room type has no 32-byte secret seed: shuffles and dice can be predicted (see hubs/README.md)");
        }
        Ok(Self {
            rng: SecureRng::new(seed, &ctx.key, ctx.now_ms()),
            ..Self::default()
        })
    }

    fn load(_ctx: &Ctx, snapshot: &[u8], _from_version: u64) -> Result<Self> {
        decode(snapshot)
    }

    fn persist(&mut self, _ctx: &Ctx) -> Result<Vec<u8>> {
        encode(self)
    }

    fn handle(&mut self, ctx: &Ctx, call: Call<'_>) -> Result<Vec<u8>> {
        match call.method {
            "open" => self.open(ctx, &call),
            "state" => {
                let player = call.player()?;
                let room = self.room()?;
                let args: CodeArgs = kit::args_or_default(&call)?;
                if !room.may_read(player, args.code.as_deref()) {
                    return Err(kit::error(codes::FORBIDDEN, "this room is private"));
                }
                encode(&room.view(player))
            }
            "private" => encode(&self.room()?.private_view(call.player()?)),
            _ => Receipts::run(
                self,
                |h| &mut h.receipts,
                &call,
                ctx.now_ms(),
                |h| h.act(ctx, &call),
            ),
        }
    }

    fn on_timer(&mut self, ctx: &Ctx, timer: &str) -> Result<()> {
        let Some(room) = self.room.as_mut() else {
            return Ok(());
        };
        let before = Before::of(room);
        match timer {
            IDLE if matches!(room.phase, Phase::Lobby | Phase::Finished) => {
                room.phase = Phase::Closed
            }
            TURN => room.time_out(ctx.now_ms())?,
            RECORD => {
                self.record(ctx);
                return Ok(());
            }
            _ => return Ok(()),
        }
        self.changed(ctx, before, &BTreeSet::new())
    }
}

ckx_sdk::export_hub!(RoomHub);

#[cfg(test)]
mod tests {
    use super::*;
    use ckx_sdk::kit::{Changed, Message, MessageKind, error_code};
    use ckx_sdk::serde_json::{Value, json};
    use ckx_sdk::testing::TestHub;

    /// A room opened by the directory, with player 1 as host, answering hub calls with true.
    fn opened(visibility: &str, config: Value) -> TestHub<RoomHub> {
        let mut hub = TestHub::<RoomHub>::spawn_with("room", "k1", &[3; 32]).unwrap();
        hub.answer_calls("*", |_| Ok(encode(&true).unwrap()));
        let options = json!({"game": "cards", "visibility": visibility, "host": 1, "code": "ABC234", "directory": "main",
            "ranked": "cards:ranked", "config": config});
        let _: Value = hub
            .call_typed(Caller::Instance(9), "open", &options)
            .unwrap();
        hub
    }

    fn call(
        hub: &mut TestHub<RoomHub>,
        player: u64,
        method: &str,
        args: Value,
    ) -> std::result::Result<Value, String> {
        hub.call_typed(Caller::Player(player), method, &args)
            .map_err(|e| error_code(&e.message).map_or(e.message.clone(), |c| c.0.to_string()))
    }

    fn start_duel(hub: &mut TestHub<RoomHub>) {
        call(hub, 2, "join", json!({})).unwrap();
        for p in [1, 2] {
            call(hub, p, "ready", json!({"ready": true})).unwrap();
        }
        call(hub, 1, "start", json!({})).unwrap();
    }

    #[test]
    fn only_the_directory_opens_a_room_and_only_once() {
        let mut hub = opened("public", json!({}));
        let again = hub.call_typed::<_, Value>(Caller::Instance(9), "open", &json!({}));
        assert_eq!(
            error_code(&again.unwrap_err().message).map(|c| c.0),
            Some(codes::CONFLICT)
        );
        // The test platform runs one hub per thread at a time.
        drop(hub);
        let mut fresh = TestHub::<RoomHub>::spawn("room", "k2").unwrap();
        assert_eq!(
            call(&mut fresh, 1, "open", json!({})),
            Err(codes::FORBIDDEN.to_string())
        );
        assert_eq!(
            call(&mut fresh, 1, "state", json!({})),
            Err(codes::NOT_FOUND.to_string())
        );
    }

    #[test]
    fn a_private_room_is_read_only_by_those_let_in() {
        let mut hub = opened("private", json!({}));
        assert_eq!(
            call(&mut hub, 5, "state", json!({})),
            Err(codes::FORBIDDEN.to_string())
        );
        let state = call(&mut hub, 5, "state", json!({"code": "abc234"})).unwrap();
        assert_eq!(state["code"], Value::Null, "not a member yet");
        let state = call(&mut hub, 1, "state", json!({})).unwrap();
        assert_eq!(state["code"], json!("ABC234"));
    }

    #[test]
    fn hidden_cards_reach_only_their_owner_and_moves_run_once() {
        let mut hub = opened(
            "public",
            json!({"piles": {
            "deck": {"visibility": "secret", "items": ["a", "b", "c", "d"]},
            "hand": {"visibility": "owner", "per_player": true}}}),
        );
        start_duel(&mut hub);
        let draw = json!({"move": "draw", "action_id": "m1", "ops": [{"op": "move", "from": "deck", "to": "hand", "count": 2}]});
        call(&mut hub, 1, "act", draw.clone()).unwrap();
        call(&mut hub, 1, "act", draw).unwrap();
        let mine = call(&mut hub, 1, "private", json!({})).unwrap();
        assert_eq!(
            mine["piles"]["hand:1"].as_array().unwrap().len(),
            2,
            "drawn once"
        );
        let theirs = call(&mut hub, 2, "private", json!({})).unwrap();
        assert_eq!(theirs["piles"]["hand:2"], json!([]));
        let state = call(&mut hub, 2, "state", json!({})).unwrap();
        assert_eq!(state["state"]["pile_sizes"]["deck"], json!(2));
        assert_eq!(state["turn"], json!(2));
        // Nothing hidden is published: the topic carries only `changed` messages.
        for (topic, body) in hub.published() {
            let message: Message<Changed> = decode(&body).unwrap();
            assert_eq!(
                (topic.as_str(), message.header.kind),
                (TOPIC, MessageKind::Changed)
            );
        }
    }

    #[test]
    fn a_ranked_result_goes_to_the_rating_pool() {
        let mut hub = opened("public", json!({}));
        start_duel(&mut hub);
        let before = hub.calls().len();
        call(&mut hub, 1, "resign", json!({})).unwrap();
        assert_eq!(hub.calls().len(), before + 1, "rating.record");
        let state = call(&mut hub, 1, "state", json!({})).unwrap();
        assert_eq!(
            (state["phase"].clone(), state["result"].clone()),
            (json!("finished"), json!({"winner": 2}))
        );
    }

    #[test]
    fn a_turn_that_runs_out_resigns_the_player() {
        let mut hub = opened("public", json!({"turn_ms": 5_000}));
        start_duel(&mut hub);
        hub.advance(5_000).unwrap();
        let state = call(&mut hub, 2, "state", json!({})).unwrap();
        assert_eq!(state["result"], json!({"winner": 2}));
    }

    #[test]
    fn a_round_of_simultaneous_moves_has_one_clock() {
        let mut hub = opened("public", json!({"turn_ms": 5_000}));
        start_duel(&mut hub);
        // Player 1 opens a round both play at once: the clock starts.
        call(
            &mut hub,
            1,
            "act",
            json!({"move": "deal", "next": [1, 2], "action_id": "m1"}),
        )
        .unwrap();
        hub.advance(3_000).unwrap();
        // Player 2 moves; player 1 still has only the 2 seconds left of the round.
        call(
            &mut hub,
            2,
            "act",
            json!({"move": "bid", "action_id": "m2"}),
        )
        .unwrap();
        let state = call(&mut hub, 1, "state", json!({})).unwrap();
        assert_eq!(state["waiting"], json!([1]));
        hub.advance(2_000).unwrap();
        let state = call(&mut hub, 2, "state", json!({})).unwrap();
        assert_eq!(state["result"], json!({"winner": 2}));
    }

    #[test]
    fn an_idle_lobby_closes() {
        let mut hub = opened("public", json!({"lobby_idle_ms": 60_000}));
        hub.advance(60_000).unwrap();
        let state = call(&mut hub, 1, "state", json!({})).unwrap();
        assert_eq!(state["phase"], json!("closed"));
        assert_eq!(
            call(&mut hub, 2, "join", json!({})),
            Err(codes::FINISHED.to_string())
        );
    }
}
