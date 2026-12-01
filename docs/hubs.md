# Hub contract: ratings, ranked matchmaking and rooms

What the `rating`, `ranked`, `rooms` and `room` hubs answer for the SDK's `CrowdyRatings`,
`CrowdyKit.ranked_queue()`, `CrowdyRoomDirectory` and `CrowdyRoom` (see the
[SDK README](../addons/crowdy_sdk/README.md)). They are ck-exec hubs written in Rust with
`ckx_sdk::kit`, like the starters. Their source, tests and deploy guide are in
[hubs/](../hubs/README.md).

All four follow the kit protocol (CrowdyCPP `crowdy/kit/protocol.hpp`):

- Every call that changes state accepts an `action_id`, and a call sent again with the same one
  gets the first answer. The SDK sends one with every such call.
- A refusal is `kit:<code>: <text>`. The SDK passes `<code>` to the game as `error_code`.
- Topics have no access control, so nothing private is ever published. Private data is read
  with a call the hub answers for its caller, and a `changed` message (`who`, `what`) tells the
  players concerned to read it again.
- Players are the platform's player ids (`caller.player`). A hub-to-hub call is `caller.instance`;
  the manifest's `calls` decides which types may make one (see the deploy guide).

The hubs know nothing of any game's rules: one deployment serves every game of the app. A room's
`game` is an opaque id, and its `config`, moves and `state` are opaque game data.

## `rating` (key: the pool, `<game>:<queue>`, such as `chess:ranked`)

Keeps one Elo rating per player per pool. Ratings change only on a `record` from the `room`
hub. Players can never set them.

| Call | Caller | Args | Answer |
|---|---|---|---|
| `me` | player | none | the caller's entry |
| `lookup` | player | `{players: [id]}` (1 to 100) | entries, in the same order |
| `top` | player | `{limit, offset}` (limit 1 to 100) | entries, best first |
| `around` | player | `{radius}` (0 to 50) | entries ranked within `radius` of the caller (none while unranked) |
| `history` | player | `{limit}` (1 to 100) | the caller's last games, newest first: `{room, at, before, after, result, opponents}` (the hub keeps 20) |
| `record` | instance (`room`) | `{room, players: [id], result}` | the new entries; `forbidden` from a player |
| `ratings` | instance (`ranked`) | `{players: [id]}` | `{<id>: rating}` |

An entry is `{player, rating, games, wins, losses, draws, rank, provisional}`. A player with no
games has the pool's starting rating and `rank` null. Equal ratings rank by games played, then
by player id.

- **Settings per pool**, in code (`hubs/rating/src/settings.rs`), so a change applies to every
  pool from the next deploy: `system` (only `elo` so far), `start` (default 1200), `k` (32),
  `k_provisional` (40, for the first `provisional_games`: 10), and `floor` (100: no rating goes
  below it). A pool takes its own entry, else its game's (`chess` covers every chess queue),
  else the defaults.
- Elo: expected score `E = 1 / (1 + 10^((Rb - Ra) / 400))`, new rating `Ra + K (S - E)`.
  Ratings are integers.
- A game with more than two players is rated as each pair of players, the K factor divided by
  `players - 1`. Two players with the same place are compared only in a draw: teammates
  (`winners`) are not rated against each other, the players behind a lone `winner` are not
  rated against each other, and a co-op game (everyone or nobody in `winners`) changes no
  rating, though it counts as a game won or lost.
- `record` is answered once per `room` (the room's key works as its action id, for a day).
- Topic `board`: snapshot `{top: [entries] (10), entries: count}`, published after each change.

## `ranked` (key: the pool, `<game>:<queue>`, such as `chess:ranked`)

A matchmaking queue for rated games: one per rating pool, so it matches by that pool's ratings.
It speaks the starter `matchmaker`'s protocol (CrowdyCPP's `MatchQueue`, the SDK's
`CrowdyMatchQueue`), with three differences:

1. `join` ignores the `rating` it is sent: it asks `rating.ratings` of the same pool. A party
   waits as one ticket, rated at its members' average.
2. A `proposed` place carries `ratings: {<id>: rating}` for the proposed players.
3. When everyone accepts, it asks `rooms.create_ranked` for a room reserved for those players,
   rated in the pool, and answers `matched` with that room's key as `session`.

| Call | Caller | Args | Answer / refusals |
|---|---|---|---|
| `join` | player | none (alone), `{party: [id]}` (as a party's leader), or `{leader}` (confirming a party) | the caller's place; `conflict` (in a match, a forming party, or a queued party), `limit` (party size), `forbidden` (not in that party), `full`, `bad_request` (a key that is not `<game>:<queue>`), `unavailable` (the rating hub did not answer) |
| `leave` | player | none | the place (`idle`). A queued or forming party leaves whole; leaving a proposal declines it. |
| `accept` | player | none | the place: `proposed`, or `matched` once everyone has; `not_found` with no match to accept; `unavailable` if the room could not be made (everyone goes back to the queue) |
| `decline` | player | none | the place (`idle`); `not_found`. The others go back to the queue, keeping their place in line. |
| `status` | player | none | the place |

A place is `{state: "idle"}`, `{state: "party", leader, members, confirmed, expires_in_ms}`,
`{state: "queued", rating, waited_ms, window}`, `{state: "proposed", players, accepted,
ratings, expires_in_ms}`, or `{state: "matched", session}` (kept 10 minutes).

- **Settings per queue**, in code (`hubs/ranked/src/settings.rs`), looked up like the rating
  hub's (the pool, then its game, then the defaults): `players` per match (default 2),
  `window` (100: how far apart ratings may be when a player starts waiting), `widen_per_s`
  (10), `window_max` (1000), and the `directory` that makes the rooms (`main`). There is no
  `configure` call.
- **Player count from the name.** A queue whose name ends in `-<n>p`, `n` from 2 to 64
  (`ludo:casual-4p`), matches `n` players, with its game's other settings; an entry for the
  whole queue still wins. The queue is also the rating pool, so each player count keeps its own
  ratings, and the room it makes has exactly `n` seats.
- **Matching**, once a second: the oldest ticket first, with the tickets closest to its
  rating, while every ticket in the match accepts the spread between the lowest and highest
  rating in it (its window: `window + widen_per_s × seconds waited`, at most `window_max`).
  Greedy: with parties of several sizes it can miss a combination that would fit.
- A party has fewer players than a match (`limit` otherwise), so it always plays others. Its
  members confirm within 60 seconds, else it dissolves. A proposal waits 15 seconds: then the
  tickets whose members all accepted go back to the queue, keeping their place, and the rest
  leave it.
- Ratings are read when a player joins (joining again while waiting alone reads them again).
- Topic `queue`: snapshot `{waiting, proposals, forming}`, counts only, published when they
  change. A waiting client asks `status` (the SDK's `watch()`).

## `rooms` (key: the directory, default `main`)

Creates rooms and holds the public listing and each player's invites.

| Call | Caller | Args | Answer |
|---|---|---|---|
| `create` | player | `{game, name?, visibility?, max_players?, min_players?, spectators?, ranked?, config?}` | `{key, code}` |
| `list` | player | `{game?, phase?, open?, limit?, after?}` | `{rooms: [summary], next}` (public rooms only) |
| `find` | player | `{code}` | `{key, game, visibility}`; `not_found` |
| `invites` | player | none | the caller's invites `[{room, game, name, from, role, at}]` (at most 50) |
| `decline` | player | `{room}` | true |
| `register` | player | none | `{player, gamertag, disambiguation}`: the caller, as the platform names them; `unavailable` if the platform did not answer |
| `find_player` | player | `{gamertag, disambiguation?}` | `{players: [{player, gamertag, disambiguation}]}` (at most 10); `bad_request` (not 1 to 64 characters) |
| `create_ranked` | instance (`ranked`) | `{game, pool, players: [id]}` | `{key}` |
| `update` | instance (`room`) | the room's summary | true |
| `close` | instance (`room`) | `{key}` | true |
| `invite` / `uninvite` | instance (`room`) | `{room, player, role, from}` / `{room, player}` | true |

- `create` makes a room key of 128 random bits and a 6-character code from an alphabet without
  look-alikes (no `0 O 1 I`), both from the hub's secret random source. It then calls
  `room.open` on that key with the options, the creator as `host`, the `code` and its own key as
  `directory`, and answers once the room has opened (a refusal of the options is the room's).
  Defaults: `visibility: public`, `max_players: 2`, `min_players: 2`, `spectators: anyone`
  (public) or `invited` (private). `ranked` is a rating pool (`chess:ranked`), or absent.
- A summary is `{key, game, name, visibility, host, phase, players, max_players, spectators,
  ranked}` (counts, not ids). Rooms send it on every change, private ones too (so a room that
  turns private leaves the listing), but private rooms are never listed or published.
- Topic `rooms`: snapshot `{rooms: [summary]}` of the public rooms still in `lobby` or `playing`
  (at most 200, newest first; `list` pages through all, finished ones too). The same topic
  carries `changed` messages with `what: "invites"` for players whose invites changed.
- Invites expire with their room (`close`). `decline` removes one and tells the room
  (`room.declined`).
- **Finding players by gamertag.** The platform names a player id (`playerProfiles`, which the
  SDK reads directly) but has no search the other way for players, so the directory keeps an
  index. `register` adds the caller under the gamertag the platform gives (`players.get`, scope
  `players.read`), never one the caller sends. `find_player` matches whole gamertags in any
  case (and the disambiguation when given), then checks each match with the platform, leaving
  out players who changed gamertag since. Only players who registered can be found: the SDK
  registers when the game watches its invites. An erased account leaves the index and its
  invites go.

## `room` (key: from `rooms.create`)

One game, from lobby to result.

| Call | Caller | Args | Answer / refusals |
|---|---|---|---|
| `open` | instance (`rooms`) | the options, `host?`, `code`, `directory`, `reserved?` | the summary; `conflict` if already open |
| `state` | player | `{code?}` | the room (below); `forbidden` to others when private; `not_found` before `open` |
| `private` | player | none | the caller's own view: `{piles: {name: [item]}, counters: {name: n}, data}`, per-player ones by full name (`hand:17`, `gold:17`); empty for spectators and others |
| `join` | player | `{code?}` | true; `forbidden`, `full`, `started`, `reserved`, `finished` |
| `spectate` | player | `{code?}` | true; `forbidden`, `full` |
| `leave` | player | none | true (in `playing`, a player leaving resigns); `not_member` |
| `invite` | host | `{player, role}` (`player` or `spectator`) | true; `forbidden`, `full`, `started` (a player invite once the game is on) |
| `uninvite`, `kick` | host | `{player}` | true; `forbidden` (kicking a player in a game) |
| `configure` | host, in `lobby` | `{name?, visibility?, max_players?, spectators?, config?}` | true |
| `ready` | player | `{ready}` | true; `not_member` |
| `start` | host | none | true; `forbidden`, `not_ready`, `too_few_players`, `started` |
| `act` | player, while waiting to move | `{move, state?, next?, ops?, private?}` | true; `not_your_turn`, `finished`, `bad_request`, `limit` (5,000 moves), and an op's refusal (below) |
| `report` | player, in `playing` | `{winner}`, `{draw: true}`, `{ranking: [id]}` or `{winners: [id]}` | true; `conflict` once a different result stands |
| `resign` | player, in `playing` | none | true |
| `declined` | instance (`rooms`) | `{player}` | true |

The room: `{key, game, name, visibility, code, host, phase, players, spectators, invited:
[{player, role}], ready, turn, waiting, min_players, max_players, allow_spectators, config,
moves: [{player, move, at, rolls?, revealed?} or {player, at, resigned: true}], state, result,
ranked, resigned}`. `code` is only in members' answers. `phase` is `lobby`, `playing`, `finished`, or `closed`. `waiting` is
who may move now, and `turn` the first of them.

- Who may read and join: anyone for a public room; for a private one, members, invited players,
  and anyone giving the right `code`. `spectators: none` refuses every spectator; `invited`
  takes only spectator invites (or the code).
- **Turns.** `start` makes the first seat wait to move. `act` appends the move, sets `state`
  (an object) when given, and takes the mover out of `waiting`. When nobody is left waiting,
  `next` says who moves: a player id, or a list of ids who then each move once, in any order
  (simultaneous turns: sealed bids, drafting). Only players still in the game count; without
  `next` (or with none of them left) the turn passes to the next seat. While others are still
  waiting, a move with `next` is refused (`bad_request`): the last of them decides.
- Moves are not checked: each game checks the moves it receives (and reports a cheat by not
  confirming the result).
- `report`: the result stands when every player still seated has reported the same one (the
  same `winners` in any order); a `resign` or a player leaving stands at once. When reports differ the room becomes `finished`
  with `result: {disputed: true}` and is not rated. In a game of more than two, the others play
  on after a resignation; the last one left wins, and the result is a `ranking` with those who
  resigned after them, the latest first.
- **Leaving in the move log.** A player who resigns, leaves or runs out of time gets an entry
  `{player, at, resigned: true}` (no `move`) in `moves`, where it happened, so every client and
  spectator replaying the log removes that seat at the same point of the game. `resigned` lists
  the same players. These entries count toward the 5,000 but are never refused for it.
- The hub reads a few keys of `config`; the rest is the game's own:
  `piles` and `counters` (below), `turn_ms` (the time to move, at least 1000, default none:
  when it runs out, everyone still waiting resigns; a round of simultaneous moves shares one
  clock), `lobby_idle_ms` (default 10 minutes), and `reveal_at_end` (default true).

### Hidden information: piles and counters

Without the hub knowing any rules, hidden information is held in **piles** (named lists of
items: cards, tiles, roles; any hub data) and **counters** (named whole numbers: gold, wood).
The game declares them in `config` at creation:

```text
piles:    {<name>: {visibility, items?, per_player?, writable?}}
counters: {<name>: {visibility, start?, min?, per_player?}}     (start 0, min 0)
```

`visibility` is `secret` (nobody reads it: a deck), `owner` (one player: with `per_player: true`
there is one per player, named `<name>:<id>`, such as `hand:17`), or `public`. A name has no
`:`. `start` makes the piles from `items` (each player gets a copy of a per-player pile's items)
and shuffles `secret` ones. A `writable` pile also takes new items a player makes up (`put`): a
sealed bid or a hidden choice, revealed later.

`act`'s `ops` change them in order, all or none. In an op, a per-player pile's bare name
(`hand`) means the caller's own (`hand:<id>`).

| Op | Does | Refusals |
|---|---|---|
| `{op: "move", from, to, count?, items?, top?}` | Moves `count` items from the top of any pile, or the listed `items` out of a pile the caller can read, onto the top of `to` (its bottom with `top: false`). | `empty`, `forbidden`, `not_found`, `limit` (1,000 items a pile) |
| `{op: "shuffle", pile}` | Puts a pile in a new random order. | `not_found` |
| `{op: "put", pile, items}` | Adds new items to the top of a `writable` pile: the caller's own, or a public one. | `forbidden`, `limit` |
| `{op: "reveal", pile, items?}` | Shows items of the caller's own pile (all of it without `items`) to everyone, in the move's `revealed: [{player, pile, items}]`. | `forbidden`, `not_found` |
| `{op: "roll", dice, sides, to?}` | Throws 1 to 100 dice of 2 to 1,000 sides. The numbers go in the move's `rolls`, or into the pile `to`: the caller's own (`hand`: a hidden roll), or any pile by its full name (`cup:17`: hidden dice rolled for another player, which the roller cannot read). | `bad_request`, `not_found`, `limit` |
| `{op: "add", counter, amount}` | Adds `amount` (less than 0 takes away) to any counter. | `insufficient` (below its `min`) |
| `{op: "transfer", from, to, amount}` | Moves `amount` (more than 0) from one counter to another. | `insufficient` |

A refusal names the op that failed (`op 1: ...`). A player may take a card blind from another's
hand (`count`), or take from another's hidden counter (`add`), as many games allow; a refusal
then says only that it could not be done.

- Every random number (shuffles, dice, room keys and codes) comes from the hub's ChaCha20
  stream, keyed by the type's secret seed, so no player can predict one, however many they see.
- `act`'s `private` (`{"<id>": data}`) sets players' private `data` (a secret role the mover
  assigned, for games where the mover may know it). `private` answers each player only their own
  piles, counters and `data`, and a `changed` with `what: "private"` goes to the players whose
  view changed.
- Everyone sees, merged into `state` once the game starts: `piles` (the public ones),
  `pile_sizes` (`{name: count}` of every pile) and `counters` (the public ones). These names
  are the hub's: a game's own state should not use them. Once the game is over, `state.final`
  holds every pile, counter and private `data`, unless `config.reveal_at_end` is false.
- When a result stands: `phase: finished`, `result` set, and, if `ranked`, `rating.record` on
  the pool (tried again every 30 seconds until the rating hub takes it).
- Every change sends a `changed` message with `what: "room"` to members, spectators and
  invited players (before and after the change, so a kicked player hears of it) on topic
  `room` (no state on the topic itself), and the summary to `rooms.update`. Invites and
  uninvites go to `rooms.invite` / `rooms.uninvite`.
- A room left empty in `lobby` or `finished`, or idle there for `lobby_idle_ms`, closes: phase
  `closed`, and `rooms.close`.
