//! The `rating` hub: one Elo rating per player in one pool. The hub's key is the pool, named
//! `<game>:<queue>` (`chess:ranked`), so every game and queue of the app has its own ratings
//! and its own settings (`settings.rs`).
//!
//! Ratings change only when a `room` hub records a finished ranked game (`record`); players
//! can read them but never set them. The `board` topic carries the top ten.
//!
//! Calls, as `docs/hubs.md` specifies them:
//! - players: `me`, `lookup { players }`, `top { limit, offset }`, `around { radius }`,
//!   `history { limit }`, and the kit's `snapshot { topic: "board" }`;
//! - other hubs: `record { room, players, result }` (the `room` hub) and
//!   `ratings { players }` (a `ranked` queue). Only types whose manifest entry lists `rating` in
//!   `calls` can reach these, which is what keeps players out of them.

mod elo;
mod settings;

use std::collections::{BTreeMap, VecDeque};

use ckx_sdk::kit::{self, Publisher, codes};
use ckx_sdk::prelude::*;

use settings::{Settings, System};

/// The topic that carries the leaderboard.
pub const TOPIC: &str = "board";
/// How many players the `board` topic shows.
const BOARD_SIZE: usize = 10;
/// How many of each player's last games the hub keeps (a snapshot has a size limit).
const HISTORY_KEPT: usize = 20;
/// The most entries one call returns.
const PAGE_MAX: usize = 100;
/// The widest `around` a player may ask for.
const RADIUS_MAX: usize = 50;
/// The most players one game may have.
const PLAYERS_MAX: usize = 64;
/// How long the answer to a room's `record` is kept, to answer the room again if it resends.
const RECORDED_KEEP_MS: u64 = 24 * 60 * 60 * 1000;

/// A game's result, as rooms report it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(untagged)]
pub enum GameResult {
    Winner {
        winner: u64,
    },
    Draw {
        draw: bool,
    },
    /// Every player, best first.
    Ranking {
        ranking: Vec<u64>,
    },
    /// The winning side: a team, everyone (a co-op win) or nobody (a co-op loss).
    Winners {
        winners: Vec<u64>,
    },
}

impl GameResult {
    /// Each player's place (0 is first; equal places drew, or won or lost together), in the
    /// order of `players`.
    fn places(&self, players: &[u64]) -> Result<Vec<usize>> {
        match self {
            GameResult::Winner { winner } if players.contains(winner) => {
                Ok(players.iter().map(|p| usize::from(p != winner)).collect())
            }
            GameResult::Draw { draw: true } => Ok(vec![0; players.len()]),
            GameResult::Ranking { ranking } if is_permutation(ranking, players) => Ok(players
                .iter()
                .map(|p| ranking.iter().position(|r| r == p).unwrap_or(0))
                .collect()),
            GameResult::Winners { winners } if is_subset(winners, players) => Ok(players
                .iter()
                .map(|p| usize::from(!winners.contains(p)))
                .collect()),
            _ => Err(kit::error(
                codes::BAD_REQUEST,
                "the result must name the game's own players",
            )),
        }
    }

    fn is_draw(&self) -> bool {
        matches!(self, GameResult::Draw { draw: true })
    }
}

/// Whether `part` names each of `players` at most once, and no one else.
fn is_subset(part: &[u64], players: &[u64]) -> bool {
    let mut seen = part.to_vec();
    seen.sort_unstable();
    seen.dedup();
    seen.len() == part.len() && part.iter().all(|p| players.contains(p))
}

fn is_permutation(ranking: &[u64], players: &[u64]) -> bool {
    let mut a = ranking.to_vec();
    let mut b = players.to_vec();
    a.sort_unstable();
    b.sort_unstable();
    a == b
}

/// How one game went for one player.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Outcome {
    Win,
    Loss,
    Draw,
}

/// One rated game in a player's history.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Game {
    pub room: String,
    pub at: u64,
    pub before: i32,
    pub after: i32,
    pub result: Outcome,
    pub opponents: Vec<u64>,
}

/// What the hub keeps for a player who has played in the pool.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct Record {
    pub rating: i32,
    pub games: u32,
    pub wins: u32,
    pub losses: u32,
    pub draws: u32,
    /// Newest first, at most `HISTORY_KEPT`.
    pub history: VecDeque<Game>,
}

/// A player's entry, as every read answers it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Entry {
    pub player: u64,
    pub rating: i32,
    pub games: u32,
    pub wins: u32,
    pub losses: u32,
    pub draws: u32,
    /// 1 is the best; None before the player's first game.
    pub rank: Option<usize>,
    pub provisional: bool,
}

/// What the `board` topic carries.
#[derive(Serialize, Deserialize, Debug, PartialEq)]
pub struct Board {
    pub top: Vec<Entry>,
    /// How many players have a rating in the pool.
    pub entries: usize,
}

/// The pool's players and their ratings: the rules, without the hub around them.
#[derive(Serialize, Deserialize, Default, Debug)]
pub struct Pool {
    pub records: BTreeMap<u64, Record>,
}

impl Pool {
    /// The players who have played, best first. Equal ratings: more games first, then the
    /// lower id, so the order never changes between reads.
    fn ranking(&self) -> Vec<u64> {
        let mut players: Vec<(&u64, &Record)> = self.records.iter().collect();
        players.sort_by_key(|(id, r)| {
            (
                std::cmp::Reverse(r.rating),
                std::cmp::Reverse(r.games),
                **id,
            )
        });
        players.into_iter().map(|(id, _)| *id).collect()
    }

    /// Each ranked player's rank (1 is the best).
    fn ranks(&self) -> BTreeMap<u64, usize> {
        self.ranking()
            .into_iter()
            .enumerate()
            .map(|(i, p)| (p, i + 1))
            .collect()
    }

    fn entry(&self, settings: &Settings, ranks: &BTreeMap<u64, usize>, player: u64) -> Entry {
        let fresh = Record {
            rating: settings.start,
            ..Record::default()
        };
        let r = self.records.get(&player).unwrap_or(&fresh);
        Entry {
            player,
            rating: r.rating,
            games: r.games,
            wins: r.wins,
            losses: r.losses,
            draws: r.draws,
            rank: ranks.get(&player).copied(),
            provisional: r.games < settings.provisional_games,
        }
    }

    /// The entries of `players`, in that order.
    pub fn entries(&self, settings: &Settings, players: &[u64]) -> Vec<Entry> {
        let ranks = self.ranks();
        players
            .iter()
            .map(|p| self.entry(settings, &ranks, *p))
            .collect()
    }

    /// A page of the ranking, best first.
    pub fn top(&self, settings: &Settings, limit: usize, offset: usize) -> Vec<Entry> {
        let page: Vec<u64> = self
            .ranking()
            .into_iter()
            .skip(offset)
            .take(limit)
            .collect();
        self.entries(settings, &page)
    }

    /// The players ranked within `radius` places of `player`; empty while `player` is unranked.
    pub fn around(&self, settings: &Settings, player: u64, radius: usize) -> Vec<Entry> {
        let ranking = self.ranking();
        let Some(i) = ranking.iter().position(|p| *p == player) else {
            return Vec::new();
        };
        let from = i.saturating_sub(radius);
        let to = (i + radius + 1).min(ranking.len());
        self.entries(settings, &ranking[from..to])
    }

    pub fn board(&self, settings: &Settings) -> Board {
        Board {
            top: self.top(settings, BOARD_SIZE, 0),
            entries: self.records.len(),
        }
    }

    /// Rates a finished game and answers the players' new entries.
    pub fn record(
        &mut self,
        settings: &Settings,
        room: &str,
        players: &[u64],
        result: &GameResult,
        now: u64,
    ) -> Result<Vec<Entry>> {
        if players.len() < 2 || players.len() > PLAYERS_MAX {
            return Err(kit::error(
                codes::BAD_REQUEST,
                format!("a rated game has 2 to {PLAYERS_MAX} players"),
            ));
        }
        let mut unique = players.to_vec();
        unique.sort_unstable();
        unique.dedup();
        if unique.len() != players.len() {
            return Err(kit::error(codes::BAD_REQUEST, "a player is named twice"));
        }
        let places = result.places(players)?;

        let seats: Vec<elo::Seat> = players
            .iter()
            .zip(&places)
            .map(|(p, place)| {
                let r = self.records.get(p);
                let rating = r.map_or(settings.start, |r| r.rating);
                let games = r.map_or(0, |r| r.games);
                let k = if games < settings.provisional_games {
                    settings.k_provisional
                } else {
                    settings.k
                };
                elo::Seat {
                    rating,
                    k,
                    place: *place,
                }
            })
            .collect();
        let draw = result.is_draw();
        let rated = match settings.system {
            System::Elo => elo::rate(&seats, draw),
        };

        for (i, player) in players.iter().enumerate() {
            let outcome = match places[i] {
                _ if draw => Outcome::Draw,
                0 => Outcome::Win,
                _ => Outcome::Loss,
            };
            let before = seats[i].rating;
            let after = rated[i].max(settings.floor);
            let record = self.records.entry(*player).or_insert_with(|| Record {
                rating: before,
                ..Record::default()
            });
            record.rating = after;
            record.games += 1;
            match outcome {
                Outcome::Win => record.wins += 1,
                Outcome::Loss => record.losses += 1,
                Outcome::Draw => record.draws += 1,
            }
            let opponents = players.iter().copied().filter(|p| p != player).collect();
            record.history.push_front(Game {
                room: room.to_string(),
                at: now,
                before,
                after,
                result: outcome,
                opponents,
            });
            record.history.truncate(HISTORY_KEPT);
        }
        Ok(self.entries(settings, players))
    }
}

#[derive(Deserialize)]
struct Players {
    players: Vec<u64>,
}

#[derive(Deserialize)]
#[serde(default)]
struct Page {
    limit: usize,
    offset: usize,
}

impl Default for Page {
    fn default() -> Self {
        Self {
            limit: 10,
            offset: 0,
        }
    }
}

#[derive(Deserialize)]
#[serde(default)]
struct Around {
    radius: usize,
}

impl Default for Around {
    fn default() -> Self {
        Self { radius: 5 }
    }
}

#[derive(Deserialize)]
#[serde(default)]
struct History {
    limit: usize,
}

impl Default for History {
    fn default() -> Self {
        Self { limit: 20 }
    }
}

#[derive(Deserialize)]
struct RecordArgs {
    room: String,
    players: Vec<u64>,
    result: GameResult,
}

/// A `record` already answered, kept so the room gets the same answer if it asks again.
#[derive(Serialize, Deserialize, Clone, Debug)]
struct Recorded {
    at: u64,
    reply: Vec<u8>,
}

/// The hub: the pool, and what the kit protocol keeps beside it.
#[derive(Serialize, Deserialize, Default, Debug)]
pub struct RatingHub {
    pub pool: Pool,
    /// The answers to recent `record` calls, by room key.
    recorded: BTreeMap<String, Recorded>,
    kit: Publisher,
}

/// Refuses callers that are not another hub of the app.
fn hub_only(call: &Call<'_>, method: &str) -> Result<()> {
    match call.caller {
        Caller::Instance(_) => Ok(()),
        _ => Err(kit::error(
            codes::FORBIDDEN,
            format!("{method} is for the app's other hubs"),
        )),
    }
}

fn check_limit(value: usize, min: usize, max: usize, name: &str) -> Result<()> {
    if (min..=max).contains(&value) {
        Ok(())
    } else {
        Err(kit::error(
            codes::BAD_REQUEST,
            format!("{name} is {min} to {max}"),
        ))
    }
}

impl RatingHub {
    fn record(&mut self, ctx: &Ctx, settings: &Settings, call: &Call<'_>) -> Result<Vec<u8>> {
        hub_only(call, "record")?;
        let args: RecordArgs = kit::args(call)?;
        let now = ctx.now_ms();
        if let Some(done) = self.recorded.get(&args.room) {
            return Ok(done.reply.clone());
        }
        let entries = self
            .pool
            .record(settings, &args.room, &args.players, &args.result, now)?;
        let reply = encode(&entries)?;
        self.recorded
            .retain(|_, r| now.saturating_sub(r.at) < RECORDED_KEEP_MS);
        self.recorded.insert(
            args.room,
            Recorded {
                at: now,
                reply: reply.clone(),
            },
        );
        self.kit.snapshot(ctx, TOPIC, &self.pool.board(settings))?;
        ctx.persist_now();
        Ok(reply)
    }
}

impl Hub for RatingHub {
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
        let pool = &self.pool;
        match call.method {
            "me" => encode(&pool.entries(&settings, &[call.player()?])[0]),
            "lookup" => {
                let args: Players = kit::args(&call)?;
                check_limit(args.players.len(), 1, PAGE_MAX, "players")?;
                encode(&pool.entries(&settings, &args.players))
            }
            "top" => {
                let page: Page = kit::args_or_default(&call)?;
                check_limit(page.limit, 1, PAGE_MAX, "limit")?;
                encode(&pool.top(&settings, page.limit, page.offset))
            }
            "around" => {
                let args: Around = kit::args_or_default(&call)?;
                check_limit(args.radius, 0, RADIUS_MAX, "radius")?;
                encode(&pool.around(&settings, call.player()?, args.radius))
            }
            "history" => {
                let args: History = kit::args_or_default(&call)?;
                check_limit(args.limit, 1, PAGE_MAX, "limit")?;
                let games: Vec<&Game> = pool
                    .records
                    .get(&call.player()?)
                    .map(|r| r.history.iter().take(args.limit).collect())
                    .unwrap_or_default();
                encode(&games)
            }
            "ratings" => {
                hub_only(&call, "ratings")?;
                let args: Players = kit::args(&call)?;
                let ratings: BTreeMap<u64, i32> = pool
                    .entries(&settings, &args.players)
                    .into_iter()
                    .map(|e| (e.player, e.rating))
                    .collect();
                encode(&ratings)
            }
            "record" => self.record(ctx, &settings, &call),
            kit::SNAPSHOT_METHOD => self.kit.snapshot_reply(ctx, TOPIC, &pool.board(&settings)),
            other => Err(Error::unknown_method(other)),
        }
    }
}

ckx_sdk::export_hub!(RatingHub);

#[cfg(test)]
mod tests {
    use super::*;
    use ckx_sdk::kit::{Message, error_code};
    use ckx_sdk::testing::TestHub;

    const S: Settings = settings::DEFAULT;

    #[test]
    fn a_new_player_has_the_starting_rating_and_no_rank() {
        let pool = Pool::default();
        let e = &pool.entries(&S, &[7])[0];
        assert_eq!(
            (e.rating, e.games, e.rank, e.provisional),
            (1200, 0, None, true)
        );
    }

    #[test]
    fn a_win_moves_both_ratings_and_counts_the_game() {
        let mut pool = Pool::default();
        // Both provisional: K is 40, so an even game moves each by 20.
        let entries = pool
            .record(&S, "r1", &[1, 2], &GameResult::Winner { winner: 2 }, 5)
            .unwrap();
        assert_eq!(
            (entries[0].rating, entries[0].losses, entries[0].rank),
            (1180, 1, Some(2))
        );
        assert_eq!(
            (entries[1].rating, entries[1].wins, entries[1].rank),
            (1220, 1, Some(1))
        );
        let game = &pool.records[&1].history[0];
        assert_eq!(
            (game.before, game.after, game.result, game.opponents.clone()),
            (1200, 1180, Outcome::Loss, vec![2])
        );
    }

    #[test]
    fn established_players_move_by_k_and_ratings_stop_at_the_floor() {
        let settings = Settings {
            provisional_games: 0,
            floor: 1190,
            ..S
        };
        let mut pool = Pool::default();
        let entries = pool
            .record(
                &settings,
                "r1",
                &[1, 2],
                &GameResult::Winner { winner: 1 },
                0,
            )
            .unwrap();
        assert_eq!((entries[0].rating, entries[1].rating), (1216, 1190));
    }

    #[test]
    fn draws_and_rankings_are_rated() {
        let mut pool = Pool::default();
        let drew = pool
            .record(&S, "r1", &[1, 2], &GameResult::Draw { draw: true }, 0)
            .unwrap();
        assert_eq!((drew[0].draws, drew[0].rating), (1, 1200));
        let ranked = pool
            .record(
                &S,
                "r2",
                &[1, 2, 3],
                &GameResult::Ranking {
                    ranking: vec![3, 1, 2],
                },
                0,
            )
            .unwrap();
        assert!(ranked[2].rating > ranked[0].rating && ranked[0].rating > ranked[1].rating);
        assert_eq!(ranked[2].wins, 1);
    }

    #[test]
    fn a_team_wins_together_and_a_co_op_game_changes_no_rating() {
        let mut pool = Pool::default();
        let teams = pool
            .record(
                &S,
                "r1",
                &[1, 2, 3, 4],
                &GameResult::Winners {
                    winners: vec![1, 3],
                },
                0,
            )
            .unwrap();
        assert_eq!(
            teams.iter().map(|e| e.wins).collect::<Vec<_>>(),
            vec![1, 0, 1, 0]
        );
        assert_eq!(teams[0].rating, teams[2].rating, "teammates move alike");
        let co_op = pool
            .record(
                &S,
                "r2",
                &[5, 6],
                &GameResult::Winners {
                    winners: vec![5, 6],
                },
                0,
            )
            .unwrap();
        assert_eq!((co_op[0].rating, co_op[0].wins), (1200, 1));
    }

    #[test]
    fn a_result_naming_someone_else_is_refused() {
        let mut pool = Pool::default();
        for result in [
            GameResult::Winner { winner: 9 },
            GameResult::Draw { draw: false },
            GameResult::Ranking { ranking: vec![1] },
            GameResult::Winners {
                winners: vec![1, 1],
            },
        ] {
            let Error(why) = pool.record(&S, "r", &[1, 2], &result, 0).unwrap_err();
            assert_eq!(
                error_code(&why).map(|c| c.0),
                Some(codes::BAD_REQUEST),
                "{result:?}"
            );
        }
        assert!(pool.records.is_empty());
    }

    #[test]
    fn top_and_around_page_through_the_ranking() {
        let mut pool = Pool::default();
        for (room, winner, loser) in [("a", 1, 2), ("b", 3, 4), ("c", 1, 3)] {
            pool.record(
                &S,
                room,
                &[winner, loser],
                &GameResult::Winner { winner },
                0,
            )
            .unwrap();
        }
        let top: Vec<u64> = pool.top(&S, 10, 0).iter().map(|e| e.player).collect();
        assert_eq!(top[0], 1);
        assert_eq!(top.len(), 4);
        let around: Vec<u64> = pool
            .around(&S, top[2], 1)
            .iter()
            .map(|e| e.player)
            .collect();
        assert_eq!(around, top[1..4].to_vec());
        assert!(pool.around(&S, 99, 3).is_empty(), "unranked");
    }

    #[derive(Serialize)]
    struct Rec<'a> {
        room: &'a str,
        players: [u64; 2],
        result: GameResult,
    }

    #[test]
    fn only_hubs_record_a_room_is_rated_once_and_the_board_follows() {
        let mut hub = TestHub::<RatingHub>::spawn("rating", "chess:ranked").unwrap();
        let rec = Rec {
            room: "room-1",
            players: [1, 2],
            result: GameResult::Winner { winner: 1 },
        };
        let e = hub
            .call(Caller::Player(1), "record", &encode(&rec).unwrap())
            .unwrap_err();
        assert_eq!(error_code(&e.message).map(|c| c.0), Some(codes::FORBIDDEN));

        let first: Vec<Entry> = hub
            .call_typed(Caller::Instance(50), "record", &rec)
            .unwrap();
        let again: Vec<Entry> = hub
            .call_typed(Caller::Instance(50), "record", &rec)
            .unwrap();
        assert_eq!(first, again, "a resent record gets the first answer");
        assert_eq!(
            hub.hub().pool.records[&1].games,
            1,
            "and is not rated twice"
        );

        let (topic, bytes) = hub.published().last().cloned().unwrap();
        assert_eq!(topic, TOPIC);
        let board: Message<Board> = decode(&bytes).unwrap();
        assert_eq!((board.body.entries, board.body.top[0].player), (2, 1));

        let me: Entry = hub.call_typed(Caller::Player(2), "me", &()).unwrap();
        assert_eq!(me.rank, Some(2));
        hub.restart().unwrap();
        assert_eq!(hub.hub().pool.records[&2].losses, 1, "kept in the snapshot");
    }
}
