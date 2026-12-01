//! The `ranked` hub: a matchmaking queue for rated games. Its key is the rating pool it
//! matches for, `<game>:<queue>` (`chess:ranked`), so every game and queue of the app has its
//! own, with its own settings (`settings.rs`).
//!
//! It speaks the starter `matchmaker`'s protocol, so the SDK's `CrowdyMatchQueue` drives it,
//! with three differences (`docs/hubs.md`):
//! 1. `join` ignores the rating the client sends: it asks the `rating` hub of the same pool.
//! 2. A proposed match shows every player's rating.
//! 3. Once everyone accepts, it asks the `rooms` directory for a ranked room reserved for
//!    those players, and the match's key (`session`) is that room's.
//!
//! - `queue.rs`: the rules: tickets, parties, proposals, the matching window.
//! - this file: calls, the timer that matches, and the calls to `rating` and `rooms`.
//!
//! Calls (all from players): `join { party?, leader? }`, `leave`, `accept`, `decline`,
//! `status`, and the kit's `snapshot { topic: "queue" }`.

mod queue;
mod settings;

use ckx_sdk::kit::{self, Publisher, Receipts, codes};
use ckx_sdk::prelude::*;

use queue::{Counts, Queue, Ratings, Ready};
use settings::Settings;

/// The topic that carries the queue's counts.
pub const TOPIC: &str = "queue";
/// The timer that expires and matches, and how often it runs while anyone is in the queue.
const TICK: &str = "tick";
const TICK_MS: u64 = 1000;

/// `join`'s arguments. The client also sends a `rating`, which this hub ignores.
#[derive(Deserialize, Default)]
#[serde(default)]
struct JoinArgs {
    /// The other members, when the caller leads a party.
    party: Vec<u64>,
    /// The party's leader, when the caller confirms a party.
    leader: Option<u64>,
}

#[derive(Serialize)]
struct RatingsArgs<'a> {
    players: &'a [u64],
}

#[derive(Serialize)]
struct CreateRanked<'a> {
    game: &'a str,
    pool: &'a str,
    players: &'a [u64],
}

#[derive(Deserialize)]
struct Created {
    key: String,
}

/// The hub: the queue, and what the kit protocol keeps beside it.
#[derive(Serialize, Deserialize, Default, Debug)]
pub struct RankedHub {
    pub queue: Queue,
    /// The counts last published, so the topic only carries changes.
    published: Option<Counts>,
    kit: Publisher,
    receipts: Receipts,
}

/// The game in the pool's name: `chess` of `chess:ranked`.
fn game_of(pool: &str) -> Result<&str> {
    match pool.split_once(':') {
        Some((game, queue)) if !game.is_empty() && !queue.is_empty() => Ok(game),
        _ => Err(kit::error(
            codes::BAD_REQUEST,
            format!("a ranked queue is keyed by its rating pool, <game>:<queue>, not {pool:?}"),
        )),
    }
}

impl RankedHub {
    /// The players' ratings in this queue's pool, from the rating hub.
    fn ratings(ctx: &Ctx, players: &[u64]) -> Result<Ratings> {
        ctx.call_typed("rating", &ctx.key, "ratings", &RatingsArgs { players })
            .map_err(|e| {
                kit::error(
                    codes::UNAVAILABLE,
                    format!("the rating hub did not answer: {e}"),
                )
            })
    }

    /// Calls that change the queue: run once per action id.
    fn act(&mut self, ctx: &Ctx, settings: &Settings, call: &Call<'_>) -> Result<Vec<u8>> {
        let player = call.player()?;
        let now = ctx.now_ms();
        match call.method {
            "join" => {
                game_of(&ctx.key)?;
                let args: JoinArgs = kit::args_or_default(call)?;
                match args.leader {
                    Some(leader) => self.queue.confirm(player, leader, now)?,
                    None if args.party.is_empty() => {
                        let ratings = Self::ratings(ctx, &[player])?;
                        let rating = ratings.get(&player).copied().ok_or_else(|| {
                            kit::error(codes::UNAVAILABLE, "the rating hub gave no rating")
                        })?;
                        self.queue.join(player, rating, now)?;
                    }
                    None => {
                        let members: Vec<u64> = std::iter::once(player).chain(args.party).collect();
                        let ratings = Self::ratings(ctx, &members)?;
                        self.queue.form_party(settings, members, ratings, now)?;
                    }
                }
            }
            "leave" => self.queue.leave(player),
            "decline" => self.queue.decline(player)?,
            "accept" => {
                if let Some(ready) = self.queue.accept(player)? {
                    self.open_room(ctx, settings, ready)?;
                }
            }
            other => return Err(Error::unknown_method(other)),
        }
        self.after_change(ctx)?;
        encode(&self.queue.place(settings, player, now))
    }

    /// Asks the directory for the match's room. If it cannot make one, the players go back
    /// to the queue with their place in line, and the last to accept is told why.
    fn open_room(&mut self, ctx: &Ctx, settings: &Settings, ready: Ready) -> Result<()> {
        let args = CreateRanked {
            game: game_of(&ctx.key)?,
            pool: &ctx.key,
            players: &ready.players,
        };
        let made: Result<Created> =
            ctx.call_typed("rooms", settings.directory, "create_ranked", &args);
        match made {
            Ok(created) => {
                self.queue
                    .matched(ready.proposal, &created.key, ctx.now_ms());
                Ok(())
            }
            Err(e) => {
                ctx.log(
                    Level::Warn,
                    &format!("rooms {} made no room for a match: {e}", settings.directory),
                );
                self.queue.requeue(ready.proposal);
                self.after_change(ctx)?;
                Err(kit::error(
                    codes::UNAVAILABLE,
                    "the match's room could not be made; everyone is back in the queue",
                ))
            }
        }
    }

    /// Publishes the counts if they changed, keeps the timer running only while it has
    /// something to do, and saves.
    fn after_change(&mut self, ctx: &Ctx) -> Result<()> {
        let counts = self.queue.counts();
        if self.published != Some(counts) {
            self.kit.snapshot(ctx, TOPIC, &counts)?;
            self.published = Some(counts);
        }
        if self.queue.is_empty() {
            ctx.cancel_timer(TICK);
        } else if !ctx.timers().iter().any(|(name, _)| name == TICK) {
            ctx.timer_every(TICK, TICK_MS)?;
        }
        ctx.persist_now();
        Ok(())
    }
}

impl Hub for RankedHub {
    fn spawn(_ctx: &Ctx, _seed: &[u8]) -> Result<Self> {
        Ok(Self::default())
    }

    fn load(_ctx: &Ctx, snapshot: &[u8], _from_version: u64) -> Result<Self> {
        decode(snapshot)
    }

    fn persist(&mut self, _ctx: &Ctx) -> Result<Vec<u8>> {
        encode(self)
    }

    fn handle(&mut self, ctx: &Ctx, call: Call<'_>) -> Result<Vec<u8>> {
        let settings = settings::for_pool(&ctx.key);
        match call.method {
            "status" => encode(&self.queue.place(&settings, call.player()?, ctx.now_ms())),
            kit::SNAPSHOT_METHOD => self.kit.snapshot_reply(ctx, TOPIC, &self.queue.counts()),
            _ => Receipts::run(
                self,
                |h| &mut h.receipts,
                &call,
                ctx.now_ms(),
                |h| h.act(ctx, &settings, &call),
            ),
        }
    }

    fn on_timer(&mut self, ctx: &Ctx, timer: &str) -> Result<()> {
        if timer == TICK {
            let settings = settings::for_pool(&ctx.key);
            self.queue.tick(&settings, ctx.now_ms());
            self.after_change(ctx)?;
        }
        Ok(())
    }
}

ckx_sdk::export_hub!(RankedHub);

#[cfg(test)]
mod tests {
    use super::*;
    use ckx_sdk::kit::error_code;
    use ckx_sdk::serde_json::{Value, json};
    use ckx_sdk::testing::{Message, TestHub};
    use queue::Place;

    #[derive(Deserialize)]
    struct Players {
        players: Vec<u64>,
    }

    /// A ranked queue whose rating hub rates player `p` at `1000 + p`, and whose directory
    /// answers with the room key `room-1`. Every call it makes is in `hub.calls()`.
    fn queue(pool: &str) -> TestHub<RankedHub> {
        let hub = TestHub::<RankedHub>::spawn("ranked", pool).unwrap();
        hub.answer_calls("rating", |m| {
            let args: Players = m.decode().unwrap();
            let ratings: Ratings = args
                .players
                .iter()
                .map(|p| (*p, 1000 + *p as i32))
                .collect();
            Ok(encode(&ratings).unwrap())
        });
        hub.answer_calls("rooms", |_| Ok(encode(&json!({"key": "room-1"})).unwrap()));
        hub
    }

    /// A player's call, answered with their place. (Read as the typed `Place`: a proposal's
    /// `ratings` has number keys, which a JSON `Value` cannot hold.)
    fn call(hub: &mut TestHub<RankedHub>, player: u64, method: &str, args: Value) -> Place {
        hub.call_typed(Caller::Player(player), method, &args)
            .unwrap()
    }

    /// A player's call that is refused, answered with the refusal's code.
    fn refused(hub: &mut TestHub<RankedHub>, player: u64, method: &str, args: Value) -> String {
        let e = hub
            .call(Caller::Player(player), method, &encode(&args).unwrap())
            .unwrap_err();
        error_code(&e.message).unwrap().0.to_string()
    }

    #[test]
    fn ratings_come_from_the_rating_hub_and_a_match_gets_a_ranked_room() {
        let mut hub = queue("chess:ranked");
        let joined = call(
            &mut hub,
            1,
            "join",
            json!({"rating": 3000, "action_id": "j1"}),
        );
        let Place::Queued { rating, .. } = joined else {
            panic!("not queued: {joined:?}");
        };
        assert_eq!(rating, 1001, "the client's 3000 is ignored");
        call(&mut hub, 2, "join", json!({"rating": 0}));

        hub.advance(TICK_MS).unwrap();
        let Place::Proposed {
            players, ratings, ..
        } = call(&mut hub, 1, "status", Value::Null)
        else {
            panic!("not proposed");
        };
        assert_eq!(players, vec![1, 2]);
        assert_eq!(ratings, Ratings::from([(1, 1001), (2, 1002)]));

        call(&mut hub, 1, "accept", json!({"action_id": "a1"}));
        let matched = call(&mut hub, 2, "accept", json!({"action_id": "a2"}));
        assert_eq!(
            matched,
            Place::Matched {
                session: "room-1".into()
            }
        );

        let calls = hub.calls();
        let rooms: Vec<&Message> = calls.iter().filter(|m| m.node_type == "rooms").collect();
        assert_eq!(rooms.len(), 1);
        assert_eq!(
            (rooms[0].key.as_str(), rooms[0].method.as_str()),
            ("main", "create_ranked")
        );
        let args: Value = rooms[0].decode().unwrap();
        assert_eq!(
            args,
            json!({"game": "chess", "pool": "chess:ranked", "players": [1, 2]})
        );
        let pools: Vec<&str> = calls
            .iter()
            .filter(|m| m.node_type == "rating")
            .map(|m| m.key.as_str())
            .collect();
        assert_eq!(
            pools,
            vec!["chess:ranked", "chess:ranked"],
            "the queue's own pool"
        );
    }

    #[test]
    fn a_room_that_cannot_be_made_puts_everyone_back_in_the_queue() {
        let mut hub = queue("chess:ranked");
        hub.answer_calls("rooms", |_| {
            Err(CallError {
                status: Status::Unavailable,
                message: "down".into(),
            })
        });
        call(&mut hub, 1, "join", Value::Null);
        call(&mut hub, 2, "join", Value::Null);
        hub.advance(TICK_MS).unwrap();
        call(&mut hub, 1, "accept", Value::Null);
        assert_eq!(
            refused(&mut hub, 2, "accept", Value::Null),
            codes::UNAVAILABLE
        );
        assert!(matches!(
            call(&mut hub, 2, "status", Value::Null),
            Place::Queued { .. }
        ));
    }

    #[test]
    fn a_key_that_is_not_a_pool_is_refused() {
        let mut hub = queue("ranked");
        assert_eq!(
            refused(&mut hub, 1, "join", Value::Null),
            codes::BAD_REQUEST
        );
    }

    #[test]
    fn a_duel_queue_takes_no_parties() {
        let mut hub = queue("chess:ranked");
        assert_eq!(
            refused(&mut hub, 1, "join", json!({"party": [2]})),
            codes::LIMIT
        );
    }

    #[test]
    fn a_queue_named_for_a_player_count_matches_that_many() {
        let mut hub = queue("ludo:casual-3p");
        call(&mut hub, 1, "join", Value::Null);
        call(&mut hub, 2, "join", Value::Null);
        hub.advance(TICK_MS).unwrap();
        assert!(
            matches!(
                call(&mut hub, 1, "status", Value::Null),
                Place::Queued { .. }
            ),
            "two are not enough"
        );
        call(&mut hub, 3, "join", Value::Null);
        hub.advance(TICK_MS).unwrap();
        let Place::Proposed { players, .. } = call(&mut hub, 1, "status", Value::Null) else {
            panic!("not proposed");
        };
        assert_eq!(players, vec![1, 2, 3]);
    }

    #[test]
    fn the_topic_counts_without_naming_anyone_and_the_timer_stops_when_empty() {
        let mut hub = queue("chess:ranked");
        call(&mut hub, 1, "join", Value::Null);
        let (topic, bytes) = hub.published().last().cloned().unwrap();
        assert_eq!(topic, TOPIC);
        let counts: kit::Message<Counts> = decode(&bytes).unwrap();
        let one = Counts {
            waiting: 1,
            proposals: 0,
            forming: 0,
        };
        assert_eq!(counts.body, one);
        assert_eq!(hub.timers().len(), 1);

        call(&mut hub, 1, "leave", Value::Null);
        assert!(hub.timers().is_empty());
        hub.restart().unwrap();
        assert_eq!(call(&mut hub, 1, "status", Value::Null), Place::Idle);
    }
}
