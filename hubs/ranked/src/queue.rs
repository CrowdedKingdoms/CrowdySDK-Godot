//! The queue's rules, without the hub around them: who waits, which parties are forming, which
//! matches are proposed, and where matched players went. Every function is given the time
//! (`now`, Unix milliseconds) instead of reading a clock, so the tests choose it.
//!
//! Players wait in *tickets*: one per solo player and one per party, so a party is always
//! matched whole. A ticket's rating is its player's, or its members' average. The ratings come
//! from the rating hub (the hub around this file fetches them); nothing here trusts a client.
//!
//! A player is in at most one place at a time: a ticket, a forming party, a proposal, or
//! matched. [`Queue::spot`] finds it, and every change starts there.

use std::collections::BTreeMap;

use ckx_sdk::kit::{self, codes};
use ckx_sdk::prelude::*;

use crate::settings::Settings;

/// How long a party has for every member to confirm.
pub const PARTY_MS: u64 = 60_000;
/// How long a proposed match waits for everyone to accept.
pub const PROPOSAL_MS: u64 = 15_000;
/// How long a player's `matched` answer stays, for a client that asks late.
pub const MATCHED_KEEP_MS: u64 = 10 * 60_000;
/// The most players one queue holds (its snapshot has a size limit).
pub const WAITING_MAX: usize = 10_000;

/// Ratings by player.
pub type Ratings = BTreeMap<u64, i32>;

/// One solo player or one party, waiting to be matched.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Ticket {
    /// The solo player, or the party with its leader first.
    pub members: Vec<u64>,
    pub ratings: Ratings,
    /// When it started waiting. A ticket sent back to the queue keeps it, and with it its
    /// place in line and its wider window.
    pub queued_at: u64,
}

impl Ticket {
    /// The members' average rating, rounded.
    pub fn rating(&self) -> i32 {
        let sum: i64 = self.ratings.values().map(|r| i64::from(*r)).sum();
        (sum as f64 / self.ratings.len().max(1) as f64).round() as i32
    }

    /// How far from its rating this ticket accepts others, after waiting until `now`.
    pub fn window(&self, settings: &Settings, now: u64) -> i32 {
        let waited_s = now.saturating_sub(self.queued_at) / 1000;
        let widened =
            i64::from(settings.window) + i64::from(settings.widen_per_s) * waited_s as i64;
        widened.min(i64::from(settings.window_max)) as i32
    }
}

/// A party its leader has asked for, waiting for its members to confirm.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Party {
    /// The leader first.
    pub members: Vec<u64>,
    pub ratings: Ratings,
    pub confirmed: Vec<u64>,
    pub expires_at: u64,
}

/// A match offered to its players, waiting for each of them to accept.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Proposal {
    pub tickets: Vec<Ticket>,
    pub accepted: Vec<u64>,
    pub expires_at: u64,
}

impl Proposal {
    pub fn players(&self) -> Vec<u64> {
        self.tickets
            .iter()
            .flat_map(|t| t.members.iter().copied())
            .collect()
    }

    fn ratings(&self) -> Ratings {
        self.tickets
            .iter()
            .flat_map(|t| t.ratings.iter().map(|(p, r)| (*p, *r)))
            .collect()
    }

    fn has_accepted(&self, ticket: &Ticket) -> bool {
        ticket.members.iter().all(|p| self.accepted.contains(p))
    }
}

/// Where a match's players went: the room the directory made for them.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Matched {
    pub room: String,
    pub at: u64,
}

/// A proposal everyone has accepted, for the hub to make its room.
#[derive(Debug, PartialEq)]
pub struct Ready {
    pub proposal: u64,
    pub players: Vec<u64>,
}

/// A player's place, as `join`, `accept` and `status` answer it. The names and fields are the
/// starter matchmaker's, so CrowdyCPP's `MatchQueue` (the SDK's `CrowdyMatchQueue`) reads them.
#[derive(Serialize, Deserialize, Debug, PartialEq)]
#[serde(tag = "state", rename_all = "snake_case")]
pub enum Place {
    Idle,
    Party {
        leader: u64,
        members: Vec<u64>,
        confirmed: Vec<u64>,
        expires_in_ms: u64,
    },
    Queued {
        rating: i32,
        waited_ms: u64,
        window: i32,
    },
    Proposed {
        players: Vec<u64>,
        accepted: Vec<u64>,
        /// Each proposed player's rating, as the rating hub gave it.
        ratings: Ratings,
        expires_in_ms: u64,
    },
    /// `session` is the room's key: the kit's `MatchQueue` reads a match's key by that name.
    Matched {
        session: String,
    },
}

/// What the `queue` topic shows: how many, never who.
#[derive(Serialize, Deserialize, Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Counts {
    /// Players waiting, parties counted by their members.
    pub waiting: usize,
    pub proposals: usize,
    /// Parties still waiting for members to confirm.
    pub forming: usize,
}

/// Where a player is, found by [`Queue::spot`].
enum Spot {
    Idle,
    /// In `waiting[index]`.
    Waiting(usize),
    /// In the forming party of this leader.
    Party(u64),
    /// In the proposal with this id.
    Proposal(u64),
}

/// The whole queue.
#[derive(Serialize, Deserialize, Default, Debug)]
pub struct Queue {
    /// Oldest first.
    pub waiting: Vec<Ticket>,
    /// By leader.
    pub parties: BTreeMap<u64, Party>,
    /// By id.
    pub proposals: BTreeMap<u64, Proposal>,
    /// By player.
    pub matched: BTreeMap<u64, Matched>,
    next_proposal: u64,
}

fn conflict(text: &str) -> Error {
    kit::error(codes::CONFLICT, text)
}

impl Queue {
    fn spot(&self, player: u64) -> Spot {
        if let Some(i) = self
            .waiting
            .iter()
            .position(|t| t.members.contains(&player))
        {
            return Spot::Waiting(i);
        }
        if let Some((leader, _)) = self
            .parties
            .iter()
            .find(|(_, p)| p.members.contains(&player))
        {
            return Spot::Party(*leader);
        }
        if let Some((id, _)) = self
            .proposals
            .iter()
            .find(|(_, p)| p.tickets.iter().any(|t| t.members.contains(&player)))
        {
            return Spot::Proposal(*id);
        }
        Spot::Idle
    }

    pub fn place(&self, settings: &Settings, player: u64, now: u64) -> Place {
        match self.spot(player) {
            Spot::Waiting(i) => {
                let t = &self.waiting[i];
                Place::Queued {
                    rating: t.rating(),
                    waited_ms: now.saturating_sub(t.queued_at),
                    window: t.window(settings, now),
                }
            }
            Spot::Party(leader) => {
                let p = &self.parties[&leader];
                Place::Party {
                    leader,
                    members: p.members.clone(),
                    confirmed: p.confirmed.clone(),
                    expires_in_ms: p.expires_at.saturating_sub(now),
                }
            }
            Spot::Proposal(id) => {
                let p = &self.proposals[&id];
                Place::Proposed {
                    players: p.players(),
                    accepted: p.accepted.clone(),
                    ratings: p.ratings(),
                    expires_in_ms: p.expires_at.saturating_sub(now),
                }
            }
            Spot::Idle => match self.matched.get(&player) {
                Some(m) if now < m.at + MATCHED_KEEP_MS => Place::Matched {
                    session: m.room.clone(),
                },
                _ => Place::Idle,
            },
        }
    }

    pub fn counts(&self) -> Counts {
        Counts {
            waiting: self.waiting.iter().map(|t| t.members.len()).sum(),
            proposals: self.proposals.len(),
            forming: self.parties.len(),
        }
    }

    /// Whether there is nothing left to match or to expire, so the hub can stop its timer.
    pub fn is_empty(&self) -> bool {
        self.waiting.is_empty()
            && self.parties.is_empty()
            && self.proposals.is_empty()
            && self.matched.is_empty()
    }

    /// Refuses `more` new players when the queue is full.
    fn check_room_for(&self, more: usize) -> Result<()> {
        let waiting = self.counts().waiting;
        if waiting + more > WAITING_MAX {
            return Err(kit::error(codes::FULL, "the queue is full; try again soon"));
        }
        Ok(())
    }

    /// A solo player joins with `rating`. Joining again while waiting alone takes the new
    /// rating and keeps the place in line.
    pub fn join(&mut self, player: u64, rating: i32, now: u64) -> Result<()> {
        self.matched.remove(&player);
        match self.spot(player) {
            Spot::Proposal(_) => Err(conflict("you have a match to accept or decline")),
            Spot::Party(_) => Err(conflict("you are in a forming party; leave it first")),
            Spot::Waiting(i) if self.waiting[i].members.len() > 1 => Err(conflict(
                "your party is in the queue; leave it to join alone",
            )),
            Spot::Waiting(i) => {
                self.waiting[i].ratings = Ratings::from([(player, rating)]);
                Ok(())
            }
            Spot::Idle => {
                self.check_room_for(1)?;
                self.waiting.push(Ticket {
                    members: vec![player],
                    ratings: Ratings::from([(player, rating)]),
                    queued_at: now,
                });
                Ok(())
            }
        }
    }

    /// The leader (`members[0]`) asks for a party; it enters the queue once every member has
    /// confirmed. A party is smaller than a match, so it always plays someone else.
    pub fn form_party(
        &mut self,
        settings: &Settings,
        members: Vec<u64>,
        ratings: Ratings,
        now: u64,
    ) -> Result<()> {
        let mut unique = members.clone();
        unique.sort_unstable();
        unique.dedup();
        if unique.len() != members.len() {
            return Err(kit::error(codes::BAD_REQUEST, "a player is named twice"));
        }
        if members.len() >= settings.players {
            return Err(kit::error(
                codes::LIMIT,
                format!(
                    "a party has at most {} players in this queue",
                    settings.players - 1
                ),
            ));
        }
        if members.iter().any(|p| !matches!(self.spot(*p), Spot::Idle)) {
            return Err(conflict(
                "a member of the party is already queued, in a party or in a match",
            ));
        }
        let leader = members[0];
        self.matched.remove(&leader);
        self.parties.insert(
            leader,
            Party {
                members,
                ratings,
                confirmed: vec![leader],
                expires_at: now + PARTY_MS,
            },
        );
        Ok(())
    }

    /// A member confirms `leader`'s party. The last one to confirm puts it in the queue.
    pub fn confirm(&mut self, member: u64, leader: u64, now: u64) -> Result<()> {
        let party = self
            .parties
            .get_mut(&leader)
            .filter(|p| p.members.contains(&member))
            .ok_or_else(|| kit::error(codes::FORBIDDEN, "you are not in that party"))?;
        if !party.confirmed.contains(&member) {
            party.confirmed.push(member);
        }
        if party.confirmed.len() < party.members.len() {
            return Ok(());
        }
        let size = party.members.len();
        self.check_room_for(size)?;
        let party = self.parties.remove(&leader).expect("found above");
        for p in &party.members {
            self.matched.remove(p);
        }
        self.waiting.push(Ticket {
            members: party.members,
            ratings: party.ratings,
            queued_at: now,
        });
        Ok(())
    }

    /// Leaves wherever the player is. A party leaves together; leaving a proposal declines it.
    pub fn leave(&mut self, player: u64) {
        self.matched.remove(&player);
        match self.spot(player) {
            Spot::Waiting(i) => {
                self.waiting.remove(i);
            }
            Spot::Party(leader) => {
                self.parties.remove(&leader);
            }
            Spot::Proposal(id) => self.decline_proposal(id, player),
            Spot::Idle => {}
        }
    }

    /// Declines the player's proposed match: their ticket leaves the queue, the others go back
    /// to it with their place in line.
    pub fn decline(&mut self, player: u64) -> Result<()> {
        match self.spot(player) {
            Spot::Proposal(id) => {
                self.decline_proposal(id, player);
                Ok(())
            }
            _ => Err(kit::error(codes::NOT_FOUND, "you have no match to decline")),
        }
    }

    fn decline_proposal(&mut self, id: u64, player: u64) {
        if let Some(proposal) = self.proposals.remove(&id) {
            let others = proposal
                .tickets
                .into_iter()
                .filter(|t| !t.members.contains(&player));
            self.waiting.extend(others);
            self.waiting.sort_by_key(|t| t.queued_at);
        }
    }

    /// Accepts the player's proposed match. Once everyone has, answers who to make a room for.
    pub fn accept(&mut self, player: u64) -> Result<Option<Ready>> {
        let Spot::Proposal(id) = self.spot(player) else {
            return if self.matched.contains_key(&player) {
                Ok(None)
            } else {
                Err(kit::error(codes::NOT_FOUND, "you have no match to accept"))
            };
        };
        let proposal = self.proposals.get_mut(&id).expect("found by spot");
        if !proposal.accepted.contains(&player) {
            proposal.accepted.push(player);
        }
        let players = proposal.players();
        let everyone = players.iter().all(|p| proposal.accepted.contains(p));
        Ok(everyone.then_some(Ready {
            proposal: id,
            players,
        }))
    }

    /// The directory made the room of a ready proposal: its players are matched.
    pub fn matched(&mut self, proposal: u64, room: &str, now: u64) {
        if let Some(p) = self.proposals.remove(&proposal) {
            for player in p.players() {
                self.matched.insert(
                    player,
                    Matched {
                        room: room.to_string(),
                        at: now,
                    },
                );
            }
        }
    }

    /// The room of a ready proposal could not be made: everyone goes back to the queue.
    pub fn requeue(&mut self, proposal: u64) {
        if let Some(p) = self.proposals.remove(&proposal) {
            self.waiting.extend(p.tickets);
            self.waiting.sort_by_key(|t| t.queued_at);
        }
    }

    /// Runs once a second: drops what expired, then proposes the matches it can.
    pub fn tick(&mut self, settings: &Settings, now: u64) {
        self.parties.retain(|_, p| p.expires_at > now);
        self.matched.retain(|_, m| now < m.at + MATCHED_KEEP_MS);

        // An expired proposal: tickets whose members all accepted go back to the queue; the
        // ones who did not answer leave it.
        let expired: Vec<u64> = self
            .proposals
            .iter()
            .filter(|(_, p)| p.expires_at <= now)
            .map(|(id, _)| *id)
            .collect();
        for id in expired {
            let proposal = self.proposals.remove(&id).expect("listed above");
            let back: Vec<Ticket> = proposal
                .tickets
                .iter()
                .filter(|t| proposal.has_accepted(t))
                .cloned()
                .collect();
            self.waiting.extend(back);
        }
        self.waiting.sort_by_key(|t| t.queued_at);

        self.propose_matches(settings, now);
    }

    /// Matches the oldest ticket first: with the tickets closest to its rating, as long as
    /// every ticket in the match accepts the distance between the lowest and highest rating
    /// in it (its window). A ticket nothing fits yet waits for the windows to widen.
    ///
    /// Greedy, not exhaustive: with parties of several sizes it can miss a combination that
    /// would fit (it fills the match closest rating first). Each tick tries again.
    fn propose_matches(&mut self, settings: &Settings, now: u64) {
        let mut used = vec![false; self.waiting.len()];
        let mut groups: Vec<Vec<usize>> = Vec::new();

        for anchor in 0..self.waiting.len() {
            if used[anchor] {
                continue;
            }
            let anchor_rating = self.waiting[anchor].rating();
            let mut candidates: Vec<usize> = (0..self.waiting.len())
                .filter(|i| *i != anchor && !used[*i])
                .collect();
            // Closest rating first; `waiting` is oldest first, and the sort keeps that order
            // between equals.
            candidates.sort_by_key(|i| (self.waiting[*i].rating() - anchor_rating).abs());

            let mut group = vec![anchor];
            let mut size = self.waiting[anchor].members.len();
            for c in candidates {
                if size == settings.players {
                    break;
                }
                let c_size = self.waiting[c].members.len();
                if size + c_size > settings.players {
                    continue;
                }
                group.push(c);
                if self.fits(&group, settings, now) {
                    size += c_size;
                } else {
                    group.pop();
                }
            }
            if size == settings.players {
                for i in &group {
                    used[*i] = true;
                }
                groups.push(group);
            }
        }

        for group in groups {
            let tickets = group.iter().map(|i| self.waiting[*i].clone()).collect();
            self.next_proposal += 1;
            self.proposals.insert(
                self.next_proposal,
                Proposal {
                    tickets,
                    accepted: Vec::new(),
                    expires_at: now + PROPOSAL_MS,
                },
            );
        }
        let mut index = 0;
        self.waiting.retain(|_| {
            index += 1;
            !used[index - 1]
        });
    }

    /// Whether every ticket in `group` accepts the spread of ratings in it.
    fn fits(&self, group: &[usize], settings: &Settings, now: u64) -> bool {
        let ratings = group.iter().map(|i| self.waiting[*i].rating());
        let spread = ratings.clone().max().unwrap_or(0) - ratings.min().unwrap_or(0);
        group
            .iter()
            .all(|i| spread <= self.waiting[*i].window(settings, now))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::settings::DEFAULT;
    use ckx_sdk::kit::error_code;

    fn code(e: Error) -> Option<String> {
        error_code(&e.0).map(|(c, _)| c.to_string())
    }

    fn proposed_players(q: &Queue) -> Vec<Vec<u64>> {
        q.proposals.values().map(Proposal::players).collect()
    }

    #[test]
    fn close_ratings_are_proposed_at_once_far_ones_once_the_window_widens() {
        let mut q = Queue::default();
        q.join(1, 1200, 0).unwrap();
        q.join(2, 1450, 0).unwrap();
        q.tick(&DEFAULT, 1000);
        assert!(q.proposals.is_empty(), "250 apart: outside a 110 window");

        // 100 + 10 per second reaches 250 after 15 seconds.
        q.tick(&DEFAULT, 15_000);
        assert_eq!(proposed_players(&q), vec![vec![1, 2]]);
        assert!(q.waiting.is_empty());
    }

    #[test]
    fn the_oldest_ticket_gets_the_closest_rating() {
        let mut q = Queue::default();
        q.join(1, 1200, 0).unwrap();
        q.join(2, 1290, 1).unwrap();
        q.join(3, 1210, 2).unwrap();
        q.tick(&DEFAULT, 1000);
        assert_eq!(proposed_players(&q), vec![vec![1, 3]]);
        assert_eq!(q.waiting[0].members, vec![2]);
    }

    #[test]
    fn a_party_waits_for_its_members_then_is_matched_whole_at_its_average() {
        let four = Settings {
            players: 4,
            ..DEFAULT
        };
        let mut q = Queue::default();
        q.form_party(&four, vec![1, 2], Ratings::from([(1, 1100), (2, 1300)]), 0)
            .unwrap();
        assert!(matches!(q.place(&four, 2, 0), Place::Party { .. }));
        let stranger = q.confirm(3, 1, 0).unwrap_err();
        assert_eq!(code(stranger).as_deref(), Some(codes::FORBIDDEN));
        q.confirm(2, 1, 0).unwrap();
        assert_eq!(
            q.place(&four, 2, 0),
            Place::Queued {
                rating: 1200,
                waited_ms: 0,
                window: 100
            }
        );

        q.join(3, 1210, 0).unwrap();
        q.tick(&four, 1000);
        assert!(q.proposals.is_empty(), "3 of 4 players");
        q.join(4, 1190, 0).unwrap();
        q.tick(&four, 2000);
        assert_eq!(proposed_players(&q), vec![vec![1, 2, 3, 4]]);
    }

    #[test]
    fn a_party_is_smaller_than_a_match_and_expires_unconfirmed() {
        let mut q = Queue::default();
        let full = q
            .form_party(&DEFAULT, vec![1, 2], Ratings::new(), 0)
            .unwrap_err();
        assert_eq!(code(full).as_deref(), Some(codes::LIMIT));

        let four = Settings {
            players: 4,
            ..DEFAULT
        };
        q.form_party(&four, vec![1, 2], Ratings::new(), 0).unwrap();
        q.tick(&four, PARTY_MS);
        assert_eq!(q.place(&four, 1, PARTY_MS), Place::Idle);
    }

    #[test]
    fn a_proposed_player_cannot_join_again_and_a_decline_sends_the_others_back() {
        let mut q = Queue::default();
        q.join(1, 1200, 0).unwrap();
        q.join(2, 1200, 5).unwrap();
        q.tick(&DEFAULT, 1000);
        let busy = q.join(1, 1200, 1000).unwrap_err();
        assert_eq!(code(busy).as_deref(), Some(codes::CONFLICT));

        q.decline(2).unwrap();
        assert_eq!(q.place(&DEFAULT, 2, 1000), Place::Idle);
        assert_eq!(q.waiting.len(), 1);
        assert_eq!(
            q.waiting[0].queued_at, 0,
            "player 1 keeps their place in line"
        );
    }

    #[test]
    fn everyone_accepting_makes_the_proposal_ready_then_matched() {
        let mut q = Queue::default();
        q.join(1, 1200, 0).unwrap();
        q.join(2, 1200, 0).unwrap();
        q.tick(&DEFAULT, 1000);
        assert_eq!(q.accept(1).unwrap(), None);
        let ready = q.accept(2).unwrap().unwrap();
        assert_eq!(ready.players, vec![1, 2]);

        q.matched(ready.proposal, "room-key", 2000);
        let matched = Place::Matched {
            session: "room-key".into(),
        };
        assert_eq!(q.place(&DEFAULT, 1, 2000), matched);
        assert_eq!(
            q.accept(1).unwrap(),
            None,
            "accepting again changes nothing"
        );
        assert_eq!(q.place(&DEFAULT, 1, 2000 + MATCHED_KEEP_MS), Place::Idle);
    }

    #[test]
    fn an_expired_proposal_requeues_who_accepted_and_drops_who_did_not() {
        let mut q = Queue::default();
        q.join(1, 1200, 0).unwrap();
        q.join(2, 1200, 0).unwrap();
        q.tick(&DEFAULT, 1000);
        q.accept(1).unwrap();
        q.tick(&DEFAULT, 1000 + PROPOSAL_MS);
        assert!(matches!(q.place(&DEFAULT, 1, 0), Place::Queued { .. }));
        assert_eq!(q.place(&DEFAULT, 2, 0), Place::Idle);
    }

    #[test]
    fn leaving_a_queued_party_takes_the_whole_party_out() {
        let four = Settings {
            players: 4,
            ..DEFAULT
        };
        let mut q = Queue::default();
        q.form_party(&four, vec![1, 2], Ratings::from([(1, 1200), (2, 1200)]), 0)
            .unwrap();
        q.confirm(2, 1, 0).unwrap();
        let alone = q.join(2, 1200, 0).unwrap_err();
        assert_eq!(code(alone).as_deref(), Some(codes::CONFLICT));
        q.leave(2);
        assert!(q.waiting.is_empty());
        assert_eq!(q.counts(), Counts::default());
    }
}
