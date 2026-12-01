//! One room's rules, from lobby to result, on plain data: who may join, read and act, whose
//! turn it is, and when a result stands. The hub around it (`lib.rs`) turns calls into these
//! methods and tells everyone concerned what changed.
//!
//! A room knows nothing of its game: `config`, each move and `state` are the game's own data.
//! The hub reads only a few keys of `config` (see [`Rules`]).

use std::collections::{BTreeMap, BTreeSet};

use ckx_sdk::kit::{self, codes};
use ckx_sdk::prelude::*;
use ckx_sdk::serde_json::{self, Map, Value};

use crate::hidden::{Hidden, Op, PrivateView, Reveal, Specs};
use crate::secure_rng::SecureRng;

pub const PLAYERS_MAX: usize = 64;
pub const SPECTATORS_MAX: usize = 100;
/// The most moves a game may have (a snapshot has a size limit).
const MOVES_MAX: usize = 5_000;
const NAME_MAX: usize = 64;
/// How long a room may sit in the lobby, or finished, with nothing happening.
const LOBBY_IDLE_MS: u64 = 10 * 60 * 1000;
/// The shortest turn time a game may set.
const TURN_MS_MIN: u64 = 1_000;

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Phase {
    Lobby,
    Playing,
    Finished,
    /// Left empty or idle: the room is gone from the directory and takes no one.
    Closed,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, Default, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Visibility {
    #[default]
    Public,
    Private,
}

/// Who may watch without a seat.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Spectators {
    /// Anyone who may read the room.
    Anyone,
    /// Players with a spectator invite, or the room's code.
    Invited,
    #[serde(rename = "none")]
    Nobody,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Role {
    Player,
    Spectator,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
pub struct Invited {
    pub player: u64,
    pub role: Role,
}

/// How a game ended. Players report one of the first four; `Disputed` is the hub's own
/// verdict when their reports differ.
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
    Disputed {
        disputed: bool,
    },
}

/// Who plays next: one player, or several who each move once, in any order (simultaneous
/// turns: sealed bids, drafting, rock-paper-scissors).
#[derive(Deserialize, Clone, Debug, PartialEq)]
#[serde(untagged)]
pub enum Next {
    One(u64),
    Many(Vec<u64>),
}

/// One entry of the move log, as everyone sees it: a player's move, or a player leaving the
/// game (`resigned`, with no move), in the order they happened.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Move {
    pub player: u64,
    #[serde(rename = "move", default, skip_serializing_if = "Value::is_null")]
    pub action: Value,
    pub at: u64,
    /// The player resigned, left or ran out of time here.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub resigned: bool,
    /// The public dice the move rolled, one list per `roll` op.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub rolls: Vec<Vec<u32>>,
    /// What the mover showed everyone.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub revealed: Vec<Reveal>,
}

/// The keys of the game's `config` the hub reads; the rest is the game's alone.
#[derive(Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(default)]
pub struct Rules {
    /// `piles` and `counters`: the game's hidden information.
    #[serde(flatten)]
    pub hidden: Specs,
    /// A player who has not moved after this long resigns. None: no time limit.
    pub turn_ms: Option<u64>,
    pub lobby_idle_ms: Option<u64>,
    /// Shows every pile, counter and private data in `state.final` once the game ends (true
    /// unless the game says false).
    pub reveal_at_end: Option<bool>,
}

impl Rules {
    pub fn parse(config: &Value) -> Result<Self> {
        if !config.is_object() {
            return Err(kit::error(codes::BAD_REQUEST, "config is an object"));
        }
        let rules: Rules = serde_json::from_value(config.clone())
            .map_err(|e| kit::error(codes::BAD_REQUEST, format!("config: {e}")))?;
        rules.hidden.check()?;
        if rules.turn_ms.is_some_and(|ms| ms < TURN_MS_MIN) {
            return Err(kit::error(
                codes::BAD_REQUEST,
                format!("turn_ms is at least {TURN_MS_MIN}"),
            ));
        }
        Ok(rules)
    }

    pub fn lobby_idle_ms(&self) -> u64 {
        self.lobby_idle_ms.unwrap_or(LOBBY_IDLE_MS)
    }
}

/// What the directory sends to open a room: the creator's options, plus its own.
#[derive(Deserialize)]
pub struct Options {
    pub game: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub visibility: Visibility,
    pub max_players: Option<usize>,
    pub min_players: Option<usize>,
    pub spectators: Option<Spectators>,
    /// The rating pool, for a ranked room.
    pub ranked: Option<String>,
    pub config: Option<Value>,
    /// The creator, who hosts and takes the first seat; none for a matchmaker's room.
    pub host: Option<u64>,
    pub code: String,
    /// The directory hub's key, to send it the room's changes.
    pub directory: String,
    /// Only these players may take a seat (a matchmaker's match).
    #[serde(default)]
    pub reserved: Vec<u64>,
}

/// What the host may change in the lobby.
#[derive(Deserialize, Default)]
#[serde(default)]
pub struct Configure {
    pub name: Option<String>,
    pub visibility: Option<Visibility>,
    pub max_players: Option<usize>,
    pub spectators: Option<Spectators>,
    pub config: Option<Value>,
}

/// A move as the player sends it.
#[derive(Deserialize)]
pub struct Act {
    #[serde(rename = "move")]
    pub action: Value,
    /// The game's public state after the move: an object.
    pub state: Option<Value>,
    /// Who plays next; without it, the next seat.
    pub next: Option<Next>,
    #[serde(default)]
    pub ops: Vec<Op>,
    /// Players' private data, by player id.
    #[serde(default)]
    pub private: BTreeMap<String, Value>,
}

/// A room as the directory lists it.
#[derive(Serialize, Deserialize, Debug, PartialEq)]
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
    pub ranked: Option<String>,
}

/// The room as a caller reads it.
#[derive(Serialize)]
pub struct View<'a> {
    key: &'a str,
    game: &'a str,
    name: &'a str,
    visibility: Visibility,
    /// Only members see it.
    code: Option<&'a str>,
    host: Option<u64>,
    phase: Phase,
    players: &'a [u64],
    spectators: &'a [u64],
    invited: &'a [Invited],
    ready: &'a BTreeSet<u64>,
    /// The first player waiting to move.
    turn: Option<u64>,
    waiting: &'a [u64],
    min_players: usize,
    max_players: usize,
    allow_spectators: Spectators,
    config: &'a Value,
    moves: &'a [Move],
    /// The game's state, with the hub's public view of its piles and counters.
    state: Map<String, Value>,
    result: Option<&'a GameResult>,
    ranked: Option<&'a str>,
    resigned: &'a [u64],
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Room {
    pub key: String,
    pub directory: String,
    pub game: String,
    pub name: String,
    pub visibility: Visibility,
    pub code: String,
    pub host: Option<u64>,
    pub phase: Phase,
    /// The seats, in turn order. Once the game starts, nobody leaves this list: a player who
    /// leaves is marked `gone`, and resigns if the game is on.
    pub players: Vec<u64>,
    pub gone: BTreeSet<u64>,
    pub spectators: Vec<u64>,
    pub invited: Vec<Invited>,
    pub ready: BTreeSet<u64>,
    /// The players who may move now, each once: one player in turn order, or several at once
    /// (simultaneous turns).
    pub waiting: Vec<u64>,
    pub min_players: usize,
    pub max_players: usize,
    pub allow_spectators: Spectators,
    pub config: Value,
    pub moves: Vec<Move>,
    pub state: Map<String, Value>,
    pub result: Option<GameResult>,
    pub ranked: Option<String>,
    pub reserved: Vec<u64>,
    /// Players who resigned, in order.
    pub resigned: Vec<u64>,
    /// Each player's reported result, while the game is on.
    pub reports: BTreeMap<u64, GameResult>,
    pub hidden: Hidden,
}

impl Room {
    pub fn open(key: &str, o: Options) -> Result<Self> {
        let max_players = o.max_players.unwrap_or(2);
        let min_players = o.min_players.unwrap_or(2.min(max_players));
        if min_players < 1 || max_players < min_players || max_players > PLAYERS_MAX {
            return Err(kit::error(
                codes::BAD_REQUEST,
                format!("1 <= min_players <= max_players <= {PLAYERS_MAX}"),
            ));
        }
        if o.game.is_empty() || o.name.len() > NAME_MAX {
            return Err(kit::error(
                codes::BAD_REQUEST,
                format!("a room names its game, and its name is at most {NAME_MAX} bytes"),
            ));
        }
        if o.ranked.as_ref().is_some_and(String::is_empty) {
            return Err(kit::error(
                codes::BAD_REQUEST,
                "a ranked room names its rating pool",
            ));
        }
        let config = o.config.unwrap_or_else(|| Value::Object(Map::new()));
        Rules::parse(&config)?;
        let default_spectators = match o.visibility {
            Visibility::Public => Spectators::Anyone,
            Visibility::Private => Spectators::Invited,
        };
        Ok(Room {
            key: key.to_string(),
            directory: o.directory,
            game: o.game,
            name: o.name,
            visibility: o.visibility,
            code: o.code,
            host: o.host,
            phase: Phase::Lobby,
            players: o.host.into_iter().collect(),
            gone: BTreeSet::new(),
            spectators: Vec::new(),
            invited: Vec::new(),
            ready: BTreeSet::new(),
            waiting: Vec::new(),
            min_players,
            max_players,
            allow_spectators: o.spectators.unwrap_or(default_spectators),
            config,
            moves: Vec::new(),
            state: Map::new(),
            result: None,
            ranked: o.ranked,
            reserved: o.reserved,
            resigned: Vec::new(),
            reports: BTreeMap::new(),
            hidden: Hidden::default(),
        })
    }

    /// The game's settings the hub reads. They were checked when set, so they parse.
    pub fn rules(&self) -> Rules {
        Rules::parse(&self.config).unwrap_or_default()
    }

    // --- Who is who -------------------------------------------------------------------

    fn present(&self, player: u64) -> bool {
        self.players.contains(&player) && !self.gone.contains(&player)
    }

    /// Still in the game: seated, not resigned.
    fn seated(&self, player: u64) -> bool {
        self.players.contains(&player) && !self.resigned.contains(&player)
    }

    fn seated_players(&self) -> Vec<u64> {
        self.players
            .iter()
            .copied()
            .filter(|p| self.seated(*p))
            .collect()
    }

    pub fn is_member(&self, player: u64) -> bool {
        self.present(player) || self.spectators.contains(&player)
    }

    pub fn is_player(&self, player: u64) -> bool {
        self.players.contains(&player)
    }

    /// Whose turn it is: the first player waiting to move.
    pub fn turn(&self) -> Option<u64> {
        self.waiting.first().copied()
    }

    fn invite_of(&self, player: u64) -> Option<Role> {
        self.invited
            .iter()
            .find(|i| i.player == player)
            .map(|i| i.role)
    }

    fn code_matches(&self, code: Option<&str>) -> bool {
        code.is_some_and(|c| c.trim().eq_ignore_ascii_case(&self.code))
    }

    /// Whether `player` may read the room: anyone for a public one; for a private one,
    /// members, invited players and anyone with the code.
    pub fn may_read(&self, player: u64, code: Option<&str>) -> bool {
        self.visibility == Visibility::Public
            || self.is_member(player)
            || self.invite_of(player).is_some()
            || self.code_matches(code)
    }

    /// Everyone the room tells about its changes: members and invited players.
    pub fn audience(&self) -> BTreeSet<u64> {
        let players = self
            .players
            .iter()
            .copied()
            .filter(|p| !self.gone.contains(p));
        players
            .chain(self.spectators.iter().copied())
            .chain(self.invited.iter().map(|i| i.player))
            .collect()
    }

    /// Nobody is left in the room.
    pub fn is_empty(&self) -> bool {
        self.players.iter().all(|p| self.gone.contains(p)) && self.spectators.is_empty()
    }

    fn remove_invite(&mut self, player: u64) {
        self.invited.retain(|i| i.player != player);
    }

    fn require_host(&self, player: u64) -> Result<()> {
        if self.host == Some(player) {
            Ok(())
        } else {
            Err(kit::error(codes::FORBIDDEN, "only the host does this"))
        }
    }

    fn require_phase(&self, phase: Phase) -> Result<()> {
        if self.phase == phase {
            return Ok(());
        }
        Err(match self.phase {
            Phase::Lobby => kit::error(codes::CONFLICT, "the game has not started"),
            Phase::Playing => kit::error(codes::STARTED, "the game has started"),
            Phase::Finished | Phase::Closed => kit::error(codes::FINISHED, "the game is over"),
        })
    }

    // --- Lobby ------------------------------------------------------------------------

    pub fn join(&mut self, player: u64, code: Option<&str>) -> Result<()> {
        if self.present(player) {
            return Ok(());
        }
        self.require_phase(Phase::Lobby)?;
        if !self.reserved.is_empty() && !self.reserved.contains(&player) {
            return Err(kit::error(
                codes::RESERVED,
                "this room is reserved for other players",
            ));
        }
        let allowed = self.visibility == Visibility::Public
            || self.invite_of(player) == Some(Role::Player)
            || self.reserved.contains(&player)
            || self.code_matches(code);
        if !allowed {
            return Err(kit::error(
                codes::FORBIDDEN,
                "a private room takes invited players, or the room's code",
            ));
        }
        if self.players.len() >= self.max_players {
            return Err(kit::error(codes::FULL, "every seat is taken"));
        }
        self.spectators.retain(|s| *s != player);
        self.players.push(player);
        self.host.get_or_insert(player);
        self.remove_invite(player);
        Ok(())
    }

    pub fn spectate(&mut self, player: u64, code: Option<&str>) -> Result<()> {
        if self.is_member(player) {
            return Ok(());
        }
        if self.phase == Phase::Closed {
            return Err(kit::error(codes::FINISHED, "the room is closed"));
        }
        let code_ok = self.code_matches(code);
        let allowed = match self.allow_spectators {
            Spectators::Nobody => false,
            Spectators::Invited => self.invite_of(player) == Some(Role::Spectator) || code_ok,
            Spectators::Anyone => {
                self.visibility == Visibility::Public || self.invite_of(player).is_some() || code_ok
            }
        };
        if !allowed {
            return Err(kit::error(
                codes::FORBIDDEN,
                "this room does not take you as a spectator",
            ));
        }
        if self.spectators.len() >= SPECTATORS_MAX {
            return Err(kit::error(
                codes::FULL,
                "the room has all the spectators it takes",
            ));
        }
        self.spectators.push(player);
        self.remove_invite(player);
        Ok(())
    }

    /// A player leaves their seat (resigning a game in play) or a spectator stops watching.
    pub fn leave(&mut self, player: u64, now: u64) -> Result<()> {
        if self.spectators.contains(&player) {
            self.spectators.retain(|s| *s != player);
            return Ok(());
        }
        if !self.present(player) {
            return Err(kit::error(codes::NOT_MEMBER, "you are not in this room"));
        }
        match self.phase {
            Phase::Lobby => {
                self.players.retain(|p| *p != player);
                self.ready.remove(&player);
            }
            Phase::Playing => {
                self.gone.insert(player);
                if self.seated(player) {
                    self.resign(player, now)?;
                }
            }
            Phase::Finished | Phase::Closed => {
                self.gone.insert(player);
            }
        }
        if self.host == Some(player) {
            self.host = self.players.iter().copied().find(|p| self.present(*p));
        }
        Ok(())
    }

    pub fn invite(&mut self, by: u64, player: u64, role: Role) -> Result<()> {
        self.require_host(by)?;
        if matches!(self.phase, Phase::Finished | Phase::Closed) {
            return Err(kit::error(codes::FINISHED, "the game is over"));
        }
        if role == Role::Player {
            self.require_phase(Phase::Lobby)?;
            if self.players.len() >= self.max_players {
                return Err(kit::error(codes::FULL, "every seat is taken"));
            }
        }
        if self.is_member(player) {
            return Ok(());
        }
        self.remove_invite(player);
        self.invited.push(Invited { player, role });
        Ok(())
    }

    pub fn uninvite(&mut self, by: u64, player: u64) -> Result<()> {
        self.require_host(by)?;
        self.remove_invite(player);
        Ok(())
    }

    /// The invited player said no, through the directory.
    pub fn declined(&mut self, player: u64) {
        self.remove_invite(player);
    }

    pub fn kick(&mut self, by: u64, player: u64) -> Result<()> {
        self.require_host(by)?;
        if player == by {
            return Err(kit::error(
                codes::BAD_REQUEST,
                "the host leaves rather than kicks",
            ));
        }
        if self.spectators.contains(&player) {
            self.spectators.retain(|s| *s != player);
            return Ok(());
        }
        if !self.present(player) {
            return Err(kit::error(
                codes::NOT_MEMBER,
                "that player is not in this room",
            ));
        }
        if self.phase != Phase::Lobby {
            return Err(kit::error(
                codes::FORBIDDEN,
                "a player in a game can only resign",
            ));
        }
        self.players.retain(|p| *p != player);
        self.ready.remove(&player);
        Ok(())
    }

    pub fn configure(&mut self, by: u64, c: Configure) -> Result<()> {
        self.require_host(by)?;
        self.require_phase(Phase::Lobby)?;
        let max_players = c.max_players.unwrap_or(self.max_players);
        if max_players < self.min_players.max(self.players.len()) || max_players > PLAYERS_MAX {
            return Err(kit::error(
                codes::BAD_REQUEST,
                format!(
                    "max_players is at least min_players and the players seated, and at most {PLAYERS_MAX}"
                ),
            ));
        }
        if c.name.as_ref().is_some_and(|n| n.len() > NAME_MAX) {
            return Err(kit::error(
                codes::BAD_REQUEST,
                format!("a name is at most {NAME_MAX} bytes"),
            ));
        }
        if let Some(config) = &c.config {
            Rules::parse(config)?;
        }
        self.max_players = max_players;
        if let Some(name) = c.name {
            self.name = name;
        }
        self.visibility = c.visibility.unwrap_or(self.visibility);
        self.allow_spectators = c.spectators.unwrap_or(self.allow_spectators);
        if let Some(config) = c.config {
            self.config = config;
        }
        Ok(())
    }

    pub fn set_ready(&mut self, player: u64, ready: bool) -> Result<()> {
        if self.phase != Phase::Lobby || !self.present(player) {
            return Err(kit::error(
                codes::NOT_MEMBER,
                "take a seat in the lobby first",
            ));
        }
        if ready {
            self.ready.insert(player);
        } else {
            self.ready.remove(&player);
        }
        Ok(())
    }

    /// The host starts the game: seats are fixed, the first seat plays, piles are dealt.
    pub fn start(&mut self, by: u64, rng: &mut SecureRng) -> Result<()> {
        self.require_phase(Phase::Lobby)?;
        self.require_host(by)?;
        if self.players.len() < self.min_players {
            return Err(kit::error(
                "too_few_players",
                format!("at least {} players are needed", self.min_players),
            ));
        }
        if self.reserved.iter().any(|p| !self.players.contains(p)) {
            return Err(kit::error(
                codes::NOT_READY,
                "every player of the match must take their seat",
            ));
        }
        if self.players.iter().any(|p| !self.ready.contains(p)) {
            return Err(kit::error(codes::NOT_READY, "everyone must be ready"));
        }
        self.phase = Phase::Playing;
        self.waiting = self.players.first().copied().into_iter().collect();
        self.hidden = Hidden::deal(&self.rules().hidden, &self.players, rng);
        Ok(())
    }

    // --- Play -------------------------------------------------------------------------

    /// Plays the caller's move. Returns the players whose own view changed.
    pub fn act(
        &mut self,
        player: u64,
        act: Act,
        rng: &mut SecureRng,
        now: u64,
    ) -> Result<BTreeSet<u64>> {
        self.require_phase(Phase::Playing)?;
        if !self.waiting.contains(&player) {
            return Err(kit::error(codes::NOT_YOUR_TURN, "it is not your turn"));
        }
        if self.waiting.len() > 1 && act.next.is_some() {
            return Err(kit::error(
                codes::BAD_REQUEST,
                "others are still to move: the last of them says who is next",
            ));
        }
        if self.moves.len() >= MOVES_MAX {
            return Err(kit::error(
                codes::LIMIT,
                format!("a game has at most {MOVES_MAX} moves"),
            ));
        }
        let state = match act.state {
            None => None,
            Some(Value::Object(state)) => Some(state),
            Some(_) => return Err(kit::error(codes::BAD_REQUEST, "state is an object")),
        };
        let mut private = BTreeMap::new();
        for (id, data) in act.private {
            match id.parse::<u64>() {
                Ok(p) if self.players.contains(&p) => private.insert(p, data),
                _ => {
                    return Err(kit::error(
                        codes::BAD_REQUEST,
                        format!("private data is for the room's players, not `{id}`"),
                    ));
                }
            };
        }

        let mut effects = self.hidden.apply(player, &act.ops, rng)?;
        self.hidden.set_data(private, &mut effects);
        if let Some(state) = state {
            self.state = state;
        }
        self.moves.push(Move {
            player,
            action: act.action,
            at: now,
            resigned: false,
            rolls: effects.rolls,
            revealed: effects.revealed,
        });
        self.waiting.retain(|p| *p != player);
        if self.waiting.is_empty() {
            self.waiting = self.next_players(player, act.next);
        }
        Ok(effects.touched)
    }

    /// Who moves after `player`, the last one waiting: the players `next` names who are still
    /// in the game, or else the next seat round the table.
    fn next_players(&self, player: u64, next: Option<Next>) -> Vec<u64> {
        let named = match next {
            Some(Next::One(p)) => vec![p],
            Some(Next::Many(list)) => list,
            None => Vec::new(),
        };
        let mut waiting = Vec::new();
        for p in named {
            if self.seated(p) && !waiting.contains(&p) {
                waiting.push(p);
            }
        }
        if waiting.is_empty() {
            waiting.extend(self.next_seat(player));
        }
        waiting
    }

    /// The next seated player after `player`, round the table.
    fn next_seat(&self, player: u64) -> Option<u64> {
        let at = self.players.iter().position(|p| *p == player)?;
        let n = self.players.len();
        (1..=n)
            .map(|i| self.players[(at + i) % n])
            .find(|p| self.seated(*p))
    }

    /// A player's report of the result. It stands when every seated player reported it;
    /// reports that differ end the game as disputed.
    pub fn report(&mut self, player: u64, mut result: GameResult) -> Result<()> {
        self.check_result(&result)?;
        // The same winners in any order are the same result.
        if let GameResult::Winners { winners } = &mut result {
            winners.sort_unstable();
        }
        if self.phase == Phase::Finished && self.is_player(player) {
            return match &self.result {
                Some(r) if *r == result => Ok(()),
                _ => Err(kit::error(codes::CONFLICT, "a different result stands")),
            };
        }
        self.require_phase(Phase::Playing)?;
        if !self.seated(player) {
            return Err(kit::error(
                codes::NOT_MEMBER,
                "only players still in the game report",
            ));
        }
        if self.reports.values().any(|r| *r != result) {
            self.finish(GameResult::Disputed { disputed: true });
            return Ok(());
        }
        self.reports.insert(player, result);
        self.settle();
        Ok(())
    }

    fn check_result(&self, result: &GameResult) -> Result<()> {
        let ok = match result {
            GameResult::Winner { winner } => self.players.contains(winner),
            GameResult::Draw { draw } => *draw,
            GameResult::Ranking { ranking } => {
                let mut a = ranking.clone();
                let mut b = self.players.clone();
                a.sort_unstable();
                b.sort_unstable();
                a == b
            }
            GameResult::Winners { winners } => {
                let mut unique = winners.clone();
                unique.sort_unstable();
                unique.dedup();
                unique.len() == winners.len() && winners.iter().all(|w| self.players.contains(w))
            }
            GameResult::Disputed { .. } => false,
        };
        if ok {
            Ok(())
        } else {
            Err(kit::error(
                codes::BAD_REQUEST,
                "a result is {winner}, {draw: true}, {ranking} or {winners} of the room's players",
            ))
        }
    }

    /// A player gives the game up. The move log records where, so every client removes the
    /// seat at the same point of the game; this entry is never refused for the move limit.
    pub fn resign(&mut self, player: u64, now: u64) -> Result<()> {
        self.require_phase(Phase::Playing)?;
        if !self.seated(player) {
            return Err(kit::error(
                codes::NOT_MEMBER,
                "only players still in the game resign",
            ));
        }
        self.resigned.push(player);
        self.moves.push(Move {
            player,
            action: Value::Null,
            at: now,
            resigned: true,
            rolls: Vec::new(),
            revealed: Vec::new(),
        });
        self.reports.remove(&player);
        if self.waiting.contains(&player) {
            self.waiting.retain(|p| *p != player);
            if self.waiting.is_empty() {
                self.waiting.extend(self.next_seat(player));
            }
        }
        self.settle();
        Ok(())
    }

    /// The turn time ran out: everyone still waiting to move resigns, until the game ends.
    pub fn time_out(&mut self, now: u64) -> Result<()> {
        for player in self.waiting.clone() {
            if self.phase == Phase::Playing {
                self.resign(player, now)?;
            }
        }
        Ok(())
    }

    /// Ends the game when one player is left, or when every seated player reported the same.
    fn settle(&mut self) {
        let seated = self.seated_players();
        if let &[last] = seated.as_slice() {
            let result = if self.players.len() == 2 {
                GameResult::Winner { winner: last }
            } else {
                // The last one standing first, then those who resigned, the latest first.
                GameResult::Ranking {
                    ranking: std::iter::once(last)
                        .chain(self.resigned.iter().rev().copied())
                        .collect(),
                }
            };
            self.finish(result);
            return;
        }
        let agreed = seated
            .iter()
            .map(|p| self.reports.get(p))
            .collect::<Option<Vec<_>>>();
        if let Some(reports) = agreed
            && let Some(first) = reports.first()
            && reports.iter().all(|r| r == first)
        {
            let result = (*first).clone();
            self.finish(result);
        }
    }

    fn finish(&mut self, result: GameResult) {
        self.phase = Phase::Finished;
        self.waiting.clear();
        self.reports.clear();
        self.result = Some(result);
    }

    /// The pool, players and result to rate, once a ranked game ends undisputed.
    pub fn rated(&self) -> Option<(&str, &[u64], &GameResult)> {
        match (&self.ranked, &self.result) {
            (Some(_), Some(GameResult::Disputed { .. })) | (None, _) | (_, None) => None,
            (Some(pool), Some(result)) => Some((pool.as_str(), self.players.as_slice(), result)),
        }
    }

    // --- Views ------------------------------------------------------------------------

    pub fn view(&self, reader: u64) -> View<'_> {
        let mut state = self.state.clone();
        if self.phase != Phase::Lobby {
            let reveal = self.phase != Phase::Playing && self.rules().reveal_at_end != Some(false);
            state.extend(self.hidden.public_view(reveal));
        }
        View {
            key: &self.key,
            game: &self.game,
            name: &self.name,
            visibility: self.visibility,
            code: self.is_member(reader).then_some(self.code.as_str()),
            host: self.host,
            phase: self.phase,
            players: &self.players,
            spectators: &self.spectators,
            invited: &self.invited,
            ready: &self.ready,
            turn: self.turn(),
            waiting: &self.waiting,
            min_players: self.min_players,
            max_players: self.max_players,
            allow_spectators: self.allow_spectators,
            config: &self.config,
            moves: &self.moves,
            state,
            result: self.result.as_ref(),
            ranked: self.ranked.as_deref(),
            resigned: &self.resigned,
        }
    }

    /// The reader's own hidden view: empty for anyone without a seat.
    pub fn private_view(&self, reader: u64) -> PrivateView {
        if self.is_player(reader) {
            self.hidden.private_view(reader)
        } else {
            PrivateView::default()
        }
    }

    pub fn summary(&self) -> Summary {
        Summary {
            key: self.key.clone(),
            game: self.game.clone(),
            name: self.name.clone(),
            visibility: self.visibility,
            host: self.host,
            phase: self.phase,
            players: self
                .players
                .iter()
                .filter(|p| !self.gone.contains(p))
                .count(),
            max_players: self.max_players,
            spectators: self.spectators.len(),
            ranked: self.ranked.clone(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ckx_sdk::kit::error_code;
    use ckx_sdk::serde_json::json;

    fn rng() -> SecureRng {
        SecureRng::new(b"test secret", "room", 0)
    }

    fn options(visibility: Visibility, max_players: usize, config: Value) -> Options {
        Options {
            game: "test".into(),
            name: String::new(),
            visibility,
            max_players: Some(max_players),
            min_players: None,
            spectators: None,
            ranked: Some("test:ranked".into()),
            config: Some(config),
            host: Some(1),
            code: "ABC234".into(),
            directory: "main".into(),
            reserved: Vec::new(),
        }
    }

    /// A public room with players 1..=n seated, ready and started.
    fn playing(n: u64) -> Room {
        let mut room = Room::open("k", options(Visibility::Public, n as usize, json!({}))).unwrap();
        for p in 2..=n {
            room.join(p, None).unwrap();
        }
        for p in 1..=n {
            room.set_ready(p, true).unwrap();
        }
        room.start(1, &mut rng()).unwrap();
        room
    }

    fn code_of(result: Result<()>) -> Option<String> {
        result
            .err()
            .and_then(|Error(why)| error_code(&why).map(|(c, _)| c.to_string()))
    }

    fn play(room: &mut Room, player: u64) -> Result<BTreeSet<u64>> {
        room.act(
            player,
            Act {
                action: json!("m"),
                state: None,
                next: None,
                ops: Vec::new(),
                private: BTreeMap::new(),
            },
            &mut rng(),
            0,
        )
    }

    #[test]
    fn a_private_room_takes_invited_players_or_the_code() {
        let mut room = Room::open("k", options(Visibility::Private, 3, json!({}))).unwrap();
        assert_eq!(
            code_of(room.join(2, None)).as_deref(),
            Some(codes::FORBIDDEN)
        );
        assert!(!room.may_read(2, None));
        room.invite(1, 2, Role::Player).unwrap();
        assert!(room.may_read(2, None));
        room.join(2, None).unwrap();
        assert!(room.invited.is_empty(), "the invite is used up");
        room.join(3, Some("abc234")).unwrap();
        assert_eq!(
            code_of(room.join(4, Some("ABC234"))).as_deref(),
            Some(codes::FULL)
        );
        assert_eq!(room.view(4).code, None, "only members see the code");
        assert_eq!(room.view(3).code, Some("ABC234"));
    }

    #[test]
    fn spectators_follow_the_rooms_policy() {
        let mut room = Room::open("k", options(Visibility::Private, 2, json!({}))).unwrap();
        assert_eq!(
            room.allow_spectators,
            Spectators::Invited,
            "the private default"
        );
        assert_eq!(
            code_of(room.spectate(5, None)).as_deref(),
            Some(codes::FORBIDDEN)
        );
        room.invite(1, 5, Role::Spectator).unwrap();
        room.spectate(5, None).unwrap();
        room.configure(
            1,
            Configure {
                spectators: Some(Spectators::Nobody),
                ..Default::default()
            },
        )
        .unwrap();
        assert_eq!(
            code_of(room.spectate(6, Some("ABC234"))).as_deref(),
            Some(codes::FORBIDDEN)
        );
    }

    #[test]
    fn the_host_starts_when_everyone_is_ready_and_turns_go_round() {
        let mut room = Room::open("k", options(Visibility::Public, 3, json!({}))).unwrap();
        room.join(2, None).unwrap();
        assert_eq!(
            code_of(room.start(2, &mut rng())).as_deref(),
            Some(codes::FORBIDDEN)
        );
        assert_eq!(
            code_of(room.start(1, &mut rng())).as_deref(),
            Some(codes::NOT_READY)
        );
        room.set_ready(1, true).unwrap();
        room.set_ready(2, true).unwrap();
        room.start(1, &mut rng()).unwrap();
        assert_eq!(code_of(room.join(3, None)).as_deref(), Some(codes::STARTED));
        assert_eq!(room.turn(), Some(1));
        assert_eq!(
            code_of(play(&mut room, 2).map(|_| ())).as_deref(),
            Some(codes::NOT_YOUR_TURN)
        );
        play(&mut room, 1).unwrap();
        assert_eq!(room.turn(), Some(2));
        play(&mut room, 2).unwrap();
        assert_eq!((room.turn(), room.moves.len()), (Some(1), 2));
    }

    #[test]
    fn a_move_sets_the_state_and_may_pass_the_turn_to_anyone_seated() {
        let mut room = playing(3);
        let act = Act {
            action: json!({"to": "e4"}),
            state: Some(json!({"board": "x"})),
            next: Some(Next::One(3)),
            ops: Vec::new(),
            private: BTreeMap::new(),
        };
        room.act(1, act, &mut rng(), 9).unwrap();
        assert_eq!((room.turn(), &room.state["board"]), (Some(3), &json!("x")));
        let bad = Act {
            action: json!(1),
            state: Some(json!(5)),
            next: None,
            ops: Vec::new(),
            private: BTreeMap::new(),
        };
        assert_eq!(
            code_of(room.act(3, bad, &mut rng(), 9).map(|_| ())).as_deref(),
            Some(codes::BAD_REQUEST)
        );
    }

    #[test]
    fn piles_are_dealt_at_start_and_shown_in_state() {
        let config = json!({"piles": {
            "deck": {"visibility": "secret", "items": ["a", "b", "c"]},
            "hand": {"visibility": "owner", "per_player": true}
        }});
        let mut room = Room::open("k", options(Visibility::Public, 2, config)).unwrap();
        room.join(2, None).unwrap();
        room.set_ready(1, true).unwrap();
        room.set_ready(2, true).unwrap();
        room.start(1, &mut rng()).unwrap();
        let ops = vec![Op::Move {
            from: "deck".into(),
            to: "hand".into(),
            count: Some(1),
            items: None,
            top: true,
        }];
        let private = BTreeMap::from([("2".to_string(), json!("spy"))]);
        let touched = room
            .act(
                1,
                Act {
                    action: json!("draw"),
                    state: None,
                    next: None,
                    ops,
                    private,
                },
                &mut rng(),
                0,
            )
            .unwrap();
        assert_eq!(touched, BTreeSet::from([1, 2]));
        assert_eq!(room.private_view(1).piles["hand:1"].len(), 1);
        assert_eq!(room.private_view(2).data, json!("spy"));
        assert_eq!(room.private_view(9), PrivateView::default());
        let view = ckx_sdk::serde_json::to_value(room.view(9)).unwrap();
        assert_eq!(
            view["state"]["pile_sizes"],
            json!({"deck": 2, "hand:1": 1, "hand:2": 0})
        );
        assert!(view["state"].get("final").is_none());
        room.resign(2, 0).unwrap();
        let view = ckx_sdk::serde_json::to_value(room.view(9)).unwrap();
        assert_eq!(
            view["state"]["final"]["private"]["2"],
            json!("spy"),
            "everything shows at the end"
        );
    }

    #[test]
    fn the_same_reports_stand_and_different_ones_are_disputed() {
        let mut room = playing(2);
        room.report(1, GameResult::Winner { winner: 2 }).unwrap();
        assert_eq!(room.phase, Phase::Playing, "waits for the other player");
        room.report(2, GameResult::Winner { winner: 2 }).unwrap();
        assert_eq!(
            (room.phase, room.rated().is_some()),
            (Phase::Finished, true)
        );
        assert_eq!(
            code_of(room.report(1, GameResult::Draw { draw: true })).as_deref(),
            Some(codes::CONFLICT)
        );

        let mut room = playing(2);
        room.report(1, GameResult::Winner { winner: 1 }).unwrap();
        room.report(2, GameResult::Winner { winner: 2 }).unwrap();
        assert_eq!(room.result, Some(GameResult::Disputed { disputed: true }));
        assert!(room.rated().is_none(), "a disputed game is not rated");
    }

    #[test]
    fn resigning_and_leaving_end_a_duel_at_once() {
        let mut room = playing(2);
        room.leave(1, 0).unwrap();
        assert_eq!(room.result, Some(GameResult::Winner { winner: 2 }));
        assert_eq!(room.host, Some(2));
        room.leave(2, 0).unwrap();
        assert!(room.is_empty());
    }

    #[test]
    fn in_a_bigger_game_the_others_play_on_and_the_last_one_wins() {
        let mut room = playing(3);
        room.time_out(0).unwrap();
        assert_eq!(
            (room.phase, room.turn()),
            (Phase::Playing, Some(2)),
            "1 ran out of time and resigned"
        );
        play(&mut room, 2).unwrap();
        assert_eq!(room.turn(), Some(3), "the resigned seat is skipped");
        room.resign(3, 0).unwrap();
        assert_eq!(
            room.result,
            Some(GameResult::Ranking {
                ranking: vec![2, 3, 1]
            })
        );
    }

    #[test]
    fn the_move_log_says_where_each_player_left() {
        let mut room = playing(4);
        play(&mut room, 1).unwrap();
        room.resign(3, 10).unwrap();
        play(&mut room, 2).unwrap();
        room.leave(4, 20).unwrap();
        let log: Vec<(u64, bool)> = room.moves.iter().map(|m| (m.player, m.resigned)).collect();
        assert_eq!(log, vec![(1, false), (3, true), (2, false), (4, true)]);
        assert_eq!(room.turn(), Some(1), "3 and 4 are skipped");

        let entry = serde_json::to_value(&room.moves[1]).unwrap();
        assert_eq!(entry, json!({"player": 3, "at": 10, "resigned": true}));
        let played = serde_json::to_value(&room.moves[0]).unwrap();
        assert_eq!(played, json!({"player": 1, "move": "m", "at": 0}));
    }

    #[test]
    fn a_player_resigns_even_at_the_move_limit() {
        let mut room = playing(3);
        room.moves = vec![room_move(); MOVES_MAX];
        assert_eq!(
            code_of(play(&mut room, 1).map(|_| ())),
            Some(codes::LIMIT.to_string())
        );
        room.resign(1, 0).unwrap();
        assert_eq!(room.moves.len(), MOVES_MAX + 1);
    }

    fn room_move() -> Move {
        Move {
            player: 1,
            action: json!("m"),
            at: 0,
            resigned: false,
            rolls: Vec::new(),
            revealed: Vec::new(),
        }
    }

    fn act_with_next(room: &mut Room, player: u64, next: Option<Next>) -> Result<()> {
        let act = Act {
            action: json!("m"),
            state: None,
            next,
            ops: Vec::new(),
            private: BTreeMap::new(),
        };
        room.act(player, act, &mut rng(), 0).map(|_| ())
    }

    #[test]
    fn several_players_may_move_at_once_each_once_in_any_order() {
        let mut room = playing(3);
        act_with_next(&mut room, 1, Some(Next::Many(vec![2, 3, 2, 9]))).unwrap();
        assert_eq!(room.waiting, vec![2, 3], "only seated players, each once");
        assert_eq!(
            code_of(act_with_next(&mut room, 1, None)).as_deref(),
            Some(codes::NOT_YOUR_TURN)
        );
        let early = act_with_next(&mut room, 3, Some(Next::One(1)));
        assert_eq!(
            code_of(early).as_deref(),
            Some(codes::BAD_REQUEST),
            "2 is still to move"
        );
        act_with_next(&mut room, 3, None).unwrap();
        assert_eq!(
            code_of(act_with_next(&mut room, 3, None)).as_deref(),
            Some(codes::NOT_YOUR_TURN),
            "once each"
        );
        act_with_next(&mut room, 2, Some(Next::One(1))).unwrap();
        assert_eq!(room.waiting, vec![1]);
    }

    #[test]
    fn when_time_runs_out_everyone_still_waiting_resigns() {
        let mut room = playing(3);
        act_with_next(&mut room, 1, Some(Next::Many(vec![2, 3]))).unwrap();
        room.time_out(0).unwrap();
        assert_eq!(
            room.result,
            Some(GameResult::Ranking {
                ranking: vec![1, 3, 2]
            })
        );
    }

    #[test]
    fn a_team_result_stands_whatever_order_its_players_are_named_in() {
        let mut room = playing(4);
        for (player, winners) in [
            (1, vec![1, 3]),
            (2, vec![3, 1]),
            (3, vec![1, 3]),
            (4, vec![3, 1]),
        ] {
            room.report(player, GameResult::Winners { winners })
                .unwrap();
        }
        assert_eq!(
            room.result,
            Some(GameResult::Winners {
                winners: vec![1, 3]
            })
        );
        let mut room = playing(2);
        let twice = room.report(
            1,
            GameResult::Winners {
                winners: vec![1, 1],
            },
        );
        assert_eq!(code_of(twice).as_deref(), Some(codes::BAD_REQUEST));
    }

    #[test]
    fn players_in_a_game_cannot_be_kicked() {
        let mut room = playing(2);
        assert_eq!(code_of(room.kick(1, 2)).as_deref(), Some(codes::FORBIDDEN));
    }

    #[test]
    fn a_reserved_room_seats_only_its_players() {
        let mut o = options(Visibility::Public, 2, json!({}));
        o.host = None;
        o.reserved = vec![7, 8];
        let mut room = Room::open("k", o).unwrap();
        assert_eq!(
            code_of(room.join(1, None)).as_deref(),
            Some(codes::RESERVED)
        );
        room.join(8, None).unwrap();
        assert_eq!(room.host, Some(8));
        room.set_ready(8, true).unwrap();
        assert_eq!(
            code_of(room.start(8, &mut rng())).as_deref(),
            Some("too_few_players")
        );
    }
}
