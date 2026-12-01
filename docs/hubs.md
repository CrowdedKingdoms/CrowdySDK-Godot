# Hub contract: ratings and rooms

What the `rating`, `rooms` and `room` hubs must answer for the SDK's `CrowdyRatings`,
`CrowdyRoomDirectory` and `CrowdyRoom` (see the [SDK README](../addons/crowdy_sdk/README.md)),
and what the `matchmaker` must do differently for ranked play. They are ck-exec hubs written in
Rust with `ckx_sdk::kit`, like the starters, and deployed to the app the same way. This file is
the spec they are built from. The SDK side exists; the hubs do not yet.

All three follow the kit protocol (CrowdyCPP `crowdy/kit/protocol.hpp`):

- Every call that changes state accepts an `action_id`, and a call sent again with the same one
  gets the first answer. The SDK sends one with every such call.
- A refusal is `kit:<code>: <text>`. The SDK passes `<code>` to the game as `error_code`.
- Topics have no access control, so nothing private is ever published. Private data is read
  with a call the hub answers for its caller, and a `changed` message (`who`, `what`) tells the
  players concerned to read it again.
- Players are the platform's player ids (`caller.player`). A hub-to-hub call is `caller.instance`.

The hubs know nothing of any game's rules: one deployment serves every game of the app. A room's
`game` is an opaque id, and its `config`, moves and `state` are opaque game data.

## `rating` (key: the pool, such as `chess:ranked`)

Keeps one Elo rating per player per pool. Ratings change only on a `record` from the `room`
hub. Players can never set them.

| Call | Caller | Args | Answer |
|---|---|---|---|
| `me` | player | none | the caller's entry |
| `lookup` | player | `{players: [id]}` (1 to 100) | entries, in the same order |
| `top` | player | `{limit, offset}` (limit 1 to 100) | entries, best first |
| `around` | player | `{radius}` (0 to 50) | entries ranked within `radius` of the caller |
| `history` | player | `{limit}` (1 to 100) | the caller's last games, newest first: `{room, at, before, after, result, opponents}` |
| `record` | instance (`room`) | `{room, players: [id], result}` | the new entries; `forbidden` from a player |
| `ratings` | instance (`matchmaker`) | `{players: [id]}` | `{<id>: rating}` |

An entry is `{player, rating, games, wins, losses, draws, rank, provisional}`. A player with no
games has the pool's starting rating (config `start`, default 1200) and `rank` null.
`provisional` is true for the first `provisional_games` (default 10).

- Elo: expected score `E = 1 / (1 + 10^((Rb - Ra) / 400))`, new rating `Ra + K (S - E)`.
  `K` from config: `k` (default 32), `k_provisional` (default 40). Ratings are integers.
- A game with more than two players (`ranking`) is rated as each pair of players, the K factor
  divided by `players - 1`.
- `record` is answered once per `room` (the room's key works as its action id).
- Topic `board`: snapshot `{top: [entries] (10), entries: count}`, published after each change.

## `matchmaker` (ranked queues)

The starter's queue, with three changes when the queue's config names a `pool`:

1. `join` ignores the `rating` it is sent and asks `rating.ratings` for the player's (a party
   uses its members' average). The matching window and its widening stay as the starter has
   them.
2. A `proposed` place carries `ratings: {<id>: rating}` for the proposed players.
3. When everyone accepts, it asks `rooms.create_ranked` for a room reserved for those players
   and answers `matched` with that room's key as `session`.

## `rooms` (key: the directory, default `main`)

Creates rooms and holds the public listing and each player's invites.

| Call | Caller | Args | Answer |
|---|---|---|---|
| `create` | player | `{game, name?, visibility?, max_players?, min_players?, spectators?, ranked?, config?}` | `{key, code}` |
| `list` | player | `{game?, phase?, open?, limit?, after?}` | `{rooms: [summary], next}` (public rooms only) |
| `find` | player | `{code}` | `{key, game, visibility}`; `not_found` |
| `invites` | player | none | the caller's invites `[{room, game, name, from, role, at}]` |
| `decline` | player | `{room}` | true |
| `create_ranked` | instance (`matchmaker`) | `{game, pool, players: [id]}` | `{key}` |
| `update` | instance (`room`) | the room's summary, or `{key, closed: true}` | true |
| `invite` / `uninvite` | instance (`room`) | `{room, player, role, from}` | true |

- `create` makes a room key that cannot be guessed (at least 96 random bits), and a 6-character
  code from an alphabet without look-alikes (no `0 O 1 I`). It then calls `room.open` on that key
  with the options and the creator as host. Defaults: `visibility: public`, `max_players: 2`,
  `min_players: 2`, `spectators: anyone` (public) or `invited` (private).
- A summary is `{key, game, name, host, phase, players, max_players, spectators, ranked}` (counts,
  not ids). Private rooms are never listed or published.
- Topic `rooms`: snapshot `{rooms: [summary]}` of the public rooms still in `lobby` or `playing`
  (at most 200, newest first; `list` pages through all). The same topic carries `changed`
  messages with `what: "invites"` for players whose invites changed.
- Invites expire with their room. `decline` removes one and tells the room.

## `room` (key: from `rooms.create`)

One game, from lobby to result.

| Call | Caller | Args | Answer / refusals |
|---|---|---|---|
| `open` | instance (`rooms`) | the options, `host`, `code`, `reserved?` | true; `conflict` if already open |
| `state` | player | none | the room (below); `forbidden` to others when private |
| `private` | player | none | the caller's own view: `{piles: {name: [item]}, data}` (empty for spectators and others) |
| `join` | player | `{code?}` | true; `forbidden`, `full`, `started`, `reserved` |
| `spectate` | player | `{code?}` | true; `forbidden`, `full` |
| `leave` | player | none | true (in `playing`, a player leaving resigns) |
| `invite` | host | `{player, role}` (`player` or `spectator`) | true; `forbidden`, `full` |
| `uninvite`, `kick` | host | `{player}` | true; `forbidden` |
| `configure` | host, in `lobby` | `{name?, visibility?, max_players?, spectators?, config?}` | true |
| `ready` | player | `{ready}` | true; `not_member` |
| `start` | host | none | true; `forbidden`, `not_ready`, `too_few_players`, `started` |
| `act` | player, on their turn | `{move, state?, next?, ops?, private?}` | true; `not_your_turn`, `finished`, `bad_request` (an op that cannot apply) |
| `report` | player, in `playing` | `{winner}`, `{draw: true}` or `{ranking: [id]}` | true; `conflict` once a different result stands |
| `resign` | player, in `playing` | none | true |

The room: `{key, game, name, visibility, code, host, phase, players, spectators, invited:
[{player, role}], ready, turn, config, moves: [{player, move, at}], state, result, ranked}`.
`code` is only in members' answers.

- Who may read and join: anyone for a public room; for a private one, members, invited players,
  and anyone giving the right `code`. `spectators: none` refuses every spectator; `invited`
  takes only spectator invites (or the code).
- `act` appends the move, sets `state` when given, and passes the turn to `next` if it is a
  player, otherwise to the next seat. Moves are not checked: each game checks the moves it
  receives (and reports a cheat by not confirming the result).
- `report`: the result stands when every player still seated has reported the same one; a
  `resign` or a player leaving stands at once. When reports differ the room becomes `finished`
  with `result: {disputed: true}` and is not rated. After a turn time-out (config `turn_ms`,
  default none) with no move, the room may call it for the waiting side.
- Hidden information, without the hub knowing any rules, is held in **piles**: named lists of
  items (cards, tiles, roles; any hub data). The game declares them in `config.piles` at
  creation: `{<name>: {visibility, items?, per_player?}}`. `visibility` is `secret` (nobody
  reads it: a deck), `owner` (one player: with `per_player: true` there is one pile per player,
  named `<name>:<id>`, such as `hand:17`), or `public` (in `state.piles` for everyone: a discard
  pile). `start` fills piles from `items` and shuffles `secret` ones with the hub's own random
  source, so no player ever knows the order.
- `act`'s `ops` change piles in order, all or none: `{op: "shuffle", pile}`,
  `{op: "move", from, to, count?, items?, top?}` (`count` items from the top of a secret pile,
  or the listed `items` from a pile the caller may read; `hand` means the caller's own `hand:<id>`),
  and `{op: "reveal", pile, items?}` (copies items of the caller's own pile into the public
  `state.revealed` for everyone). A player may only take named items out of piles they can read.
- `act`'s `private` (`{<id>: data}`) sets players' private `data` (a secret role the mover
  assigned, for games where the mover may know it). `private` answers each player only their own
  piles and `data`, and a `changed` with `what: "private"` goes to the players whose view changed.
- Spectators and others see piles only as counts in `state.pile_sizes` (`{name: count}`), until
  the game is `finished`: then `state.final` holds every pile and private `data`, unless
  `config.reveal_at_end` is false.
- When a result stands: `phase: finished`, `result` set, and, if `ranked`, `rating.record` on
  the pool.
- Every change sends a `changed` message with `what: "room"` to members, spectators and
  invited players on topic `room` (no state on the topic itself), and `rooms.update` for public
  rooms. Invites and uninvites go to `rooms.invite` / `rooms.uninvite`.
- A room left empty, or idle in `lobby` for `lobby_idle_ms` (default 10 minutes), closes.
