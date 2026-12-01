//! The Elo formula, on plain numbers.
//!
//! A game of more than two players is rated as every pair of players in it: each player
//! plays one "virtual" game against each other player, and their K factor is shared out over
//! those games (divided by `players - 1`), so a big game moves a rating no more than a duel.
//!
//! Two players with the same place are compared only when the whole game was a draw.
//! Otherwise they won or lost together (teammates, or the players behind a lone winner whose
//! order nobody reported), and the game says nothing about which of them is better.

/// One player going into a rated game.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Seat {
    pub rating: i32,
    /// This player's K factor (provisional players have a larger one).
    pub k: f64,
    /// Where the player finished: 0 is first. Players with the same place drew, or won or
    /// lost together.
    pub place: usize,
}

/// The chance, from 0 to 1, that a player rated `rating` beats one rated `opponent`.
pub fn expected(rating: i32, opponent: i32) -> f64 {
    1.0 / (1.0 + 10f64.powf(f64::from(opponent - rating) / 400.0))
}

/// Each seat's new rating, in the same order. Ratings stay whole numbers. `draw` says the
/// whole game was a draw, so equal places are compared as draws.
pub fn rate(seats: &[Seat], draw: bool) -> Vec<i32> {
    let opponents = seats.len().saturating_sub(1).max(1) as f64;
    seats
        .iter()
        .enumerate()
        .map(|(i, me)| {
            let change: f64 = seats
                .iter()
                .enumerate()
                .filter(|(j, other)| *j != i && (draw || other.place != me.place))
                .map(|(_, other)| {
                    let score = match me.place.cmp(&other.place) {
                        std::cmp::Ordering::Less => 1.0,
                        std::cmp::Ordering::Equal => 0.5,
                        std::cmp::Ordering::Greater => 0.0,
                    };
                    me.k / opponents * (score - expected(me.rating, other.rating))
                })
                .sum();
            me.rating + change.round() as i32
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn seat(rating: i32, place: usize) -> Seat {
        Seat {
            rating,
            k: 32.0,
            place,
        }
    }

    #[test]
    fn equal_players_are_even_and_a_win_moves_both_by_half_of_k() {
        assert_eq!(expected(1200, 1200), 0.5);
        assert_eq!(
            rate(&[seat(1200, 0), seat(1200, 1)], false),
            vec![1216, 1184]
        );
    }

    #[test]
    fn beating_a_stronger_player_gains_more_than_beating_a_weaker_one() {
        // 400 points apart, the stronger player is expected to score 10/11.
        assert!((expected(1600, 1200) - 10.0 / 11.0).abs() < 1e-9);
        let upset = rate(&[seat(1200, 0), seat(1600, 1)], false);
        let expected_win = rate(&[seat(1600, 0), seat(1200, 1)], false);
        assert_eq!(upset, vec![1229, 1571]);
        assert_eq!(expected_win, vec![1603, 1197]);
    }

    #[test]
    fn a_draw_moves_ratings_toward_each_other() {
        assert_eq!(
            rate(&[seat(1500, 0), seat(1500, 0)], true),
            vec![1500, 1500]
        );
        // A stronger player who only draws loses a little to the weaker one.
        assert_eq!(
            rate(&[seat(1600, 0), seat(1200, 0)], true),
            vec![1587, 1213]
        );
    }

    #[test]
    fn a_four_player_game_shares_k_over_the_three_pairings() {
        let new = rate(
            &[seat(1200, 0), seat(1200, 1), seat(1200, 2), seat(1200, 3)],
            false,
        );
        // First beats three equals: 3 * 32/3 * 0.5 = 16.
        assert_eq!(new, vec![1216, 1205, 1195, 1184]);
    }

    #[test]
    fn teammates_are_not_rated_against_each_other() {
        // 1200 and 1600 beat two 1200s: each winner is compared with the two losers only.
        let new = rate(
            &[seat(1200, 0), seat(1200, 1), seat(1600, 0), seat(1200, 1)],
            false,
        );
        assert_eq!(new, vec![1211, 1194, 1602, 1194]);
    }

    #[test]
    fn a_co_op_game_moves_nobody() {
        // Everyone won (or lost) together against the game itself.
        assert_eq!(
            rate(&[seat(1200, 0), seat(1500, 0)], false),
            vec![1200, 1500]
        );
    }
}
