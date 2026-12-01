//! How each pool is rated. A pool is named `<game>:<queue>`, such as `chess:ranked`; its
//! settings come from [`POOLS`], first by the whole name, then by the game alone, then
//! [`DEFAULT`]. They live in code, not in the hub's saved state, so a change here applies to
//! every pool, old and new, from the next deploy on.

/// The formula a pool rates with. Elo is the only one so far; another system (Glicko, a
/// points ladder) becomes another variant here and another arm in `crate::elo`'s caller.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum System {
    Elo,
}

/// One pool's settings.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Settings {
    pub system: System,
    /// The rating of a player with no games in the pool.
    pub start: i32,
    /// How far one game moves a rating, once the player is established.
    pub k: f64,
    /// The same for the first `provisional_games`, so new players find their level sooner.
    pub k_provisional: f64,
    pub provisional_games: u32,
    /// No rating falls below this.
    pub floor: i32,
}

pub const DEFAULT: Settings = Settings {
    system: System::Elo,
    start: 1200,
    k: 32.0,
    k_provisional: 40.0,
    provisional_games: 10,
    floor: 100,
};

/// Settings that differ from [`DEFAULT`], by pool (`chess:ranked`) or by game (`chess`, for
/// every queue of that game). For example:
///
/// ```text
/// ("chess", Settings { start: 1500, k: 24.0, ..DEFAULT }),
/// ("chess:blitz", Settings { k: 40.0, ..DEFAULT }),
/// ```
const POOLS: &[(&str, Settings)] = &[];

/// The settings of `pool`.
pub fn for_pool(pool: &str) -> Settings {
    for_pool_in(POOLS, pool)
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
    fn a_pool_takes_its_own_settings_then_its_games_then_the_default() {
        let game = Settings {
            start: 1500,
            ..DEFAULT
        };
        let pool = Settings { k: 40.0, ..DEFAULT };
        let table = [("chess", game), ("chess:blitz", pool)];
        assert_eq!(for_pool_in(&table, "chess:blitz"), pool);
        assert_eq!(for_pool_in(&table, "chess:ranked"), game);
        assert_eq!(for_pool_in(&table, "go:ranked"), DEFAULT);
    }
}
