//! Random numbers players cannot predict: ChaCha20 (RFC 8439) as a stream of random words.
//!
//! ckx-sdk's own `kit::Rng` is made for replays: anyone who sees a few of its numbers can work
//! out every later one, so a player who watched the dice could tell the deck's order. ChaCha20
//! is a stream cipher; without its key, its output cannot be told from chance, however much of
//! it a player sees. The platform gives a hub no random source of its own, so the key is the
//! hub type's seed (`seed_b64` in the manifest): 32 secret random bytes made at deploy time
//! (see `hubs/README.md`). Each instance mixes in its key and the time it started, so no two
//! instances draw the same numbers.
//!
//! The same file is in `hubs/rooms/src/` and `hubs/room/src/`: each hub is built as a crate of
//! its own, so they cannot share a module. Keep the two copies the same.

use serde::{Deserialize, Serialize};

/// A ChaCha20 stream. It is plain data, so it lives in the hub's state and goes on where it
/// stopped after the hub restarts from its snapshot.
#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq, Eq)]
pub struct SecureRng {
    key: [u32; 8],
    nonce: [u32; 3],
    counter: u32,
    /// The current block of output and how many of its words were used.
    block: [u32; 16],
    used: usize,
}

impl SecureRng {
    /// A stream keyed by `secret` (its first 32 bytes; a shorter secret is padded with zeros,
    /// which makes it guessable), unique to `instance` (the hub's key) and `started_ms`.
    pub fn new(secret: &[u8], instance: &str, started_ms: u64) -> Self {
        let mut bytes = [0u8; 32];
        let n = secret.len().min(32);
        bytes[..n].copy_from_slice(&secret[..n]);
        let key = std::array::from_fn(|i| {
            u32::from_le_bytes(bytes[i * 4..i * 4 + 4].try_into().expect("4 bytes"))
        });
        let id = fnv1a(instance);
        let nonce = [
            id as u32,
            (id >> 32) as u32,
            started_ms as u32 ^ (started_ms >> 32) as u32,
        ];
        Self {
            key,
            nonce,
            counter: 0,
            block: [0; 16],
            used: 16,
        }
    }

    pub fn next_u32(&mut self) -> u32 {
        if self.used == self.block.len() {
            self.block = chacha20_block(&self.key, self.counter, &self.nonce);
            self.counter = self.counter.wrapping_add(1);
            if self.counter == 0 {
                // 2^32 blocks used: move to a fresh stream rather than repeat this one.
                self.nonce[2] = self.nonce[2].wrapping_add(1);
            }
            self.used = 0;
        }
        self.used += 1;
        self.block[self.used - 1]
    }

    pub fn next_u64(&mut self) -> u64 {
        (u64::from(self.next_u32()) << 32) | u64::from(self.next_u32())
    }

    /// A number in `0..n`, every value equally likely; 0 when `n` is 0.
    pub fn below(&mut self, n: u64) -> u64 {
        if n == 0 {
            return 0;
        }
        // Draws past the last whole multiple of n are thrown away: taking `% n` of them
        // would make the small numbers a little more likely.
        let limit = u64::MAX - u64::MAX % n;
        loop {
            let x = self.next_u64();
            if x < limit {
                return x % n;
            }
        }
    }
}

/// FNV-1a: a quick, non-secret hash that turns the instance's key into nonce bits.
fn fnv1a(text: &str) -> u64 {
    text.bytes().fold(0xcbf2_9ce4_8422_2325, |h, b| {
        (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3)
    })
}

/// One ChaCha20 block: 16 words of key stream (RFC 8439, section 2.3).
fn chacha20_block(key: &[u32; 8], counter: u32, nonce: &[u32; 3]) -> [u32; 16] {
    // "expand 32-byte k", the cipher's constant words.
    let mut state = [0u32; 16];
    state[..4].copy_from_slice(&[0x6170_7865, 0x3320_646e, 0x7962_2d32, 0x6b20_6574]);
    state[4..12].copy_from_slice(key);
    state[12] = counter;
    state[13..].copy_from_slice(nonce);

    let mut x = state;
    for _ in 0..10 {
        // A column round, then a diagonal round.
        quarter_round(&mut x, 0, 4, 8, 12);
        quarter_round(&mut x, 1, 5, 9, 13);
        quarter_round(&mut x, 2, 6, 10, 14);
        quarter_round(&mut x, 3, 7, 11, 15);
        quarter_round(&mut x, 0, 5, 10, 15);
        quarter_round(&mut x, 1, 6, 11, 12);
        quarter_round(&mut x, 2, 7, 8, 13);
        quarter_round(&mut x, 3, 4, 9, 14);
    }
    std::array::from_fn(|i| x[i].wrapping_add(state[i]))
}

fn quarter_round(x: &mut [u32; 16], a: usize, b: usize, c: usize, d: usize) {
    x[a] = x[a].wrapping_add(x[b]);
    x[d] = (x[d] ^ x[a]).rotate_left(16);
    x[c] = x[c].wrapping_add(x[d]);
    x[b] = (x[b] ^ x[c]).rotate_left(12);
    x[a] = x[a].wrapping_add(x[b]);
    x[d] = (x[d] ^ x[a]).rotate_left(8);
    x[c] = x[c].wrapping_add(x[d]);
    x[b] = (x[b] ^ x[c]).rotate_left(7);
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The block function test vector of RFC 8439, section 2.3.2.
    #[test]
    fn the_block_function_matches_the_rfc() {
        let key: [u32; 8] = std::array::from_fn(|i| {
            u32::from_le_bytes([
                4 * i as u8,
                4 * i as u8 + 1,
                4 * i as u8 + 2,
                4 * i as u8 + 3,
            ])
        });
        let nonce = [0x0900_0000, 0x4a00_0000, 0];
        let out = chacha20_block(&key, 1, &nonce);
        assert_eq!(
            out[..4],
            [0xe4e7_f110, 0x1559_3bd1, 0x1fdd_0f50, 0xc471_20a3]
        );
    }

    #[test]
    fn instances_draw_different_numbers_and_the_same_seed_repeats() {
        let a = SecureRng::new(b"secret", "room-a", 0).next_u64();
        let b = SecureRng::new(b"secret", "room-b", 0).next_u64();
        assert_ne!(a, b);
        assert_eq!(a, SecureRng::new(b"secret", "room-a", 0).next_u64());
    }

    #[test]
    fn below_stays_in_range_and_reaches_every_value() {
        let mut rng = SecureRng::new(b"secret", "room", 7);
        let mut seen = [false; 6];
        for _ in 0..600 {
            let n = rng.below(6);
            seen[n as usize] = true;
        }
        assert!(seen.iter().all(|s| *s));
        assert_eq!(rng.below(0), 0);
    }
}
