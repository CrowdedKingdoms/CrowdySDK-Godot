# Making turn-based games with rooms

How to build a turn-based multiplayer game (board, card, dice, party games) on the SDK's
`CrowdyRoomDirectory`, `CrowdyRoom`, `CrowdyRatings` and the ranked queue. The API reference is the
[SDK README](../addons/crowdy_sdk/README.md); the exact hub contract is [hubs.md](hubs.md);
the hubs themselves (and how to deploy them) are in [hubs/](../hubs/README.md).

## How it works

One deployment of the `rooms`, `room`, `rating` and `ranked` hubs serves every game of an app. The hubs
never know a game's rules. They keep:

- who is in a room (players, spectators, invites, a join code) and its lobby;
- whose turn it is, and every move in order;
- hidden information: decks, hands and resources nobody else can read;
- random numbers no player can predict (dice, shuffles);
- the result, and Elo ratings for ranked games, with a matchmaking queue by rating.

**Your game client runs the rules.** Every client applies each move it receives to its own copy
of the game, and checks it. The hub does not stop an illegal move; the honest players see it,
they report a result that differs from the cheater's, and the game ends `disputed` and unrated.
So:

1. Send every move with `act()`, including the public game state after it (`state`).
2. On `state_changed`, read the new moves from `state.moves`, check each one, and apply it.
3. At the end, every player reports the result they computed with `report_result()`.

A game whose moves the server itself must judge (anti-cheat for high stakes) needs a hub of its
own; everything below still applies around it.

## The flow of one game

```gdscript
const GAME := "checkers"
var room: CrowdyRoom

# The host creates a room; it answers the room's key and a 6-character code to share.
func host_game() -> void:
	var created: CrowdyResult = await Crowdy.kit.rooms().create({
			"game": GAME, "max_players": 2, "visibility": "private"}).completed
	if not created.ok:
		push_error(created.error_message)
		return
	_show_code(created.data.code)
	await _open(created.data.key)

# A friend finds the room by its code and takes a seat (a private room needs the code or an
# invite). Join before watching: a private room shows its state only to those in it.
func join_game(code: String) -> void:
	var found: CrowdyResult = await Crowdy.kit.rooms().find(code).completed
	if not found.ok:
		return  # error_code "not_found": no room has that code
	var joined: CrowdyResult = await Crowdy.kit.room(found.data.key).join(code).completed
	if joined.ok:
		await _open(found.data.key)

func _open(key: String) -> void:
	room = Crowdy.kit.room(key)
	room.state_changed.connect(_on_room_changed)
	await room.watch().completed  # reads the room now, and again after every change

# Everyone readies up; the host starts once all are ready.
func _on_ready_pressed() -> void:
	await room.ready().completed

func _on_start_pressed() -> void:
	if room.is_host():
		await room.start_game().completed

func _on_room_changed(state: Dictionary) -> void:
	match state.phase:
		"lobby":
			_show_lobby(state.players, state.ready)
		"playing":
			_apply_new_moves(state.moves)
			_show_turn(room.is_my_turn())
		"finished":
			_show_result(state.result)
		"closed":
			_leave_screen()
```

Public rooms show up in `Crowdy.kit.rooms().list({"game": GAME, "open": true})` and in the live
listing `rooms().watch()` / `get_rooms()`. Invites arrive in `rooms().watch_invites()`.

A room goes `lobby` → `playing` → `finished`, and `closed` once everyone has left or it sat idle
(10 minutes by default). In `playing`, a player who leaves resigns.

## Player names

Rooms, invites and queues carry player ids. Show gamertags instead, and invite by gamertag:

```gdscript
# Names for everyone in the room (up to 100 ids a call): {id: {gamertag, disambiguation}}.
var names: CrowdyResult = await Crowdy.identity.fetch_player_profiles(
		PackedInt64Array(room.get_state().players)).completed
# A friend by gamertag: the directory finds players whose game watches its invites.
var found: CrowdyResult = await Crowdy.kit.rooms().find_player("Ada").completed
```

## Moves and turns

```gdscript
# A move: what was played, and the public state after it.
await room.act({"move": {"from": "c3", "to": "d4"}, "state": {"board": board_string}}).completed
```

- `move` is anything your game understands (a string, a Dictionary). It lands in
  `state.moves` as `{player, move, at}` for every client to apply.
- `state` (a Dictionary) is the public game state after the move; it replaces the previous one.
  Late joiners and spectators read it instead of replaying every move.
- Without `next`, the turn passes to the next seat. Refusal `not_your_turn` otherwise.

Who moves next is the mover's call:

| Situation | `next` |
|---|---|
| Normal turn order | leave it out |
| Extra turn (rolled a six) | the mover's own id |
| Skip a player, reverse direction | the id of whoever plays next |
| **Simultaneous turns** (sealed bids, drafting, rock-paper-scissors) | a list of ids: each of them moves once, in any order |

With simultaneous turns, `state.waiting` lists who still has to move (`is_my_turn()` is true
for each of them). Only the last one to move may send `next` and so decides what follows.
A move itself is public, so hidden choices go in a writable pile (below) and are revealed in
a second round:

```gdscript
# Config: {"piles": {"choice": {"visibility": "owner", "per_player": true, "writable": true}}}
# Round 1, every player at once (someone sent "next": [all player ids]): seal a choice.
await room.act({"move": "chose", "ops": [{"op": "put", "pile": "choice", "items": ["rock"]}]}).completed
# Round 2 (the last to choose sent "next": [all player ids] again): show it.
await room.act({"move": "show", "ops": [{"op": "reveal", "pile": "choice"}]}).completed
# Every client now finds each player's choice in the moves' `revealed` lists.
```

A game can set a time limit per turn: `config.turn_ms` (at least 1000). When it runs out, every
player still waiting resigns. A round of simultaneous moves shares one clock.

## Hidden information: piles

Declare piles in `config.piles` when you create the room. Each has a `visibility`:

| `visibility` | Who reads it | Example |
|---|---|---|
| `secret` | nobody (shuffled by the hub at start) | a draw deck |
| `owner` | one player; needs `per_player: true` | each player's hand |
| `public` | everyone, in `state.piles` | a discard pile, the table |

`per_player: true` makes one pile per player, named `<name>:<player id>` (`hand:17`). In an op,
the bare name (`hand`) means the caller's own. `items` fills a pile at start (each player gets
a copy for a per-player pile). Items are any data: `"7H"`, `{"suit": "H", "rank": 7}`.

```gdscript
await Crowdy.kit.rooms().create({"game": "crazy_eights", "max_players": 4, "config": {"piles": {
		"deck": {"visibility": "secret", "items": DECK},          # 52 cards, shuffled at start
		"hand": {"visibility": "owner", "per_player": true},
		"discard": {"visibility": "public"}}}}).completed

# Deal 5 cards to each player: the first player's opening move, who then plays first.
var ops := []
for id in room.get_state().players:
	ops.append({"op": "move", "from": "deck", "to": "hand:%d" % id, "count": 5})
await room.act({"move": "deal", "ops": ops, "next": Crowdy.kit.get_player_id()}).completed

# A turn: play a card from the hand, or draw one.
await room.act({"move": "play", "ops": [
		{"op": "move", "from": "hand", "to": "discard", "items": ["7H"]}]}).completed
await room.act({"move": "draw", "ops": [
		{"op": "move", "from": "deck", "to": "hand", "count": 1}]}).completed

# My hand, read for me alone; private_changed fires when it changes.
var my_hand: Array = room.get_private().piles["hand:%d" % Crowdy.kit.get_player_id()]
```

| Op | Does |
|---|---|
| `{"op": "move", "from", "to", "count"}` | Moves `count` items from the top of any pile, unseen (drawing, or taking a random card from someone's shuffled hand). |
| `{"op": "move", "from", "to", "items"}` | Moves the named items out of a pile the caller can read (playing a card). |
| `"top": false` on a move | Puts the items at the bottom of `to` instead of the top. |
| `{"op": "shuffle", "pile"}` | Shuffles a pile with the hub's random numbers. |
| `{"op": "put", "pile", "items"}` | Adds new items the player makes up (a bid, an order) to a pile declared `"writable": true`: their own, or a public one. Other piles refuse it, so nobody makes up cards. |
| `{"op": "reveal", "pile", "items"}` | Shows items of the caller's own pile to everyone (all of it without `items`): they appear in the move's `revealed`. |

Everyone sees every pile's size in `state.pile_sizes`. When the game is over, `state.final`
shows every pile, counter and private data, so clients can show the hidden cards; set
`config.reveal_at_end: false` to keep them hidden.

The ops of one `act` apply in order, all or none: if one fails, nothing changes and the refusal
names it (`op 1: ...`): `empty` (not enough items), `not_found` (no such pile or item),
`forbidden` (a pile the caller cannot read), `limit` (1,000 items a pile).

## Hidden information: counters and secret roles

**Counters** are hidden numbers: resources, money, points. Declare them in `config.counters`
like piles, with `start` (default 0) and `min` (default 0: no op takes them below it).

```gdscript
"config": {"counters": {
	"gold": {"visibility": "owner", "per_player": true, "start": 5},
	"pot": {"visibility": "public"}}}

# Pay 3 gold into the pot; refused with `insufficient` if the player has less.
await room.act({"move": "bet", "ops": [{"op": "transfer", "from": "gold", "to": "pot", "amount": 3}]}).completed
# Gain 2 gold (or lose some, with a negative amount).
await room.act({"move": "harvest", "ops": [{"op": "add", "counter": "gold", "amount": 2}]}).completed
```

A player reads their own in `get_private().counters`, by full name like piles
(`counters["gold:%d" % Crowdy.kit.get_player_id()]`); public ones are in `state.counters`.

**Private data** is a value only one player reads, set by whoever moves:
`act({"move": "assign_roles", "private": {"17": "werewolf", "23": "villager"}})`. Each player
reads theirs in `get_private().data`. Keys are player ids as strings. Use it when the mover may
know the secret (a dealer); for secrets nobody may know, put them in a `secret` pile and move
them to `owner` piles with `count`.

## Randomness

Never use the client's random numbers for anything shared: the other players cannot check them.
Ask the hub instead:

```gdscript
# Two six-sided dice, public, keeping the turn to move after seeing them.
await room.act({"move": "roll", "next": Crowdy.kit.get_player_id(),
		"ops": [{"op": "roll", "dice": 2, "sides": 6}]}).completed
# The numbers land in the move's `rolls`, one list per roll op: [[4, 2]]. Read them once the
# room updates (state_changed), or right away after a refresh.
await room.refresh().completed
var dice: Array = room.get_state().moves[-1].rolls[0]
```

`roll` takes 1 to 100 dice of 2 to 1,000 sides. With `"to"` the numbers go into a pile instead
of `rolls`: `"hand"` is the caller's own (a hidden roll), and a full name such as `"cup:17"` is
another player's, which the roller cannot read. Shuffles and draws from secret piles use the
same random source.

Liar's dice, with one move per round start (config: `cup` owner per player, `shown` public per
player, `spent` secret):

```gdscript
# The round's starter fills every cup: its numbers come from the hub, and only each cup's owner
# sees them (private_changed). Last round's dice go to `spent` first.
var ops := []
for id in players_in_round:
	for pile in ["cup:%d" % id, "shown:%d" % id]:
		ops.append({"op": "move", "from": pile, "count": sizes[pile], "to": "spent"})
	ops.append({"op": "roll", "dice": dice_left[id], "sides": 6, "to": "cup:%d" % id})
await room.act({"move": "deal", "ops": ops}).completed
# Bids are ordinary moves. A challenge shows every cup: each moves to its owner's public pile.
var show := []
for id in players_in_round:
	show.append({"op": "move", "from": "cup:%d" % id, "count": sizes["cup:%d" % id], "to": "shown:%d" % id})
await room.act({"move": "challenge", "ops": show}).completed
# Everyone reads the dice in state.piles["shown:<id>"].
```

`sizes` is `state.pile_sizes`. A move's ops are not in the log: clients see their
effects (pile sizes, public piles), not the ops themselves.

## Ending a game

Every player still in the game reports the result their client computed. It stands when all
agree.

| Result | When |
|---|---|
| `{"winner": id}` | One player won. |
| `{"draw": true}` | A draw. |
| `{"ranking": [ids]}` | Everyone, best first. |
| `{"winners": [ids]}` | A team won; co-op games: everyone (won) or nobody (lost). |

```gdscript
await room.report_result({"winner": winner_id}).completed
await room.resign().completed   # gives up at once; leaving the room in play does too
```

- When reports differ, the game ends `{"disputed": true}` and is not rated.
- If a player resigns, leaves or runs out of time in a two-player game, the other wins at once.
  With more players the rest play on; the last one left wins, ranked above those who resigned.
  The move log gets an entry `{player, at, resigned: true}` where it happened: a game that
  replays the log drops that seat from its rules there, so every copy skips the same seat.

## Ranked games and ratings

A room created with `"ranked": "<game>:<queue>"` (such as `"checkers:ranked"`) is rated when it
ends undisputed: the `rating` hub moves every player's Elo rating in that pool. Each pool's
settings (starting rating, K factor, floor) are in `hubs/rating/src/settings.rs`.

```gdscript
var ratings := Crowdy.kit.ratings("checkers:ranked")
var me: CrowdyResult = await ratings.me().completed        # {rating, games, wins, rank, ...}
var top: CrowdyResult = await ratings.top(10).completed
ratings.board_changed.connect(_show_leaderboard)
await ratings.watch().completed
```

Teammates are not rated against each other, and co-op games change no rating.

### Ranked matchmaking

Any player can create a ranked room, so friends could trade wins. For a ladder that counts,
match players with the `ranked` queue instead: `Crowdy.kit.ranked_queue("<game>:<queue>")`.
It reads every player's rating from the `rating` hub (whatever the client sends is ignored),
matches players of close ratings, and once everyone accepts it creates a ranked room reserved
for them; `matched` gives that room's key. A match has 2 players; name the pool
`<game>:<queue>-<n>p` (`ludo:casual-4p`) for `n` players, 2 to 64.

```gdscript
var queue := Crowdy.kit.ranked_queue("checkers:ranked")

func find_match() -> void:
	queue.matched.connect(_on_matched, CONNECT_ONE_SHOT)
	queue.place_changed.connect(_on_place)
	var joined: CrowdyResult = await queue.join().completed
	if joined.ok:
		queue.watch()        # asks for the place every 2 s while waiting

func _on_place(place: Dictionary) -> void:
	if place.state == "proposed":
		# place.players and place.ratings: show who was found, then accept (or decline).
		await queue.accept().completed

# The room is reserved: only the matched players may join, and the first to join hosts.
# From here it is any room (`_open()` above): ready up, and the host starts it.
func _on_matched(room_key: String) -> void:
	queue.unwatch()
	var joined: CrowdyResult = await Crowdy.kit.room(room_key).join().completed
	if joined.ok:
		await _open(room_key)
```

- The queue's name is the rating pool: the room is rated in it, and the game is the part
  before the `:`.
- `join(rating, party)`'s `rating` is ignored. A party (`join(0, [friend_ids])`, each friend
  confirming) is matched whole, at its members' average rating; it must be smaller than a
  match.
- Players per match (2 by default) and how fast the rating window widens are set per queue in
  `hubs/ranked/src/settings.rs`. A four-player game needs an entry there.
- The queue never says who waits: a waiting client polls with `watch()`.

## Recipes

| Game | Setup |
|---|---|
| Chess, checkers, go | `max_players: 2`; `state` holds the board; no piles. |
| Ludo, backgammon | Two moves a turn: `roll` with `next` = the mover, then the move using the numbers. |
| Liar's dice | owner `cup` and public `shown` per player; the round's starter rolls into every `cup:<id>`; a challenge moves each cup to its `shown:<id>` (see Randomness). |
| Rummy, crazy eights, Uno | secret `deck`, owner `hand` per player, public `discard`. |
| Poker | secret `deck`, owner `hand`, `gold` counters, public `pot`; `reveal` at showdown. |
| Catan-like | public board in `state`; `roll` each turn; owner resource counters (`wood`, `brick`...); `transfer` for trades and robber steals. |
| Werewolf, Secret Hitler | roles dealt from a secret pile with `count`, or set with `private`; simultaneous votes with `next: [ids]`. |
| Sealed bids, rock-paper-scissors | `next: [ids]`; each player `put`s a choice in their own writable pile; then a second round of `reveal` (see Moves and turns). |
| Card drafting | `next: [ids]`; each player moves one card from their pack pile to their hand; the last one passes the packs on. |
| Bridge, Codenames | teams; report `{"winners": [ids]}`. |
| Pandemic-like co-op | report `{"winners": players}` or `{"winners": []}`. |
| Real-time games | Use the room for the lobby, invites, results and ratings, but send fast movement over the realtime session, not `act()`. |

## Rules for game code (and AI assistants writing it)

- Every client checks every move it receives; the hub checks only turns and piles.
- Put nothing secret in `move`, `state` or a public pile: they are public. Secrets go in owner
  or secret piles, counters, or private data.
- `state.piles`, `state.pile_sizes`, `state.counters` and `state.final` are the hub's: do not use
  those names in your own `state`.
- Read your own hidden view only with `get_private()`, and refresh UI on `private_changed`.
- Use `is_my_turn()` (not `current_turn() == my_id`): with simultaneous turns several players
  may move at once.
- Send the next `next` only from the last player waiting.
- Report the result from every client; never only from the winner.
- Limits: 64 players, 100 spectators, 5,000 moves, 64 piles and 64 counters, 1,000 items a pile.
- Refusal codes (`CrowdyResult.error_code`): `not_your_turn`, `finished`, `started`, `full`,
  `forbidden`, `not_found`, `empty`, `insufficient`, `limit`, `bad_request`, `conflict`,
  `not_ready`, `too_few_players`, `reserved`, `not_member`.
