//! The `rooms` hub: the room directory, keyed by its name (`main` unless a game wants its own).
//!
//! It creates rooms (each one a `room` hub with a key nobody can guess and a short join code),
//! lists the public ones, and keeps each player's invites. It knows nothing of any game: a
//! room's `game` is just a name, and its options go to the room, which checks them.
//!
//! Calls, as `docs/hubs.md` specifies them:
//! - players: `create { game, .. }`, `list { game?, phase?, open?, limit?, after? }`,
//!   `find { code }`, `invites`, `decline { room }`, `register`, `find_player { gamertag,
//!   disambiguation? }`, and the kit's `snapshot { topic: "rooms" }`;
//! - other hubs: `create_ranked { game, pool, players }` (a `ranked` queue), and from the rooms
//!   themselves `update` (the room's summary), `close { key }`, `invite` and `uninvite`.
//!
//! The directory calls `room.open` and waits for it; rooms only ever *send* to the directory
//! (no reply awaited), so the two never wait on each other.

mod names;
mod secure_rng;

use std::collections::BTreeMap;

use ckx_sdk::kit::{self, Publisher, Receipts, codes};
use ckx_sdk::prelude::*;
use ckx_sdk::serde_json::{Map, Value};

use names::{Found as FoundPlayer, Handle, Names};
use secure_rng::SecureRng;

/// The topic that carries the public listing, and the `changed` messages about invites.
pub const TOPIC: &str = "rooms";
/// The `changed` message's `what` when a player's invites changed.
pub const INVITES: &str = "invites";
/// The most rooms the topic's snapshot lists; `list` pages through all of them.
const LISTED_MAX: usize = 200;
const PAGE_DEFAULT: usize = 50;
const PAGE_MAX: usize = 100;
/// A join code: 6 characters, without the look-alikes 0, O, 1 and I (about a billion codes).
const CODE_ALPHABET: &[u8] = b"23456789ABCDEFGHJKLMNPQRSTUVWXYZ";
const CODE_LEN: usize = 6;
/// The most invites one player can hold; the oldest goes first.
const INVITES_MAX: usize = 50;
const GAME_MAX_LEN: usize = 64;
/// The platform's longest gamertag.
const GAMERTAG_MAX_LEN: usize = 64;

#[derive(Serialize, Deserialize, Clone, Copy, Debug, Default, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Visibility {
    #[default]
    Public,
    Private,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Phase {
    Lobby,
    Playing,
    Finished,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Role {
    Player,
    Spectator,
}

/// A room as the listing shows it: counts, never who. The room sends it on every change.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Summary {
    pub key: String,
    pub game: String,
    pub name: String,
    pub visibility: Visibility,
    pub host: Option<u64>,
    pub phase: Phase,
    pub players: usize,
    pub max_players: usize,
    pub spectators: usize,
    /// The rating pool, for a ranked room.
    pub ranked: Option<String>,
}

/// An invite, as the invited player reads it.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Invite {
    pub room: String,
    pub game: String,
    pub name: String,
    pub from: u64,
    pub role: Role,
    pub at: u64,
}

/// What the directory keeps for every room it made, public or private.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct RoomRecord {
    pub summary: Summary,
    pub code: String,
    pub created: u64,
}

/// The rooms and invites: the rules, without the hub around them.
#[derive(Serialize, Deserialize, Default, Debug)]
pub struct Directory {
    pub rooms: BTreeMap<String, RoomRecord>,
    /// Room keys by join code.
    pub codes: BTreeMap<String, String>,
    pub invites: BTreeMap<u64, Vec<Invite>>,
}

impl Directory {
    /// The public rooms, newest first.
    fn public(&self) -> Vec<&RoomRecord> {
        let mut rooms: Vec<&RoomRecord> = self
            .rooms
            .values()
            .filter(|r| r.summary.visibility == Visibility::Public)
            .collect();
        rooms.sort_by(|a, b| {
            b.created
                .cmp(&a.created)
                .then_with(|| a.summary.key.cmp(&b.summary.key))
        });
        rooms
    }

    /// What the `rooms` topic carries: public rooms still in the lobby or playing.
    pub fn listing(&self) -> Listing {
        let rooms = self
            .public()
            .into_iter()
            .filter(|r| r.summary.phase != Phase::Finished)
            .take(LISTED_MAX)
            .map(|r| r.summary.clone())
            .collect();
        Listing { rooms, next: None }
    }

    /// A page of the public rooms that pass `filter`, newest first.
    pub fn list(&self, filter: &ListArgs) -> Result<Listing> {
        let limit = filter.limit.unwrap_or(PAGE_DEFAULT);
        if !(1..=PAGE_MAX).contains(&limit) {
            return Err(kit::error(
                codes::BAD_REQUEST,
                format!("limit is 1 to {PAGE_MAX}"),
            ));
        }
        let mut rooms = self.public().into_iter().map(|r| &r.summary);
        if let Some(after) = &filter.after {
            // Skip up to and including the last room of the previous page.
            rooms.by_ref().find(|s| &s.key == after);
        }
        let mut page: Vec<Summary> = rooms
            .filter(|s| filter.game.as_ref().is_none_or(|g| *g == s.game))
            .filter(|s| filter.phase.is_none_or(|p| p == s.phase))
            .filter(|s| {
                filter.open != Some(true) || (s.phase == Phase::Lobby && s.players < s.max_players)
            })
            .take(limit + 1)
            .cloned()
            .collect();
        let next = (page.len() > limit).then(|| {
            page.truncate(limit);
            page[limit - 1].key.clone()
        });
        Ok(Listing { rooms: page, next })
    }

    /// Adds or replaces an invite. Returns false for a room the directory does not know.
    pub fn invite(&mut self, room: &str, player: u64, role: Role, from: u64, now: u64) -> bool {
        let Some(record) = self.rooms.get(room) else {
            return false;
        };
        let invite = Invite {
            room: room.to_string(),
            game: record.summary.game.clone(),
            name: record.summary.name.clone(),
            from,
            role,
            at: now,
        };
        let list = self.invites.entry(player).or_default();
        list.retain(|i| i.room != room);
        list.push(invite);
        if list.len() > INVITES_MAX {
            list.remove(0);
        }
        true
    }

    /// Removes a player's invite to `room`. Returns whether there was one.
    pub fn uninvite(&mut self, room: &str, player: u64) -> bool {
        let Some(list) = self.invites.get_mut(&player) else {
            return false;
        };
        let before = list.len();
        list.retain(|i| i.room != room);
        let removed = list.len() != before;
        if list.is_empty() {
            self.invites.remove(&player);
        }
        removed
    }

    /// Forgets a closed room, its code and its invites. Returns the players who lost an invite.
    pub fn close(&mut self, key: &str) -> Vec<u64> {
        if let Some(record) = self.rooms.remove(key) {
            self.codes.remove(&record.code);
        }
        let invited: Vec<u64> = self
            .invites
            .iter()
            .filter(|(_, list)| list.iter().any(|i| i.room == key))
            .map(|(p, _)| *p)
            .collect();
        for player in &invited {
            self.uninvite(key, *player);
        }
        invited
    }
}

/// A page of rooms; `next` is the `after` of the following page, when there is one.
#[derive(Serialize, Deserialize, Debug, PartialEq)]
pub struct Listing {
    pub rooms: Vec<Summary>,
    pub next: Option<String>,
}

#[derive(Deserialize, Default)]
#[serde(default)]
pub struct ListArgs {
    pub game: Option<String>,
    pub phase: Option<Phase>,
    pub open: Option<bool>,
    pub limit: Option<usize>,
    pub after: Option<String>,
}

#[derive(Deserialize)]
struct CodeArgs {
    code: String,
}

#[derive(Serialize)]
struct Found<'a> {
    key: &'a str,
    game: &'a str,
    visibility: Visibility,
}

#[derive(Deserialize)]
struct RoomArgs {
    room: String,
}

#[derive(Deserialize)]
struct KeyArgs {
    key: String,
}

#[derive(Deserialize)]
struct InviteArgs {
    room: String,
    player: u64,
    role: Role,
    from: u64,
}

#[derive(Deserialize)]
struct UninviteArgs {
    room: String,
    player: u64,
}

#[derive(Deserialize)]
struct RankedArgs {
    game: String,
    pool: String,
    players: Vec<u64>,
}

#[derive(Serialize)]
struct Created<'a> {
    key: &'a str,
    code: &'a str,
}

#[derive(Serialize)]
struct Declined {
    player: u64,
}

#[derive(Deserialize)]
struct FindPlayerArgs {
    gamertag: String,
    disambiguation: Option<String>,
}

#[derive(Serialize)]
struct PlayersFound {
    players: Vec<FoundPlayer>,
}

/// The hub: the directory, its random source, and what the kit protocol keeps beside them.
#[derive(Serialize, Deserialize, Default, Debug)]
pub struct RoomsHub {
    pub dir: Directory,
    /// Added after the first deploy: a snapshot from before it has no names yet.
    #[serde(default)]
    pub names: Names,
    rng: SecureRng,
    kit: Publisher,
    receipts: Receipts,
}

/// Refuses callers that are not another hub of the app.
fn hub_only(call: &Call<'_>) -> Result<()> {
    match call.caller {
        Caller::Instance(_) => Ok(()),
        _ => Err(kit::error(
            codes::FORBIDDEN,
            format!("{} is for the app's other hubs", call.method),
        )),
    }
}

/// `player`'s handle as the platform has it now.
fn platform_handle(ctx: &Ctx, player: u64) -> Result<Handle> {
    let found = ctx.players().get(player).map_err(|e| {
        kit::error(
            codes::UNAVAILABLE,
            format!("the platform did not give the gamertag: {e}"),
        )
    })?;
    Ok(Handle {
        gamertag: found.gamertag,
        disambiguation: found.disambiguation,
    })
}

impl RoomsHub {
    /// The registered players called `gamertag` (and `disambiguation`, when given). Each is
    /// checked with the platform, so a player who has changed gamertag since registering is
    /// left out; one the platform cannot answer for now is kept as registered.
    fn find_player(&self, ctx: &Ctx, args: &FindPlayerArgs) -> Result<Vec<FoundPlayer>> {
        let gamertag = args.gamertag.trim();
        if gamertag.is_empty() || gamertag.chars().count() > GAMERTAG_MAX_LEN {
            return Err(kit::error(
                codes::BAD_REQUEST,
                format!("a gamertag is 1 to {GAMERTAG_MAX_LEN} characters"),
            ));
        }
        let wanted = args.disambiguation.as_deref();
        let mut found = Vec::new();
        for candidate in self.names.find(gamertag, wanted) {
            match platform_handle(ctx, candidate.player) {
                Ok(now) => {
                    let same = now.gamertag.to_lowercase() == gamertag.to_lowercase()
                        && wanted.is_none_or(|d| now.disambiguation.as_deref() == Some(d));
                    if same {
                        found.push(FoundPlayer {
                            player: candidate.player,
                            gamertag: now.gamertag,
                            disambiguation: now.disambiguation,
                        });
                    }
                }
                Err(_) => found.push(candidate),
            }
        }
        Ok(found)
    }

    /// A key of 128 random bits: nobody finds a private room by guessing.
    fn new_key(&mut self) -> String {
        format!("{:016x}{:016x}", self.rng.next_u64(), self.rng.next_u64())
    }

    /// A join code no live room uses.
    fn new_code(&mut self) -> String {
        loop {
            let code: String = (0..CODE_LEN)
                .map(|_| {
                    char::from(CODE_ALPHABET[self.rng.below(CODE_ALPHABET.len() as u64) as usize])
                })
                .collect();
            if !self.dir.codes.contains_key(&code) {
                return code;
            }
        }
    }

    /// Makes a room: opens a `room` hub with `options` (plus its code) and records what it
    /// answers. The room checks the options; its refusal is the caller's answer.
    fn open(&mut self, ctx: &Ctx, mut options: Map<String, Value>) -> Result<(String, String)> {
        let key = self.new_key();
        let code = self.new_code();
        options.insert("code".into(), Value::from(code.clone()));
        // The room sends its changes back to this directory.
        options.insert("directory".into(), Value::from(ctx.key.clone()));
        let reply = ctx
            .call("room", &key, "open", &encode(&options)?)
            .map_err(|e| match kit::error_code(&e.message) {
                // The room refused the options (`kit:bad_request: ...`): the creator gets that answer.
                Some(_) => Error(e.message),
                None => kit::error(codes::UNAVAILABLE, format!("the room did not open: {e}")),
            })?;
        let mut summary: Summary = decode(&reply)?;
        summary.key = key.clone();
        self.dir.codes.insert(code.clone(), key.clone());
        self.dir.rooms.insert(
            key.clone(),
            RoomRecord {
                summary,
                code: code.clone(),
                created: ctx.now_ms(),
            },
        );
        Ok((key, code))
    }

    /// Calls that change the directory: run once per action id.
    fn act(&mut self, ctx: &Ctx, call: &Call<'_>) -> Result<Vec<u8>> {
        let now = ctx.now_ms();
        let out = match call.method {
            "register" => {
                let player = call.player()?;
                let handle = platform_handle(ctx, player)?;
                self.names.register(player, handle.clone());
                encode(&FoundPlayer {
                    player,
                    gamertag: handle.gamertag,
                    disambiguation: handle.disambiguation,
                })
            }
            "create" => {
                let host = call.player()?;
                let mut options: Map<String, Value> = kit::args(call)?;
                let game_ok = options
                    .get("game")
                    .and_then(Value::as_str)
                    .is_some_and(|g| !g.is_empty() && g.len() <= GAME_MAX_LEN);
                if !game_ok {
                    return Err(kit::error(
                        codes::BAD_REQUEST,
                        format!("a room names its game, 1 to {GAME_MAX_LEN} characters"),
                    ));
                }
                options.insert("host".into(), Value::from(host));
                options.remove("reserved");
                let (key, code) = self.open(ctx, options)?;
                encode(&Created {
                    key: &key,
                    code: &code,
                })
            }
            "create_ranked" => {
                hub_only(call)?;
                let args: RankedArgs = kit::args(call)?;
                let mut options = Map::new();
                options.insert("game".into(), Value::from(args.game));
                options.insert("ranked".into(), Value::from(args.pool));
                options.insert("max_players".into(), Value::from(args.players.len()));
                options.insert("min_players".into(), Value::from(args.players.len()));
                options.insert("reserved".into(), Value::from(args.players));
                let (key, _) = self.open(ctx, options)?;
                encode(&Created {
                    key: &key,
                    code: "",
                })
            }
            "decline" => {
                let player = call.player()?;
                let args: RoomArgs = kit::args(call)?;
                if self.dir.uninvite(&args.room, player) {
                    self.kit.changed(ctx, TOPIC, &[player], INVITES)?;
                    ctx.send(
                        "room",
                        &args.room,
                        "declined",
                        &encode(&Declined { player })?,
                    )?;
                }
                encode(&true)
            }
            "update" => {
                hub_only(call)?;
                let summary: Summary = kit::args(call)?;
                if let Some(record) = self.dir.rooms.get_mut(&summary.key) {
                    record.summary = summary;
                }
                encode(&true)
            }
            "close" => {
                hub_only(call)?;
                let args: KeyArgs = kit::args(call)?;
                let lost = self.dir.close(&args.key);
                self.kit.changed(ctx, TOPIC, &lost, INVITES)?;
                encode(&true)
            }
            "invite" => {
                hub_only(call)?;
                let args: InviteArgs = kit::args(call)?;
                if self
                    .dir
                    .invite(&args.room, args.player, args.role, args.from, now)
                {
                    self.kit.changed(ctx, TOPIC, &[args.player], INVITES)?;
                }
                encode(&true)
            }
            "uninvite" => {
                hub_only(call)?;
                let args: UninviteArgs = kit::args(call)?;
                if self.dir.uninvite(&args.room, args.player) {
                    self.kit.changed(ctx, TOPIC, &[args.player], INVITES)?;
                }
                encode(&true)
            }
            other => return Err(Error::unknown_method(other)),
        };
        self.kit.snapshot(ctx, TOPIC, &self.dir.listing())?;
        ctx.persist_now();
        out
    }
}

impl Hub for RoomsHub {
    fn spawn(ctx: &Ctx, seed: &[u8]) -> Result<Self> {
        if seed.len() < 32 {
            ctx.log(Level::Warn, "the rooms type has no 32-byte secret seed: room keys and codes can be guessed (see hubs/README.md)");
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

    /// Forgets the player's gamertag and their invites.
    fn on_player_erased(&mut self, ctx: &Ctx, player: u64) -> Result<()> {
        self.names.forget(player);
        self.dir.invites.remove(&player);
        ctx.persist_now();
        Ok(())
    }

    fn on_player_export(&mut self, _ctx: &Ctx, player: u64) -> Result<Value> {
        let handle = self.names.handle(player);
        let invites = self.dir.invites.get(&player);
        if handle.is_none() && invites.is_none() {
            return Ok(Value::Null);
        }
        let export = ckx_sdk::serde_json::json!({ "gamertag": handle, "invites": invites });
        Ok(export)
    }

    fn handle(&mut self, ctx: &Ctx, call: Call<'_>) -> Result<Vec<u8>> {
        match call.method {
            "list" => encode(&self.dir.list(&kit::args_or_default(&call)?)?),
            "find" => {
                call.player()?;
                let args: CodeArgs = kit::args(&call)?;
                let code = args.code.trim().to_uppercase();
                let record = self
                    .dir
                    .codes
                    .get(&code)
                    .and_then(|key| self.dir.rooms.get(key))
                    .ok_or_else(|| kit::error(codes::NOT_FOUND, "no room has that code"))?;
                encode(&Found {
                    key: &record.summary.key,
                    game: &record.summary.game,
                    visibility: record.summary.visibility,
                })
            }
            "invites" => encode(self.dir.invites.get(&call.player()?).unwrap_or(&Vec::new())),
            "find_player" => {
                call.player()?;
                let args: FindPlayerArgs = kit::args(&call)?;
                encode(&PlayersFound {
                    players: self.find_player(ctx, &args)?,
                })
            }
            kit::SNAPSHOT_METHOD => self.kit.snapshot_reply(ctx, TOPIC, &self.dir.listing()),
            _ => Receipts::run(
                self,
                |h| &mut h.receipts,
                &call,
                ctx.now_ms(),
                |h| h.act(ctx, &call),
            ),
        }
    }
}

ckx_sdk::export_hub!(RoomsHub);

#[cfg(test)]
mod tests {
    use super::*;
    use ckx_sdk::kit::{Message, error_code};
    use ckx_sdk::serde_json::json;
    use ckx_sdk::testing::TestHub;

    fn summary(
        key: &str,
        game: &str,
        visibility: Visibility,
        phase: Phase,
        players: usize,
    ) -> Summary {
        Summary {
            key: key.into(),
            game: game.into(),
            name: String::new(),
            visibility,
            host: Some(1),
            phase,
            players,
            max_players: 2,
            spectators: 0,
            ranked: None,
        }
    }

    fn directory(rooms: &[Summary]) -> Directory {
        let mut dir = Directory::default();
        for (i, s) in rooms.iter().enumerate() {
            let code = format!("CODE{i}");
            dir.codes.insert(code.clone(), s.key.clone());
            dir.rooms.insert(
                s.key.clone(),
                RoomRecord {
                    summary: s.clone(),
                    code,
                    created: i as u64,
                },
            );
        }
        dir
    }

    fn keys(listing: &Listing) -> Vec<&str> {
        listing.rooms.iter().map(|s| s.key.as_str()).collect()
    }

    #[test]
    fn private_and_finished_rooms_stay_out_of_the_listing() {
        let dir = directory(&[
            summary("a", "chess", Visibility::Public, Phase::Lobby, 1),
            summary("b", "chess", Visibility::Private, Phase::Lobby, 1),
            summary("c", "go", Visibility::Public, Phase::Finished, 2),
        ]);
        assert_eq!(keys(&dir.listing()), vec!["a"]);
        let all = dir.list(&ListArgs::default()).unwrap();
        assert_eq!(
            keys(&all),
            vec!["c", "a"],
            "list shows finished public rooms too, newest first"
        );
    }

    #[test]
    fn list_filters_and_pages() {
        let dir = directory(&[
            summary("a", "chess", Visibility::Public, Phase::Lobby, 1),
            summary("b", "chess", Visibility::Public, Phase::Lobby, 2),
            summary("c", "chess", Visibility::Public, Phase::Playing, 2),
            summary("d", "go", Visibility::Public, Phase::Lobby, 1),
        ]);
        let open = dir
            .list(&ListArgs {
                open: Some(true),
                ..Default::default()
            })
            .unwrap();
        assert_eq!(keys(&open), vec!["d", "a"]);
        let chess = ListArgs {
            game: Some("chess".into()),
            limit: Some(2),
            ..Default::default()
        };
        let first = dir.list(&chess).unwrap();
        assert_eq!(
            (keys(&first), first.next.as_deref()),
            (vec!["c", "b"], Some("b"))
        );
        let second = dir
            .list(&ListArgs {
                after: first.next,
                ..chess
            })
            .unwrap();
        assert_eq!((keys(&second), second.next.as_deref()), (vec!["a"], None));
    }

    #[test]
    fn invites_follow_their_room_and_go_with_it() {
        let mut dir = directory(&[summary("a", "chess", Visibility::Private, Phase::Lobby, 1)]);
        assert!(!dir.invite("nowhere", 5, Role::Player, 1, 0));
        assert!(dir.invite("a", 5, Role::Player, 1, 0));
        assert!(
            dir.invite("a", 5, Role::Spectator, 1, 1),
            "a new invite to the same room replaces it"
        );
        assert_eq!(dir.invites[&5].len(), 1);
        assert_eq!(dir.invites[&5][0].role, Role::Spectator);
        assert_eq!(dir.close("a"), vec![5]);
        assert!(dir.invites.is_empty() && dir.codes.is_empty() && dir.rooms.is_empty());
    }

    #[derive(Serialize)]
    struct Create<'a> {
        game: &'a str,
        visibility: Visibility,
        action_id: &'a str,
    }

    #[test]
    fn create_opens_a_room_once_and_its_code_finds_it() {
        let mut hub = TestHub::<RoomsHub>::spawn_with("rooms", "main", &[7; 32]).unwrap();
        let opened = encode(&summary(
            "ignored",
            "chess",
            Visibility::Private,
            Phase::Lobby,
            1,
        ))
        .unwrap();
        hub.answer_calls("room", move |_| Ok(opened.clone()));
        let bad: Result<Created2, _> = hub.call_typed(
            Caller::Player(1),
            "create",
            &Create {
                game: "",
                visibility: Visibility::Public,
                action_id: "x",
            },
        );
        assert_eq!(
            error_code(&bad.unwrap_err().message).map(|c| c.0),
            Some(codes::BAD_REQUEST)
        );

        let create = Create {
            game: "chess",
            visibility: Visibility::Private,
            action_id: "c1",
        };
        let made: Created2 = hub
            .call_typed(Caller::Player(1), "create", &create)
            .unwrap();
        let again: Created2 = hub
            .call_typed(Caller::Player(1), "create", &create)
            .unwrap();
        assert_eq!(made, again, "a resent create gets the same room");
        assert_eq!(hub.calls().len(), 1, "one room opened");
        assert_eq!(made.key.len(), 32);
        assert!(
            made.code.len() == CODE_LEN && made.code.bytes().all(|b| CODE_ALPHABET.contains(&b))
        );

        let found: Found2 = hub
            .call_typed(
                Caller::Player(2),
                "find",
                &CodeQuery {
                    code: &made.code.to_lowercase(),
                },
            )
            .unwrap();
        assert_eq!(
            (found.key, found.visibility),
            (made.key, Visibility::Private)
        );
        let listing: Message<Listing> = decode(&hub.published().last().unwrap().1).unwrap();
        assert!(
            listing.body.rooms.is_empty(),
            "a private room is never published"
        );
    }

    #[test]
    fn only_hubs_update_rooms_and_invite() {
        let mut hub = TestHub::<RoomsHub>::spawn("rooms", "main").unwrap();
        let e = hub
            .call(
                Caller::Player(1),
                "close",
                &encode(&KeyQuery { key: "a" }).unwrap(),
            )
            .unwrap_err();
        assert_eq!(error_code(&e.message).map(|c| c.0), Some(codes::FORBIDDEN));
    }

    /// A directory whose platform knows each player's gamertag from `tags`, by id.
    fn named(tags: &'static [(u64, &'static str)]) -> TestHub<RoomsHub> {
        let hub = TestHub::<RoomsHub>::spawn("rooms", "main").unwrap();
        set_tags(&hub, tags);
        hub
    }

    fn set_tags(hub: &TestHub<RoomsHub>, tags: &'static [(u64, &'static str)]) {
        hub.answer_node("players.get", move |req| {
            let id: u64 = req["player"].as_str().unwrap().parse().unwrap(); // ids go as strings
            let (_, tag) = tags.iter().find(|(p, _)| *p == id).unwrap();
            Ok(json!({"player": id, "gamertag": tag, "disambiguation": null}))
        });
    }

    fn find(hub: &mut TestHub<RoomsHub>, gamertag: &str) -> Vec<u64> {
        let found: Value = hub
            .call_typed(
                Caller::Player(9),
                "find_player",
                &json!({"gamertag": gamertag}),
            )
            .unwrap();
        found["players"]
            .as_array()
            .unwrap()
            .iter()
            .map(|p| p["player"].as_u64().unwrap())
            .collect()
    }

    #[test]
    fn players_are_found_by_the_gamertag_the_platform_gives() {
        let mut hub = named(&[(1, "Ada"), (2, "Bob")]);
        let me: Value = hub
            .call_typed(Caller::Player(1), "register", &json!({"gamertag": "Bob"}))
            .unwrap();
        assert_eq!(
            me,
            json!({"player": 1, "gamertag": "Ada", "disambiguation": null}),
            "the gamertag comes from the platform, never the caller"
        );
        assert_eq!(find(&mut hub, "ada"), vec![1]);
        assert!(find(&mut hub, "bob").is_empty(), "2 never registered");

        set_tags(&hub, &[(1, "Grace")]);
        assert!(
            find(&mut hub, "ada").is_empty(),
            "renamed since: the platform's answer wins"
        );
    }

    #[test]
    fn an_erased_player_leaves_the_index() {
        let mut hub = named(&[(1, "Ada")]);
        hub.call(Caller::Player(1), "register", b"null").unwrap();
        hub.erase(1).unwrap();
        assert!(find(&mut hub, "ada").is_empty());
    }

    #[derive(Deserialize, Debug, PartialEq)]
    struct Created2 {
        key: String,
        code: String,
    }

    #[derive(Deserialize)]
    struct Found2 {
        key: String,
        visibility: Visibility,
    }

    #[derive(Serialize)]
    struct CodeQuery<'a> {
        code: &'a str,
    }

    #[derive(Serialize)]
    struct KeyQuery<'a> {
        key: &'a str,
    }
}
