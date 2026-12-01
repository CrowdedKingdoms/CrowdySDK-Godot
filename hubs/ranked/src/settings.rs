//! How each ranked queue matches players. A queue is keyed by its rating pool, `<game>:<queue>`
//! (`chess:ranked`); its settings come from [`QUEUES`], first by the whole name, then by the
//! game alone, then [`DEFAULT`]. Like the rating hub's, they live in code, so a change applies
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

/// The settings of the queue keyed `pool`.
pub fn for_pool(pool: &str) -> Settings {
    for_pool_in(QUEUES, pool)
}

fn for_pool_in(table: &[(&str, Settings)], pool: &str) -> Settings {
    let game = pool.split(':').next().unwrap_or(pool);
    let find = |name: &str| table.iter().find(|(n, _)| *n == name).map(|(_, s)| *s);
    find(pool).or_else(|| find(game)).unwrap_or(DEFAULT)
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
}
