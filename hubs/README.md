# Hubs

The app's own ck-exec hubs, in Rust (`ckx-sdk` 0.15). The SDK's `CrowdyRatings`,
`CrowdyRoomDirectory`, `CrowdyRoom` and `CrowdyKit.ranked_queue()` call them; [docs/hubs.md](../docs/hubs.md) is their
contract, and [docs/turn-based-games.md](../docs/turn-based-games.md) shows how a game uses
them. One deployment serves every game of the app: the hubs know no game's rules.

| Hub | Key | Does |
|---|---|---|
| `rating/` | the pool, `<game>:<queue>` | Elo ratings, changed only by the room's results. Settings per pool in `src/settings.rs`. |
| `rooms/` | the directory, `main` | Creates rooms (secret key, join code), the public listing, invites. |
| `room/` | made by `rooms` | One game: seats, turns, results; hidden piles and counters, dice and shuffles. |
| `ranked/` | the pool, `<game>:<queue>` | Ranked matchmaking: matches by the `rating` hub's ratings, then has `rooms` make a reserved ranked room. Settings per queue in `src/settings.rs`. |

```text
hubs/
  Cargo.toml            Workspace, to build and test the four together.
  rating/  rooms/  room/  ranked/
                        One crate each: Cargo.toml and src/ (the platform builds each alone).
  deploy/               make-deploy.ps1 and the console script it fills in.
```

Each crate keeps its rules in plain structs with unit tests, apart from the `Hub` glue in
`lib.rs` (`room/src/room.rs`, `room/src/hidden.rs`, `rating/src/elo.rs`,
`ranked/src/queue.rs`), so they read and test without the platform.

## Build and test

Once per machine: install Rust with [rustup](https://rustup.rs) (`winget install Rustlang.Rustup`;
open a new terminal afterwards so `cargo` is on the path), then add the platform's target:
`rustup target add wasm32-unknown-unknown`.

```powershell
cd hubs
cargo test                       # every hub's tests
cargo test -p room               # one hub's
cargo test -p room hidden::      # the tests whose name starts with this
cargo clippy --all-targets       # Rust's linter: common mistakes and unidiomatic code
cargo fmt                        # formats the code the standard way
cargo build --release --target wasm32-unknown-unknown   # what the platform builds
```

The tests run natively against `ckx_sdk::testing` (a fake platform with a test clock). They do
not check what only the platform enforces: fuel, memory, deadlines and the manifest's `calls`.
`cargo doc --open` shows the code's documentation, and `ckx-sdk`'s, in the browser.

## Reading the code

Each file starts with what it does; the tests at the bottom of each show it in use. An order
that brings in Rust a little at a time:

| File | What it shows of Rust |
|---|---|
| `rating/src/elo.rs` | Functions, structs, iterator chains (`iter().filter().map().sum()`), `match`, unit tests. |
| `rating/src/settings.rs` | `const` data, struct update syntax (`..DEFAULT`), `Option` (`or_else`, `unwrap_or`), closures. |
| `rating/src/lib.rs` | Enums that hold data, `serde` derives, `Result` and `?`, `&self` and `&mut self`, the `Hub` trait. |
| `room/src/secure_rng.rs` | Arrays, bit operations, wrapping arithmetic, testing against a published answer. |
| `room/src/hidden.rs` | Tagged enums read from data (`#[serde(tag = "op")]`), maps, all-or-none by working on a copy. |
| `room/src/room.rs` | A state machine (`Phase`), borrowing rules in practice, a struct that borrows (`View<'a>`). |
| `ranked/src/queue.rs` | Internally tagged enums as answers (`#[serde(tag = "state")]`), `let ... else`, sorting by a key, a greedy search. |
| `room/src/lib.rs`, `rooms/src/lib.rs`, `ranked/src/lib.rs` | The platform: calls, timers, topics, and hubs calling each other. |

[The Rust Book](https://doc.rust-lang.org/book/) explains each idea; `ckx-sdk`'s own docs are on
[docs.rs](https://docs.rs/ckx-sdk/0.15.0).

## Deploy

The platform builds the crates from source; nothing is compiled here. Ask before deploying to a
shared app: it replaces the live version for every player.

1. Make the deploy script (it packs the four crates with the starters the app already runs:
   `world`, `matchmaker`, `session`):

   ```powershell
   .\hubs\deploy\make-deploy.ps1 -AppId 83702098168832
   ```

2. Sign in to [Studio](https://studio.dev.crowdedkingdoms.com) with a role that has
   `manage_compute`, open the app, open DevTools (F12) > Console, and paste the contents of
   `hubs/deploy/out/deploy-<app id>.js`. It builds (about a minute), then deploys the next
   version, and logs `live: version N`.
3. Check the app's **ck-exec** tab: seven node types, version N.

4. Check the deploy online with two accounts that can play the app (confirmed email, documents
   accepted). `tools/hubs_online_check.gd` signs both in and plays through a private room
   (invite, hidden piles and counters, dice, a result), the rating change, and a ranked-queue
   match, in the pool `hubcheck:ranked` so no real ladder moves. It prints one `PASS`/`FAIL`
   line per check; the exit code is the number that failed:

   ```powershell
   $env:CROWDY_CHECK_A_EMAIL = "..."; $env:CROWDY_CHECK_A_PASSWORD = "..."
   $env:CROWDY_CHECK_B_EMAIL = "..."; $env:CROWDY_CHECK_B_PASSWORD = "..."
   godot --headless --path . -s res://tools/hubs_online_check.gd
   ```

To undo: the ck-exec tab's Versions list rolls back (`execActivateVersion`). Hubs keep their
state across versions: a new version loads the old one's snapshots.

### Secret seeds

ck-exec gives a hub no random source, and the SDK's `kit::Rng` can be predicted by anyone who
sees a few of its numbers. So `rooms` and `room` draw from ChaCha20 (`secure_rng.rs`), keyed by
their type's `seed_b64`: 32 random bytes `make-deploy.ps1` makes afresh each time. That key is
what keeps decks, dice, room keys and codes unpredictable:

- `hubs/deploy/out/` is git-ignored; don't share the script it holds.
- A hub that starts without a 32-byte seed logs a warning and runs with guessable numbers.
- A running room keeps its stream across redeploys (it is in its snapshot), so a new seed only
  affects rooms opened after it.

`secure_rng.rs` is in both `rooms/src/` and `room/src/`, because the platform builds each crate
alone. Keep the two copies the same.

### Manifest entries

`make-deploy.ps1` adds these types (parents and `calls` are what the platform enforces):

| Type | Parent | Calls |
|---|---|---|
| `rating` | `world` | none |
| `rooms` | `world` | `room` |
| `room` | `rooms` | `rooms`, `rating` |
| `ranked` | `world` | `rating`, `rooms` |

Only hubs whose `calls` list a type can reach its hub-only methods (`rating.record`,
`rating.ratings`, `rooms.create_ranked`, `rooms.update`, `room.open`, ...); the hubs also
refuse them from players.

## Limits

- A snapshot is at most 8 MiB. A `rating` pool keeps about 1 KB per player (20 games of
  history), so a pool holds some thousands of players; a room keeps up to 5,000 moves.
- The `rooms` directory is one hub for the whole app; split it by key (`rooms` of `chess`,
  `go`, ...) if it ever becomes the bottleneck. A room sends its changes to the directory that
  made it.
- Any player can create a ranked room, so two accounts could trade wins. When that matters,
  have players reach ranked rooms only through `ranked` queues (the game decides which it
  offers; the hubs still take `ranked` from `rooms.create`).
- A `ranked` queue holds at most 10,000 waiting players, and matches greedily once a second:
  with parties of several sizes it can miss a combination that would fit.
