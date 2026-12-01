# Crowdy SDK for Godot

Crowded Kingdoms accounts and realtime multiplayer for Godot 4.7, as a GDExtension over
[CrowdyCPP](https://github.com/CrowdedKingdoms/CrowdyCPP) (v0.93). It wraps the native UDP
replication client and CrowdyCPP's `WorldSession`, so a game gets presence, remote-actor tracking,
events, text and voice chat and stored voxel state without writing netcode bookkeeping, and
CrowdyCPP's Game Kit for matchmaking and turn-based game sessions run by the app's hubs.

## Install

1. Copy `addons/crowdy_sdk/` into the project, with the libraries built into its `bin/` folder
   (see `native/README.md` in this repository).
2. Enable **Crowdy SDK** in Project Settings > Plugins. It registers the `Crowdy` autoload and the
   project settings below.
3. Set the project settings:

| Setting | Meaning |
|---|---|
| `crowdy/api_url` | API origin, e.g. `https://ck.dev.crowdedkingdoms.com`. Empty uses the SDK's default (prod). |
| `crowdy/app_id` | The app the game plays, used by `Crowdy.start_session()`. |
| `crowdy/persist_session` | Keep the player signed in across launches (a session file in `user://`). Default `true`. |

| File | Role |
|---|---|
| `crowdy.gd` | The `Crowdy` autoload: the entry point games use. |
| `crowdy_session_config.gd` | `CrowdySessionConfig`, a resource that tunes a session for one game. |
| `plugin.cfg`, `plugin.gd` | The editor plugin: registers the autoload and the settings. |
| `crowdy_sdk.gdextension` | Tells Godot which native library to load, and which DLLs an export ships. |
| `bin/` | The native library and the DLLs it loads (built from `native/`). |

## Quick start

```gdscript
const SESSION_CONFIG := preload("res://my_session_config.tres")  # a CrowdySessionConfig

func _on_login_pressed() -> void:
	var result: CrowdyResult = await Crowdy.identity.sign_in(email, password).completed
	if result.ok:
		result = await Crowdy.start_session(SESSION_CONFIG)
	if not result.ok:
		status.text = result.error_message
		return
	var chunk := SESSION_CONFIG.world_to_chunk(player.global_position)
	Crowdy.session.join(chunk, player.encode_state())

func _physics_process(_delta: float) -> void:
	if Crowdy.session.has_joined():
		Crowdy.session.set_actor_state(player.encode_state())   # sent only when it changed
		Crowdy.session.move_to_chunk(SESSION_CONFIG.world_to_chunk(player.global_position))
```

Remote players come from `Crowdy.session` signals: `actor_joined`, `actor_updated` and
`actor_left`. A scene loaded after the session started reads the actors already present with
`get_remote_actors()`. `demos/shared_world/world.gd` in this repository is a complete example.

## How it works

- **Everything asynchronous returns a `CrowdyRequest`.** Await its `completed` signal right after
  the call; it delivers a `CrowdyResult` with `ok`, `data`, `error_code` and `error_message`.
  Results are always delivered from a later frame, never during the call.
- **One thread for scripts.** Every signal and result is emitted on the main thread from
  `poll()`, which the `Crowdy` autoload calls every frame, also while the game is paused. Blocking
  work (HTTP, connecting) runs on SDK threads.
- **Binary state stays binary.** Actor states and payloads are `PackedByteArray`s, sent as-is.
  An actor state is at most 256 bytes; pack it (`encode_float`, `encode_u8`, ...) rather than
  sending JSON.
- **Two tokens.** `Crowdy.identity` holds the player's session token (sign-in). A game session
  runs on an app token minted from it (`mint_app_token`), on the app's own datacenter.
  `Crowdy.start_session()` does the mint and the start.

## Before a new account can play

The platform checks every app-token mint. Branch on `error_code`:

| `error_code` | What the player does | SDK call |
|---|---|---|
| `EMAIL_CONFIRMATION_REQUIRED` | Opens the link emailed at registration. | `identity.resend_confirmation_email(email)` |
| `LEGAL_ACCEPTANCE_REQUIRED` | Accepts the documents you show them. | `identity.fetch_legal_documents(app_id)`, then `identity.accept_legal_documents(app_id)` |
| `AGE_REQUIRED` | Gives a birth date and country. | `identity.record_player_age(birth_date, country, parental_confirmation)` |

Record acceptance only after the player accepted the documents in your UI.

## API

### `Crowdy` (autoload)

| Member | Description |
|---|---|
| `identity: CrowdyIdentity` | The player's account. |
| `session: CrowdyGameSession` | The realtime session; lives as long as the game, so connected signals survive restarts of the session. |
| `kit: CrowdyKit` | The Game Kit: matchmaking queues and game sessions. Started by `start_session()`. |
| `start_session(config: CrowdySessionConfig = null, app_id := "") -> CrowdyResult` | Mints an app token, starts `session`, then `kit`. A coroutine: `await` it. |

### `CrowdyIdentity`

Created with `CrowdyIdentity.create(api_url, persist_session)`; `Crowdy.identity` is one.

| Method | `data` on success |
|---|---|
| `sign_in(email, password)` | `{user_id, email, gamertag}` |
| `register_user(email, password, gamertag = "")` | `{user_id, email, gamertag}` |
| `sign_out()` | — (the local session ends immediately) |
| `fetch_profile()` | `{user_id, email, gamertag, disambiguation, is_confirmed, age_bracket, country}` |
| `resend_confirmation_email(email)` | — |
| `request_password_reset(email)` | — |
| `fetch_legal_documents(app_id = "")` | Array of `{document_id, version, title, url, app_id}`: the platform's, plus the app's own when `app_id` is given |
| `accept_legal_documents(app_id = "")` | — |
| `record_player_age(birth_date, country, parental_confirmation = false)` | `{age_bracket, country}` |
| `mint_app_token(app_id)` | `CrowdyAppToken` (opaque; `app_id`, `expires_at`, `paused`) |
| `is_signed_in() -> bool` | Whether a session token is held (it may have expired: `fetch_profile()` checks). |

### `CrowdyGameSession`

| Method | Description |
|---|---|
| `start(token, config := {}) -> CrowdyRequest` | Connects to a realtime server. Fails with `BUSY` while started. |
| `stop()` | Leaves. Emits `actor_left` for every remote actor, then `state_changed(STATE_STOPPED)`. |
| `reconnect() -> CrowdyRequest` | After `STATE_INACTIVE` (idle timeout) or `STATE_FAILED`; call it on the player's next input. |
| `get_state() -> State` | `STATE_STOPPED`, `STATE_CONNECTING`, `STATE_CONNECTED`, `STATE_RECONNECTING`, `STATE_INACTIVE`, `STATE_FAILED`. |
| `join(chunk, state) -> Error` | Makes the local actor appear. |
| `set_actor_state(state)` | Replicated at the configured rate, only when changed; keyframes and heartbeats keep the actor present. |
| `move_to_chunk(chunk) -> Error` | Call every frame; sends at once when the chunk changes. |
| `get_actor_id() -> String` | The local actor's 32-character id. |
| `get_remote_actors() -> Array` | `{actor_id, chunk, state, server_time_ms}` for every actor in range. |
| `send_event(event_type, payload) -> Error` | A typed event (0–65535) to nearby actors: game commands, emotes. The sender's own `event_received` does not fire for it. |
| `send_text(text) -> Error` | Proximity chat. See [Chat](#chat). |
| `send_voice(samples, mix_rate) -> Error` | Microphone audio for proximity voice: stereo frames at `mix_rate`, any amount. See [Chat](#chat). |
| `end_voice() -> Error` | Ends what the player is saying: sends the rest held by `send_voice`. |
| `send_channel_message(channel_id, payload) -> Error` | To a channel the player is a member of. |
| `send_direct_message(actor_id, chunk, payload) -> Error` | To one actor. The receiver is not told the sender; put it in the payload. |
| `send_voxel_update(chunk, voxel, voxel_type, state := PackedByteArray()) -> Error` | Stores one voxel edit in `chunk` and sends it to nearby actors. See [Voxels](#voxels). |
| `fetch_voxels(low_chunk, high_chunk) -> CrowdyRequest` | The stored voxel edits of a box of chunks. See [Voxels](#voxels). |
| `is_host()`, `get_host_user_id()` | With `host_tracking` on. |
| `get_stats() -> Dictionary` | Local traffic counters for a debug overlay (not billing figures). |

Signals: `state_changed(state)`, `actor_joined(actor_id, chunk, state)`,
`actor_updated(actor_id, chunk, state, server_time_ms)`, `actor_left(actor_id)`,
`event_received(event_type, sender_id, payload, from_server)`, `text_received(sender_id, text)`,
`voice_received(sender_id, samples)`,
`channel_message_received(channel_id, sender_id, payload)`, `direct_message_received(payload)`,
`voxel_updated(chunk, voxel, voxel_type, state, sender_id)`, `host_changed(host_user_id)`,
`send_rejected(error_code, send_kind)`.

`actor_updated` also follows every `actor_joined`. `send_rejected` reports a send the server
refused, e.g. `UNAUTHORIZED` for text in an app without the text-chat permission; `send_kind` is
`actor_update`, `event`, `text`, `voice`, `channel_message`, `direct_message`, `voxel_update`, or
`unknown`.

#### Chat

Text and voice reach the players near the local actor; neither names its sender beyond
`sender_id`, so a game that shows names puts them in the actor state (see `demos/shared_world`).

- **Text.** `send_text(text)` reaches the actors within the session's `distance`, and
  `text_received(sender_id, text)` reports what others send. The sender's own message does not
  come back: show it when sending.
- **Voice.** While the player talks, pass the microphone's samples to `send_voice(samples,
  mix_rate)` every frame, as `AudioEffectCapture.get_buffer()` returns them and at
  `AudioServer.get_mix_rate()`; call `end_voice()` when they stop. The SDK downmixes to mono,
  encodes Opus in 20 ms frames and sends each one to the actors in the sender's chunk and the
  chunks next to it. `voice_received(sender_id, samples)` delivers every 20 ms of another
  player's voice, already reordered and with lost frames concealed, as stereo frames at
  `CrowdyGameSession.VOICE_SAMPLE_RATE` (48000): push them into an `AudioStreamGenerator` of that
  `mix_rate`, in an `AudioStreamPlayer3D` on that player for distance falloff. Voice arrives
  60 ms after it was sent, plus the network's delay.
- **Permissions.** Text needs the app's `use_text_chat` and voice its `use_voice_chat`, for the
  sender and, for voice, the receiver too. A refused send arrives as `send_rejected` with
  `UNAUTHORIZED` and `send_kind` `text` or `voice`. Players under 18 have voice off by default,
  and a player's own voice settings (off, contacts, everyone) can refuse it as well: offer the
  microphone only when sending is allowed, and show the refusal.
- The microphone needs Project Settings > Audio > Driver > **Enable Input**.

#### Voxels

Voxel edits are the world's stored state: each one persists in its chunk, and any player of the
app can read it. A game that draws no blocks can still store a place's data in them, such as a
match's rules or an arena's records (see `demos/push_arena`).

- `send_voxel_update(chunk, voxel, voxel_type, state)` stores one edit and sends it to the actors
  near `chunk`. Positions and types are any value from -32768 to 32767 (a block game uses 0–15 on
  each axis), and `state` is at most 1024 bytes. A newer edit at the same position replaces the
  older one. Writing needs `update_voxel_data` on the chunk: a new app grants it to every player,
  but a closed wilderness, another player's claim or a zone can refuse it (`send_rejected` with
  `UNAUTHORIZED`).
- `voxel_updated` reports the edits near the local actor as they happen, this player's own
  included once the server has accepted them.
- `fetch_voxels(low_chunk, high_chunk)` reads the stored edits of every chunk in a box, corners
  included, at most 4,913 chunks (17 × 17 × 17). `data` is an Array with one Dictionary per voxel
  position: `{chunk, voxel, voxel_type, state, updated_at_ms, user_id}`, where `updated_at_ms` is
  when the platform recorded the edit (Unix milliseconds) and `user_id` is who made it.

Chunk-level state (`chunkState`) is not wrapped: only app admins (`manage_apps`) may write it.

### `CrowdySessionConfig`

A `Resource` (create it in the FileSystem dock) with `chunk_size`, `send_rate_hz`, `distance`,
`keyframe_interval_ms`, `heartbeat_interval_ms`, `stale_after_ms`, `host_tracking`, `actor_id`,
`connect_attempts` and `connect_timeout_ms`, each documented in the inspector.
`world_to_chunk(position)` maps a world position to its chunk.

### `CrowdyKit`

CrowdyCPP's Game Kit ([docs](https://docs.crowdedkingdoms.com/game-kit/intro)): typed calls to
the app's hubs on the platform's compute (ck-exec). The app must have the starter hubs deployed:
`world`, `matchmaker` and `session`, by an org admin with `manage_compute` (the kit's
`topology.deploy`). The SDK calls them and does not deploy them. `Crowdy.start_session()` starts the kit with the session's client, so it signs in
with the same app token and refreshes it with the session. It opens its own hub connection on
the first call.

| Method | Description |
|---|---|
| `start(session) -> Error` | Starts on a started `CrowdyGameSession`; `ERR_UNCONFIGURED` otherwise. Restarting stops the previous kit first. |
| `stop()` | Fails open requests with `NOT_STARTED` and ends every watch. Queues and sessions handed out stay, and work again after the next `start()`. |
| `is_started() -> bool` | |
| `queue(name) -> CrowdyMatchQueue` | The matchmaking queue `name` (`ranked`, `casual`, ...). One object per name, kept across restarts. |
| `session(key) -> CrowdyKitSession` | The game session `key`, usually the one `CrowdyMatchQueue.matched` gave. One object per key. |
| `get_player_id() -> int` | The signed-in player's id, as the hubs name players in `players`, `turn`, `host` and `winner`. |

Results carry what the hub answered as `data`. A refusal's `error_code` is the hub's own code,
lowercase as the hub names it (`not_your_turn`, `full`, `reserved`); a platform failure is upper
case (`UNAVAILABLE`, `BUSY`, `TIMEOUT`, `NOT_FOUND` for a hub the app has not deployed). The kit
resends a call that did not run, and a move resent after a lost reply is played once.

Hub data is plain values: Dictionaries with String keys, Arrays, int, float, bool, String and
null. A call given anything else (a `Vector2`, an `Object`, a `PackedByteArray`) fails with
`INVALID_ARGUMENT` before it is sent. A whole number from a hub arrives as `int`, even one the
hub wrote as a float (`2.0`), and map keys that were numbers arrive as Strings (`scores["17"]`).

### `CrowdyMatchQueue`

| Method | Description |
|---|---|
| `join(rating := 0, party := PackedInt64Array()) -> CrowdyRequest` | Joins (or updates the rating), alone or as a party's leader with the others' player ids. Refusals: `conflict` (a match to accept), `limit`, `forbidden`, `full`. |
| `leave() -> CrowdyRequest` | Leaves the queue, a forming party, or a proposed match. |
| `accept()`, `decline() -> CrowdyRequest` | Answers a proposed match. `matched` follows once everyone accepted; a decline puts the others back in the queue. |
| `status() -> CrowdyRequest` | Asks for the player's place. |
| `watch(interval_ms := 2000)`, `unwatch()` | Asks for the place every interval (at least 500 ms) while the player waits. The queue never publishes who waits, so a waiting player asks. |
| `get_place() -> Dictionary` | The last place: `{state: "idle"}`, `party`, `queued`, `proposed`, or `{state: "matched", session}`. |

Signals: `place_changed(place)` after every answer, `matched(session_key)` once a match is made.

### `CrowdyKitSession`

A session goes from lobby to result: players join, ready up, the host starts it, players act in
turn under a time limit, and the hub keeps the score and names the winner.

| Method | Description |
|---|---|
| `watch() -> CrowdyRequest` | Mirrors the session's state; `state_changed` fires with every change. |
| `unwatch()` | |
| `join()`, `leave() -> CrowdyRequest` | Refusals: `started`, `reserved` (a match's session takes its players only), `full`. |
| `ready(ready := true) -> CrowdyRequest` | Refusal: `not_member` (join first). |
| `start_game() -> CrowdyRequest` | The host, once everyone is ready. Refusals: `forbidden`, `not_ready`, `too_few_players`, `started`. |
| `act(action: Dictionary) -> CrowdyRequest` | Plays the player's move; the `session` starter takes `{points}`, 0 to 3. Refusals: `not_your_turn`, `invalid_move`. |
| `configure(config: Dictionary) -> CrowdyRequest` | Changes the config: the host, in the lobby. |
| `get_state() -> Dictionary` | The last state seen: `{config, phase, reserved, players, ready, connected, host, turn, round, scores, winner, moves}`; empty before `watch()`. `phase` is `lobby`, then `playing`. |
| `is_my_turn() -> bool`, `current_turn() -> int` | Whose turn it is while playing (0 otherwise), from the mirrored state. |

Signal: `state_changed(state)`.

```gdscript
var queue := Crowdy.kit.queue("ranked")
queue.matched.connect(func(key: String) -> void:
	queue.unwatch()
	var game := Crowdy.kit.session(key)
	game.state_changed.connect(_show_state)
	await game.watch().completed
	await game.join().completed)
var joined: CrowdyResult = await queue.join(1200).completed
if joined.ok:
	queue.watch()
```

`demos/kit_match/match.gd` in this repository plays a whole match.

## Not wrapped yet

CrowdyCPP has more than this extension exposes: the voxel grid store (`ChunkStore`: dense
16 × 16 × 16 grids, loading them around the player, writing them back), grid claims, channel voice
(party and guild), video, choosing whose voice a player receives (speaker lists), channel and
team management, and social sign-in. Each fits as another class beside `CrowdyIdentity` and
`CrowdyGameSession`.

Of the Game Kit, only matchmaking and game sessions are wrapped. Not yet:

- The developer paths: deploying the app's hubs (`topology()`), connecting as a developer, and
  the admin endpoints (`MatchQueue::configure`, liveops `schedule`).
- A party member confirming a party (`MatchJoin::leader`), and a queue's public counts
  (`MatchQueue::counts()`, the `queue` topic).
- The other modules: the world and liveops, NPC areas and pets, leaderboards, card tables,
  tactics, encounters, minigames, instances, arenas, racing, territory, the economy (player,
  inventory, wallet, progression, achievements, quests, crafting, loot, production, markets,
  shops, trades), social (parties, guilds, chat), spectate, emotes and shard keys.
