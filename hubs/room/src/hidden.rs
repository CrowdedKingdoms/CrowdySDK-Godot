//! Hidden information, kept by the hub without knowing any game's rules.
//!
//! - **Piles** are named lists of items (cards, tiles, roles: any hub data).
//! - **Counters** are named whole numbers (gold, wood, victory points).
//!
//! Each is `secret` (nobody reads it: a deck), `owner` (one player reads it: a hand), or
//! `public`. Declared `per_player`, there is one per player, named `<name>:<player id>`
//! (`hand:17`); in an op, the bare name (`hand`) means the caller's own.
//!
//! A move changes them with ops, applied in order, all or none. The hub draws every random
//! number itself (shuffles, dice), so no player ever knows one before it is used.
//!
//! A pile declared `writable` also takes new items a player makes up (`put`): a sealed bid,
//! a secret order, a hidden choice, which the player later reveals.

use std::collections::{BTreeMap, BTreeSet};

use ckx_sdk::kit::{self, codes};
use ckx_sdk::prelude::*;
use ckx_sdk::serde_json::{Map, Value};

use crate::secure_rng::SecureRng;

/// The most piles or counters a game may declare.
const DECLARED_MAX: usize = 64;
/// The most items a pile may hold.
const ITEMS_MAX: usize = 1_000;
/// The most dice one roll throws, and the most sides a die has.
const DICE_MAX: u32 = 100;
const SIDES_MAX: u32 = 1_000;

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Visibility {
    Secret,
    Owner,
    Public,
}

/// A pile as the game declares it in `config.piles`.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub struct PileSpec {
    pub visibility: Visibility,
    /// What the pile holds at the start (each player's copy, for a per-player pile).
    #[serde(default)]
    pub items: Vec<Value>,
    #[serde(default)]
    pub per_player: bool,
    /// Players may `put` new items in it: in their own, or in a public one.
    #[serde(default)]
    pub writable: bool,
}

/// A counter as the game declares it in `config.counters`.
#[derive(Deserialize, Clone, Debug, PartialEq)]
pub struct CounterSpec {
    pub visibility: Visibility,
    #[serde(default)]
    pub start: i64,
    /// No op may take the counter below this.
    #[serde(default)]
    pub min: i64,
    #[serde(default)]
    pub per_player: bool,
}

/// Everything hidden a game declares: `config.piles` and `config.counters`.
#[derive(Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(default)]
pub struct Specs {
    pub piles: BTreeMap<String, PileSpec>,
    pub counters: BTreeMap<String, CounterSpec>,
}

impl Specs {
    /// Checks the declarations when the room opens or is configured.
    pub fn check(&self) -> Result<()> {
        if self.piles.len() > DECLARED_MAX || self.counters.len() > DECLARED_MAX {
            return Err(bad(format!(
                "a game declares at most {DECLARED_MAX} piles and {DECLARED_MAX} counters"
            )));
        }
        let mut names = self.piles.keys().chain(self.counters.keys());
        if let Some(name) = names.find(|n| n.is_empty() || n.contains(':')) {
            return Err(bad(format!("`{name}`: a name is not empty and has no `:`")));
        }
        if let Some(name) = self.piles.keys().find(|n| self.counters.contains_key(*n)) {
            return Err(bad(format!("`{name}` is both a pile and a counter")));
        }
        let owner_alone = |v: Visibility, per_player: bool| v == Visibility::Owner && !per_player;
        if self
            .piles
            .values()
            .any(|p| owner_alone(p.visibility, p.per_player))
            || self
                .counters
                .values()
                .any(|c| owner_alone(c.visibility, c.per_player))
        {
            return Err(bad(
                "an `owner` pile or counter is `per_player`: each player owns their own",
            ));
        }
        if self.piles.values().any(|p| p.items.len() > ITEMS_MAX) {
            return Err(bad(format!("a pile holds at most {ITEMS_MAX} items")));
        }
        if self.counters.values().any(|c| c.start < c.min) {
            return Err(bad("a counter starts at or above its `min`"));
        }
        Ok(())
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Pile {
    pub visibility: Visibility,
    pub owner: Option<u64>,
    /// The last item is the top.
    pub items: Vec<Value>,
    pub writable: bool,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Counter {
    pub visibility: Visibility,
    pub owner: Option<u64>,
    pub value: i64,
    pub min: i64,
}

/// One change to the hidden information, as `act`'s `ops` lists them.
#[derive(Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Op {
    /// Puts a pile in a new random order.
    Shuffle { pile: String },
    /// Moves `count` items from the top of `from`, or the named `items` from a pile the caller
    /// can read, onto the top of `to` (or its bottom, with `top: false`).
    Move {
        from: String,
        to: String,
        count: Option<usize>,
        items: Option<Vec<Value>>,
        #[serde(default = "on_top")]
        top: bool,
    },
    /// Adds new items to the top of a `writable` pile: the caller's own, or a public one.
    Put { pile: String, items: Vec<Value> },
    /// Shows items of the caller's own pile to everyone (all of it without `items`).
    Reveal {
        pile: String,
        items: Option<Vec<Value>>,
    },
    /// Throws `dice` dice of `sides` sides. The numbers are public, or go into the pile `to`:
    /// the caller's own hand (a hidden roll), or any pile by its full name (`cup:17`: hidden
    /// dice rolled for another player).
    Roll {
        dice: u32,
        sides: u32,
        to: Option<String>,
    },
    /// Adds `amount` (less than 0 takes away) to a counter.
    Add { counter: String, amount: i64 },
    /// Moves `amount` from one counter to another.
    Transfer {
        from: String,
        to: String,
        amount: i64,
    },
}

fn on_top() -> bool {
    true
}

/// Items a player showed everyone.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Reveal {
    pub player: u64,
    pub pile: String,
    pub items: Vec<Value>,
}

/// What a list of ops did beyond changing the hidden state.
#[derive(Debug, Default, PartialEq)]
pub struct Effects {
    /// The public rolls, one list of numbers per `roll` op.
    pub rolls: Vec<Vec<u32>>,
    pub revealed: Vec<Reveal>,
    /// The players whose own view changed.
    pub touched: BTreeSet<u64>,
}

/// A player's own view: what `private` answers.
#[derive(Serialize, Deserialize, Debug, Default, PartialEq)]
pub struct PrivateView {
    pub piles: BTreeMap<String, Vec<Value>>,
    pub counters: BTreeMap<String, i64>,
    pub data: Value,
}

/// The piles, counters and private data of one game.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
pub struct Hidden {
    pub piles: BTreeMap<String, Pile>,
    pub counters: BTreeMap<String, Counter>,
    /// Each player's private data (a secret role), set by `act`'s `private`.
    pub data: BTreeMap<u64, Value>,
}

fn bad(text: impl std::fmt::Display) -> Error {
    kit::error(codes::BAD_REQUEST, text)
}

/// Shuffles `items` in place (Fisher-Yates), with numbers nobody can predict.
pub fn shuffle<T>(items: &mut [T], rng: &mut SecureRng) {
    for i in (1..items.len()).rev() {
        let j = rng.below(i as u64 + 1) as usize;
        items.swap(i, j);
    }
}

impl Hidden {
    /// The game's piles and counters as the game starts: per-player ones made for `players`,
    /// secret piles shuffled.
    pub fn deal(specs: &Specs, players: &[u64], rng: &mut SecureRng) -> Self {
        let mut hidden = Hidden::default();
        for (name, spec) in &specs.piles {
            for (name, owner) in instances(name, spec.per_player, players) {
                let mut items = spec.items.clone();
                if spec.visibility == Visibility::Secret {
                    shuffle(&mut items, rng);
                }
                hidden.piles.insert(
                    name,
                    Pile {
                        visibility: spec.visibility,
                        owner,
                        items,
                        writable: spec.writable,
                    },
                );
            }
        }
        for (name, spec) in &specs.counters {
            for (name, owner) in instances(name, spec.per_player, players) {
                hidden.counters.insert(
                    name,
                    Counter {
                        visibility: spec.visibility,
                        owner,
                        value: spec.start,
                        min: spec.min,
                    },
                );
            }
        }
        hidden
    }

    /// Applies `ops` for `caller`, in order: all of them, or none when one cannot apply.
    pub fn apply(&mut self, caller: u64, ops: &[Op], rng: &mut SecureRng) -> Result<Effects> {
        let mut next = self.clone();
        let mut effects = Effects::default();
        for (i, op) in ops.iter().enumerate() {
            next.apply_one(caller, op, rng, &mut effects)
                .map_err(|Error(why)| match kit::error_code(&why) {
                    Some((code, text)) => kit::error(code, format!("op {i}: {text}")),
                    None => Error(why),
                })?;
        }
        *self = next;
        Ok(effects)
    }

    fn apply_one(
        &mut self,
        caller: u64,
        op: &Op,
        rng: &mut SecureRng,
        effects: &mut Effects,
    ) -> Result<()> {
        match op {
            Op::Shuffle { pile } => {
                let name = self.pile_name(pile, caller)?;
                let pile = self.piles.get_mut(&name).expect("named above");
                shuffle(&mut pile.items, rng);
                effects.touch(pile.visibility, pile.owner);
            }
            Op::Move {
                from,
                to,
                count,
                items,
                top,
            } => {
                let from = self.pile_name(from, caller)?;
                let to = self.pile_name(to, caller)?;
                let moved = match (count, items) {
                    (Some(count), None) => self.take_top(&from, *count)?,
                    (None, Some(items)) => self.take_items(&from, items, caller)?,
                    _ => return Err(bad("a move takes either `count` or `items`")),
                };
                let source = &self.piles[&from];
                effects.touch(source.visibility, source.owner);
                let target = self.piles.get_mut(&to).expect("named above");
                if target.items.len() + moved.len() > ITEMS_MAX {
                    return Err(kit::error(
                        codes::LIMIT,
                        format!("a pile holds at most {ITEMS_MAX} items"),
                    ));
                }
                if *top {
                    target.items.extend(moved);
                } else {
                    let below = std::mem::replace(&mut target.items, moved);
                    target.items.extend(below);
                }
                effects.touch(target.visibility, target.owner);
            }
            Op::Reveal { pile, items } => {
                let name = self.pile_name(pile, caller)?;
                let pile = &self.piles[&name];
                if pile.owner != Some(caller) {
                    return Err(kit::error(
                        codes::FORBIDDEN,
                        format!("`{name}` is not yours to reveal"),
                    ));
                }
                let shown = match items {
                    Some(items) => {
                        if let Some(missing) = missing_from(&pile.items, items) {
                            return Err(kit::error(
                                codes::NOT_FOUND,
                                format!("`{name}` has no {missing}"),
                            ));
                        }
                        items.clone()
                    }
                    None => pile.items.clone(),
                };
                effects.revealed.push(Reveal {
                    player: caller,
                    pile: name,
                    items: shown,
                });
            }
            Op::Put { pile, items } => {
                let name = self.pile_name(pile, caller)?;
                let pile = self.piles.get_mut(&name).expect("named above");
                let yours = pile.owner == Some(caller) || pile.visibility == Visibility::Public;
                if !pile.writable || !yours {
                    return Err(kit::error(
                        codes::FORBIDDEN,
                        format!("`{name}` does not take new items from you"),
                    ));
                }
                if pile.items.len() + items.len() > ITEMS_MAX {
                    return Err(kit::error(
                        codes::LIMIT,
                        format!("a pile holds at most {ITEMS_MAX} items"),
                    ));
                }
                pile.items.extend(items.iter().cloned());
                effects.touch(pile.visibility, pile.owner);
            }
            Op::Roll { dice, sides, to } => {
                if !(1..=DICE_MAX).contains(dice) || !(2..=SIDES_MAX).contains(sides) {
                    return Err(bad(format!(
                        "a roll is 1 to {DICE_MAX} dice of 2 to {SIDES_MAX} sides"
                    )));
                }
                let rolled: Vec<u32> = (0..*dice)
                    .map(|_| rng.below(u64::from(*sides)) as u32 + 1)
                    .collect();
                match to {
                    Some(to) => {
                        let name = self.pile_name(to, caller)?;
                        let pile = self.piles.get_mut(&name).expect("named above");
                        if pile.items.len() + rolled.len() > ITEMS_MAX {
                            return Err(kit::error(
                                codes::LIMIT,
                                format!("a pile holds at most {ITEMS_MAX} items"),
                            ));
                        }
                        pile.items.extend(rolled.into_iter().map(Value::from));
                        effects.touch(pile.visibility, pile.owner);
                    }
                    None => effects.rolls.push(rolled),
                }
            }
            Op::Add { counter, amount } => {
                let name = self.counter_name(counter, caller)?;
                self.add(&name, *amount, effects)?;
            }
            Op::Transfer { from, to, amount } => {
                if *amount <= 0 {
                    return Err(bad("a transfer moves more than 0"));
                }
                let from = self.counter_name(from, caller)?;
                let to = self.counter_name(to, caller)?;
                self.add(&from, -amount, effects)?;
                self.add(&to, *amount, effects)?;
            }
        }
        Ok(())
    }

    /// The pile an op names: the exact name, or the caller's own of a per-player pile.
    fn pile_name(&self, name: &str, caller: u64) -> Result<String> {
        resolve(name, caller, |n| self.piles.contains_key(n))
            .ok_or_else(|| kit::error(codes::NOT_FOUND, format!("no pile `{name}`")))
    }

    fn counter_name(&self, name: &str, caller: u64) -> Result<String> {
        resolve(name, caller, |n| self.counters.contains_key(n))
            .ok_or_else(|| kit::error(codes::NOT_FOUND, format!("no counter `{name}`")))
    }

    /// Takes `count` items off the top of a pile: any pile, read or not (a draw from the deck,
    /// a card taken blind from another player's hand).
    fn take_top(&mut self, name: &str, count: usize) -> Result<Vec<Value>> {
        let pile = self.piles.get_mut(name).expect("named by the caller");
        if count > pile.items.len() {
            return Err(kit::error(
                codes::EMPTY,
                format!("`{name}` has {} items, not {count}", pile.items.len()),
            ));
        }
        let from = pile.items.len() - count;
        Ok(pile.items.split_off(from))
    }

    /// Takes the named items out of a pile the caller can read.
    fn take_items(&mut self, name: &str, items: &[Value], caller: u64) -> Result<Vec<Value>> {
        let pile = self.piles.get_mut(name).expect("named by the caller");
        if !can_read(pile.visibility, pile.owner, caller) {
            return Err(kit::error(
                codes::FORBIDDEN,
                format!("`{name}` is hidden from you: take from its top with `count`"),
            ));
        }
        if let Some(missing) = missing_from(&pile.items, items) {
            return Err(kit::error(
                codes::NOT_FOUND,
                format!("`{name}` has no {missing}"),
            ));
        }
        for item in items {
            let at = pile
                .items
                .iter()
                .position(|i| i == item)
                .expect("checked above");
            pile.items.remove(at);
        }
        Ok(items.to_vec())
    }

    fn add(&mut self, name: &str, amount: i64, effects: &mut Effects) -> Result<()> {
        let counter = self.counters.get_mut(name).expect("named by the caller");
        let value = counter
            .value
            .checked_add(amount)
            .ok_or_else(|| bad("the counter would overflow"))?;
        if value < counter.min {
            return Err(kit::error(
                codes::INSUFFICIENT,
                format!("`{name}` cannot go below {}", counter.min),
            ));
        }
        counter.value = value;
        effects.touch(counter.visibility, counter.owner);
        Ok(())
    }

    /// Sets players' private data.
    pub fn set_data(&mut self, data: BTreeMap<u64, Value>, effects: &mut Effects) {
        for (player, value) in data {
            self.data.insert(player, value);
            effects.touched.insert(player);
        }
    }

    pub fn private_view(&self, player: u64) -> PrivateView {
        let own =
            |owner: Option<u64>, v: Visibility| v == Visibility::Owner && owner == Some(player);
        PrivateView {
            piles: self
                .piles
                .iter()
                .filter(|(_, p)| own(p.owner, p.visibility))
                .map(|(n, p)| (n.clone(), p.items.clone()))
                .collect(),
            counters: self
                .counters
                .iter()
                .filter(|(_, c)| own(c.owner, c.visibility))
                .map(|(n, c)| (n.clone(), c.value))
                .collect(),
            data: self.data.get(&player).cloned().unwrap_or(Value::Null),
        }
    }

    /// What everyone sees, merged into the room's `state`: public piles and counters, and the
    /// size of every pile. At the end (`reveal`), everything, as `final`.
    pub fn public_view(&self, reveal: bool) -> Map<String, Value> {
        let mut view = Map::new();
        let public = |v: Visibility| v == Visibility::Public;
        let piles: Map<String, Value> = self
            .piles
            .iter()
            .filter(|(_, p)| public(p.visibility))
            .map(|(n, p)| (n.clone(), Value::from(p.items.clone())))
            .collect();
        let sizes: Map<String, Value> = self
            .piles
            .iter()
            .map(|(n, p)| (n.clone(), Value::from(p.items.len())))
            .collect();
        let counters: Map<String, Value> = self
            .counters
            .iter()
            .filter(|(_, c)| public(c.visibility))
            .map(|(n, c)| (n.clone(), Value::from(c.value)))
            .collect();
        view.insert("piles".into(), Value::Object(piles));
        view.insert("pile_sizes".into(), Value::Object(sizes));
        view.insert("counters".into(), Value::Object(counters));
        if reveal {
            let mut all = Map::new();
            all.insert(
                "piles".into(),
                self.piles
                    .iter()
                    .map(|(n, p)| (n.clone(), Value::from(p.items.clone())))
                    .collect(),
            );
            all.insert(
                "counters".into(),
                self.counters
                    .iter()
                    .map(|(n, c)| (n.clone(), Value::from(c.value)))
                    .collect(),
            );
            all.insert(
                "private".into(),
                self.data
                    .iter()
                    .map(|(p, d)| (p.to_string(), d.clone()))
                    .collect(),
            );
            view.insert("final".into(), Value::Object(all));
        }
        view
    }
}

impl Effects {
    /// Notes that a pile or counter changed: its owner's own view changed with it.
    fn touch(&mut self, visibility: Visibility, owner: Option<u64>) {
        if let (Visibility::Owner, Some(owner)) = (visibility, owner) {
            self.touched.insert(owner);
        }
    }
}

/// The names one declaration makes: itself, or one per player with its owner.
fn instances(name: &str, per_player: bool, players: &[u64]) -> Vec<(String, Option<u64>)> {
    if per_player {
        players
            .iter()
            .map(|p| (format!("{name}:{p}"), Some(*p)))
            .collect()
    } else {
        vec![(name.to_string(), None)]
    }
}

fn resolve(name: &str, caller: u64, exists: impl Fn(&str) -> bool) -> Option<String> {
    if exists(name) {
        return Some(name.to_string());
    }
    let own = format!("{name}:{caller}");
    exists(&own).then_some(own)
}

fn can_read(visibility: Visibility, owner: Option<u64>, player: u64) -> bool {
    match visibility {
        Visibility::Public => true,
        Visibility::Owner => owner == Some(player),
        Visibility::Secret => false,
    }
}

/// The first of `wanted` that `items` does not hold (counting repeats), if any.
fn missing_from(items: &[Value], wanted: &[Value]) -> Option<Value> {
    let mut left = items.to_vec();
    for w in wanted {
        match left.iter().position(|i| i == w) {
            Some(at) => {
                left.remove(at);
            }
            None => return Some(w.clone()),
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use ckx_sdk::kit::error_code;
    use ckx_sdk::serde_json::json;

    fn rng() -> SecureRng {
        SecureRng::new(b"test secret", "room", 0)
    }

    fn specs(config: Value) -> Specs {
        ckx_sdk::serde_json::from_value(config).unwrap()
    }

    /// A deck of 1 to 10, a hand each, a discard pile; gold each, hidden; a public pot.
    fn table() -> Hidden {
        let s = specs(json!({
            "piles": {
                "deck": {"visibility": "secret", "items": [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]},
                "hand": {"visibility": "owner", "per_player": true},
                "discard": {"visibility": "public"}
            },
            "counters": {
                "gold": {"visibility": "owner", "per_player": true, "start": 5},
                "pot": {"visibility": "public"}
            }
        }));
        s.check().unwrap();
        Hidden::deal(&s, &[1, 2], &mut rng())
    }

    fn code(result: Result<Effects>) -> Option<String> {
        result
            .err()
            .and_then(|Error(why)| error_code(&why).map(|(c, _)| c.to_string()))
    }

    #[test]
    fn declarations_are_checked() {
        for bad in [
            json!({"piles": {"a:b": {"visibility": "public"}}}),
            json!({"piles": {"hand": {"visibility": "owner"}}}),
            json!({"piles": {"x": {"visibility": "public"}}, "counters": {"x": {"visibility": "public"}}}),
            json!({"counters": {"hp": {"visibility": "public", "start": -1}}}),
        ] {
            assert!(specs(bad.clone()).check().is_err(), "{bad}");
        }
    }

    #[test]
    fn dealing_makes_a_pile_per_player_and_shuffles_the_deck() {
        let t = table();
        assert!(t.piles.contains_key("hand:1") && t.piles.contains_key("hand:2"));
        let mut deck: Vec<i64> = t.piles["deck"]
            .items
            .iter()
            .map(|v| v.as_i64().unwrap())
            .collect();
        assert_ne!(deck, (1..=10).collect::<Vec<_>>(), "shuffled");
        deck.sort_unstable();
        assert_eq!(deck, (1..=10).collect::<Vec<_>>(), "the same cards");
        assert_eq!(t.counters["gold:2"].value, 5);
    }

    #[test]
    fn a_sealed_choice_goes_only_into_the_callers_own_writable_pile() {
        let s = specs(json!({"piles": {
            "choice": {"visibility": "owner", "per_player": true, "writable": true},
            "hand": {"visibility": "owner", "per_player": true}
        }}));
        let mut t = Hidden::deal(&s, &[1, 2], &mut rng());
        let put = |pile: &str| Op::Put {
            pile: pile.into(),
            items: vec![json!("rock")],
        };
        let fx = t.apply(1, &[put("choice")], &mut rng()).unwrap();
        assert_eq!(fx.touched, BTreeSet::from([1]));
        assert_eq!(t.private_view(1).piles["choice:1"], vec![json!("rock")]);
        assert_eq!(
            code(t.apply(2, &[put("choice:1")], &mut rng())).as_deref(),
            Some(codes::FORBIDDEN),
            "another player's pile"
        );
        assert_eq!(
            code(t.apply(1, &[put("hand")], &mut rng())).as_deref(),
            Some(codes::FORBIDDEN),
            "not writable: no making up cards"
        );
    }

    #[test]
    fn a_draw_goes_to_the_callers_hand_and_only_they_see_it() {
        let mut t = table();
        let top = t.piles["deck"].items.last().cloned().unwrap();
        let fx = t
            .apply(
                1,
                &[Op::Move {
                    from: "deck".into(),
                    to: "hand".into(),
                    count: Some(1),
                    items: None,
                    top: true,
                }],
                &mut rng(),
            )
            .unwrap();
        assert_eq!(fx.touched, BTreeSet::from([1]));
        assert_eq!(t.private_view(1).piles["hand:1"], vec![top]);
        assert!(t.private_view(2).piles["hand:2"].is_empty());
        let public = t.public_view(false);
        assert_eq!(public["pile_sizes"]["deck"], json!(9));
        assert!(public["piles"].get("hand:1").is_none() && public.get("final").is_none());
    }

    #[test]
    fn named_items_come_only_from_piles_the_caller_reads() {
        let mut t = table();
        let take = |pile: &str, item: i64| Op::Move {
            from: pile.into(),
            to: "discard".into(),
            count: None,
            items: Some(vec![json!(item)]),
            top: true,
        };
        assert_eq!(
            code(t.apply(1, &[take("deck", 3)], &mut rng())).as_deref(),
            Some(codes::FORBIDDEN)
        );
        t.apply(
            1,
            &[Op::Move {
                from: "deck".into(),
                to: "hand".into(),
                count: Some(10),
                items: None,
                top: true,
            }],
            &mut rng(),
        )
        .unwrap();
        assert_eq!(
            code(t.apply(2, &[take("hand:1", 3)], &mut rng())).as_deref(),
            Some(codes::FORBIDDEN),
            "another's hand"
        );
        t.apply(1, &[take("hand", 3)], &mut rng()).unwrap();
        assert_eq!(t.piles["discard"].items, vec![json!(3)]);
        assert_eq!(
            code(t.apply(1, &[take("hand", 3)], &mut rng())).as_deref(),
            Some(codes::NOT_FOUND),
            "no second 3"
        );
    }

    #[test]
    fn ops_apply_all_or_none() {
        let mut t = table();
        let before = t.clone();
        let ops = [
            Op::Move {
                from: "deck".into(),
                to: "hand".into(),
                count: Some(2),
                items: None,
                top: true,
            },
            Op::Move {
                from: "deck".into(),
                to: "hand".into(),
                count: Some(9),
                items: None,
                top: true,
            },
        ];
        let Error(why) = t.apply(1, &ops, &mut rng()).unwrap_err();
        assert_eq!(error_code(&why).map(|c| c.0), Some(codes::EMPTY));
        assert!(why.contains("op 1"), "{why}");
        assert_eq!(t, before);
    }

    #[test]
    fn reveal_shows_only_the_callers_own_items() {
        let mut t = table();
        t.apply(
            1,
            &[Op::Move {
                from: "deck".into(),
                to: "hand".into(),
                count: Some(2),
                items: None,
                top: true,
            }],
            &mut rng(),
        )
        .unwrap();
        let hand = t.piles["hand:1"].items.clone();
        let fx = t
            .apply(
                1,
                &[Op::Reveal {
                    pile: "hand".into(),
                    items: Some(vec![hand[0].clone()]),
                }],
                &mut rng(),
            )
            .unwrap();
        assert_eq!(
            fx.revealed,
            vec![Reveal {
                player: 1,
                pile: "hand:1".into(),
                items: vec![hand[0].clone()]
            }]
        );
        assert_eq!(
            code(t.apply(
                2,
                &[Op::Reveal {
                    pile: "hand:1".into(),
                    items: None
                }],
                &mut rng()
            ))
            .as_deref(),
            Some(codes::FORBIDDEN)
        );
    }

    #[test]
    fn dice_roll_in_range_in_public_or_into_a_hidden_pile() {
        let mut t = table();
        let fx = t
            .apply(
                1,
                &[Op::Roll {
                    dice: 50,
                    sides: 6,
                    to: None,
                }],
                &mut rng(),
            )
            .unwrap();
        assert_eq!(fx.rolls[0].len(), 50);
        assert!(fx.rolls[0].iter().all(|n| (1..=6).contains(n)));
        let fx = t
            .apply(
                1,
                &[Op::Roll {
                    dice: 5,
                    sides: 6,
                    to: Some("hand".into()),
                }],
                &mut rng(),
            )
            .unwrap();
        assert!(fx.rolls.is_empty() && fx.touched.contains(&1));
        assert_eq!(t.piles["hand:1"].items.len(), 5);
        assert!(
            t.apply(
                1,
                &[Op::Roll {
                    dice: 1,
                    sides: 1,
                    to: None
                }],
                &mut rng()
            )
            .is_err()
        );
    }

    #[test]
    fn one_player_rolls_hidden_dice_for_everyone() {
        // Liar's Dice: the round's starter fills each cup; only its owner sees the dice.
        let mut t = table();
        let roll = |to: &str, dice| Op::Roll {
            dice,
            sides: 6,
            to: Some(to.into()),
        };
        let fx = t
            .apply(1, &[roll("hand:1", 5), roll("hand:2", 4)], &mut rng())
            .unwrap();
        assert!(fx.rolls.is_empty(), "nothing public");
        assert_eq!(fx.touched, BTreeSet::from([1, 2]));
        assert!(!t.private_view(1).piles.contains_key("hand:2"));
        assert_eq!(t.private_view(2).piles["hand:2"].len(), 4);

        // A challenge shows every cup: player 2 moves each into the public discard.
        let dice = t.piles["hand:1"].items.clone();
        let show = |from: &str, count| Op::Move {
            from: from.into(),
            to: "discard".into(),
            count: Some(count),
            items: None,
            top: true,
        };
        let fx = t
            .apply(2, &[show("hand:1", 5), show("hand:2", 4)], &mut rng())
            .unwrap();
        assert_eq!(t.piles["discard"].items[..5], dice[..]);
        assert!(
            fx.touched.contains(&1),
            "1's cup emptied: their view changed"
        );
    }

    #[test]
    fn counters_stay_hidden_and_never_go_below_their_min() {
        let mut t = table();
        let pay = |amount| Op::Transfer {
            from: "gold".into(),
            to: "pot".into(),
            amount,
        };
        t.apply(1, &[pay(3)], &mut rng()).unwrap();
        assert_eq!(t.private_view(1).counters["gold:1"], 2);
        assert!(!t.private_view(2).counters.contains_key("gold:1"));
        assert_eq!(
            t.public_view(false)["counters"],
            json!({"pot": 3}),
            "gold is not public"
        );
        assert_eq!(
            code(t.apply(1, &[pay(3)], &mut rng())).as_deref(),
            Some(codes::INSUFFICIENT)
        );
        t.apply(
            2,
            &[Op::Add {
                counter: "gold:1".into(),
                amount: -2,
            }],
            &mut rng(),
        )
        .unwrap();
        assert_eq!(
            t.counters["gold:1"].value, 0,
            "a player may take from another's hidden counter"
        );
    }

    #[test]
    fn the_final_view_shows_everything() {
        let mut t = table();
        let mut fx = Effects::default();
        t.set_data(BTreeMap::from([(2, json!("spy"))]), &mut fx);
        let end = t.public_view(true);
        assert_eq!(end["final"]["piles"]["deck"].as_array().unwrap().len(), 10);
        assert_eq!(end["final"]["private"]["2"], json!("spy"));
        assert_eq!(end["final"]["counters"]["gold:1"], json!(5));
    }
}
