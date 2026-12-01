//! How each ranked queue matches players. A queue is keyed by its rating pool, `<game>:<queue>`
//! (`chess:ranked`); its settings come from [`QUEUES`], first by the whole name, then by the
//! game alone, then [`DEFAULT`]. A queue whose name ends in `-<n>p` (`ludo:casual-4p`) matches
//! `n` players unless [`QUEUES`] names that whole queue, so a game offers any player count
//! without an entry per count. Like the rating hub's, they live in code, so a change applies
//! to every queue from the next deploy on.

/// One queue's settings.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Settings {
    /// Players in one match: 2 for a duel, 4 for a four-player game or two teams of two.
    /// A party has fewer, so it is always matched with someone else.
    pub players: usize,
    /// How far apart the ratings in a match may be when a player starts waiting.
    pub window: i32,
    /// How much that distance grows per second of waiting, so nobody waits forever.
    pub widen_per_s: i32,
    /// The farthest it grows.
    pub window_max: i32,
    /// The `rooms` directory that makes the matches' rooms.
    pub directory: &'static str,
}

pub const DEFAULT: Settings = Settings {
    players: 2,
    window: 100,
    widen_per_s: 10,
    window_max: 1000,
    directory: "main",
};

/// Settings that differ from [`DEFAULT`], by queue (`chess:ranked`) or by game (`chess`, for
/// every queue of that game). For example:
///
/// ```text
/// ("bridge", Settings { players: 4, ..DEFAULT }),
/// ("chess:blitz", Settings { widen_per_s: 25, ..DEFAULT }),
/// ```
const QUEUES: &[(&str, Settings)] = &[];

/// The fewest and most players a match takes: a room holds at most 64.
const PLAYERS_MIN: usize = 2;
const PLAYERS_MAX: usize = 64;

/// The settings of the queue keyed `pool`.
pub fn for_pool(pool: &str) -> Settings {
    for_pool_in(QUEUES, pool)
}

fn for_pool_in(table: &[(&str, Settings)], pool: &str) -> Settings {
    let game = pool.split(':').next().unwrap_or(pool);
    let find = |name: &str| table.iter().find(|(n, _)| *n == name).map(|(_, s)| *s);
    if let Some(own) = find(pool) {
        return own;
    }
    let settings = find(game).unwrap_or(DEFAULT);
    match player_count(pool) {
        Some(players) => Settings {
            players,
            ..settings
        },
        None => settings,
    }
}

/// The `n` of a queue named `...-<n>p`, when it is a player count a match can have.
fn player_count(pool: &str) -> Option<usize> {
    let (_, tail) = pool.rsplit_once('-')?;
    let players = tail.strip_suffix('p')?.parse().ok()?;
    (PLAYERS_MIN..=PLAYERS_MAX)
        .contains(&players)
        .then_some(players)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_queue_takes_its_own_settings_then_its_games_then_the_default() {
        let game = Settings {
            players: 4,
            ..DEFAULT
        };
        let queue = Settings {
            window: 200,
            ..DEFAULT
        };
        let table = [("bridge", game), ("chess:blitz", queue)];
        assert_eq!(for_pool_in(&table, "chess:blitz"), queue);
        assert_eq!(for_pool_in(&table, "bridge:ranked"), game);
        assert_eq!(for_pool_in(&table, "go:ranked"), DEFAULT);
    }

    #[test]
    fn a_queue_ending_in_a_player_count_matches_that_many() {
        let game = Settings {
            window: 200,
            ..DEFAULT
        };
        let queue = Settings {
            players: 3,
            ..DEFAULT
        };
        let table = [("ludo", game), ("ludo:casual-4p", queue)];
        assert_eq!(
            for_pool_in(&table, "ludo:casual-6p"),
            Settings { players: 6, ..game },
            "the count, with the game's other settings"
        );
        assert_eq!(
            for_pool_in(&table, "ludo:casual-4p"),
            queue,
            "an entry for the whole queue wins"
        );
        assert_eq!(for_pool_in(&[], "go:casual-64p").players, 64);
        for pool in [
            "go:casual-1p",
            "go:casual-65p",
            "go:casual-p",
            "go:casual-xp",
            "go:4p",
        ] {
            assert_eq!(for_pool_in(&[], pool), DEFAULT, "{pool}");
        }
    }
}
