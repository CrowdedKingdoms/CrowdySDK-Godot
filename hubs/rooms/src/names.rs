//! The players' gamertags, so a player can find another by gamertag to invite them.
//!
//! The platform answers a gamertag for a player id, but has no search the other way for
//! players. So the directory keeps its own index: a player is in it once they `register`, and
//! the hub reads their gamertag from the platform, never from the caller, so nobody can claim
//! another's name. A gamertag changed since is found under its old name until the player
//! registers again; the hub checks each match with the platform before answering.

use std::collections::{BTreeMap, BTreeSet};

use ckx_sdk::prelude::*;

/// The most players one search answers: a gamertag without its disambiguation can be shared.
pub const FOUND_MAX: usize = 10;

/// A player's public handle: the gamertag, and what tells equal gamertags apart.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct Handle {
    pub gamertag: String,
    pub disambiguation: Option<String>,
}

/// A player a search found.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct Found {
    pub player: u64,
    pub gamertag: String,
    pub disambiguation: Option<String>,
}

/// The index: each registered player's handle, and the players by gamertag.
#[derive(Serialize, Deserialize, Default, Debug)]
pub struct Names {
    handles: BTreeMap<u64, Handle>,
    /// Lowercase gamertag to the players who have it: searches ignore case.
    by_gamertag: BTreeMap<String, BTreeSet<u64>>,
}

impl Names {
    /// Records `player`'s handle, replacing the one they had. A player without a gamertag
    /// cannot be found, so they are left out.
    pub fn register(&mut self, player: u64, handle: Handle) {
        self.forget(player);
        if handle.gamertag.is_empty() {
            return;
        }
        self.by_gamertag
            .entry(handle.gamertag.to_lowercase())
            .or_default()
            .insert(player);
        self.handles.insert(player, handle);
    }

    /// Removes `player` from the index.
    pub fn forget(&mut self, player: u64) {
        let Some(old) = self.handles.remove(&player) else {
            return;
        };
        let key = old.gamertag.to_lowercase();
        if let Some(players) = self.by_gamertag.get_mut(&key) {
            players.remove(&player);
            if players.is_empty() {
                self.by_gamertag.remove(&key);
            }
        }
    }

    /// `player`'s handle, if registered.
    pub fn handle(&self, player: u64) -> Option<&Handle> {
        self.handles.get(&player)
    }

    /// The players registered as `gamertag` (any case), and with `disambiguation` when given;
    /// at most [`FOUND_MAX`], by player id.
    pub fn find(&self, gamertag: &str, disambiguation: Option<&str>) -> Vec<Found> {
        let Some(players) = self.by_gamertag.get(&gamertag.trim().to_lowercase()) else {
            return Vec::new();
        };
        players
            .iter()
            .map(|p| (*p, &self.handles[p]))
            .filter(|(_, h)| disambiguation.is_none_or(|d| h.disambiguation.as_deref() == Some(d)))
            .take(FOUND_MAX)
            .map(|(player, h)| Found {
                player,
                gamertag: h.gamertag.clone(),
                disambiguation: h.disambiguation.clone(),
            })
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn handle(gamertag: &str, disambiguation: Option<&str>) -> Handle {
        Handle {
            gamertag: gamertag.into(),
            disambiguation: disambiguation.map(Into::into),
        }
    }

    fn players(found: Vec<Found>) -> Vec<u64> {
        found.into_iter().map(|f| f.player).collect()
    }

    #[test]
    fn finds_by_gamertag_in_any_case_and_by_disambiguation() {
        let mut names = Names::default();
        names.register(1, handle("Ada", None));
        names.register(2, handle("ada", Some("0002")));
        names.register(3, handle("Bob", None));
        assert_eq!(players(names.find(" ADA ", None)), vec![1, 2]);
        assert_eq!(players(names.find("ada", Some("0002"))), vec![2]);
        assert!(names.find("Ad", None).is_empty(), "whole gamertags only");
    }

    #[test]
    fn registering_again_replaces_the_old_name() {
        let mut names = Names::default();
        names.register(1, handle("Ada", None));
        names.register(1, handle("Grace", None));
        assert!(names.find("Ada", None).is_empty());
        assert_eq!(players(names.find("grace", None)), vec![1]);
        names.register(1, handle("", None));
        assert!(names.handle(1).is_none(), "no gamertag: not findable");
        assert!(names.by_gamertag.is_empty());
    }

    #[test]
    fn a_search_answers_at_most_found_max() {
        let mut names = Names::default();
        for p in 0..20 {
            names.register(p, handle("Sam", Some(&p.to_string())));
        }
        assert_eq!(names.find("sam", None).len(), FOUND_MAX);
    }
}
