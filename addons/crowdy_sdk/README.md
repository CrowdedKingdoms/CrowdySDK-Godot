# Crowdy SDK for Godot

Crowded Kingdoms accounts and realtime multiplayer for Godot 4.7, as a GDExtension over
[CrowdyCPP](https://github.com/CrowdedKingdoms/CrowdyCPP) (v0.93). It wraps the native UDP
replication client and CrowdyCPP's `WorldSession`, so a game gets presence, remote-actor tracking,
events, text and voice chat and stored voxel state without writing netcode bookkeeping,
CrowdyCPP's Game Kit for matchmaking and turn-based game sessions run by the app's hubs, and
the player's safety controls (contacts, blocks, reports, voice and video reach).

## Install

1. Copy `addons/crowdy_sdk/` into the project, with the libraries built into its `bin/` folder
   (see `native/README.md` in this repository).
2. Enable **Crowdy SDK** in Project Settings > Plugins. It registers the `Crowdy` autoload and the
   project settings below.
3. In the **Crowdy Studio** tab, sign in, choose the app and press **Sync to project**, or set the
   project settings yourself:

| Setting | Meaning |
|---|---|
| `crowdy/api_url` | API origin, e.g. `https://ck.dev.crowdedkingdoms.com`. Empty uses the SDK's default (prod). |
| `crowdy/app_id` | The app the game plays, used by `Crowdy.start_session()`. |
| `crowdy/persist_session` | Keep the player signed in across launches (a session file in `user://`). Default `true`. |
| `crowdy/hubs_dir` | The folder of the project's own hubs, deployed from Crowdy Studio. Default `res://hubs`. |

| File | Role |
|---|---|
| `crowdy.gd` | The `Crowdy` autoload: the entry point games use. |
| `crowdy_session_config.gd` | `CrowdySessionConfig`, a resource that tunes a session for one game. |
| `inspector_reporter.gd` | Answers Crowdy Studio's Inspector while the game runs from the editor. |
| `plugin.cfg`, `plugin.gd` | The editor plugin: registers the autoload and the settings, and adds Crowdy Studio. |
| `editor/` | Crowdy Studio: manages the game's app on the platform from the editor (`docs/studio.md` in the SDK's repository). Left out of exported games. |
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

## Other ways to sign in

Besides email and password, the platform signs players in with an emailed one-time link
(passwordless) and with social providers. Each answers the same `{user_id, email, gamertag}` as
`sign_in()` and keeps the player signed in the same way; the account gates above apply to all
of them.

- **Emailed link.** `request_sign_in_link(email, redirect_uri)` emails a link that opens
  `redirect_uri` (an origin the platform allows for the app; the platform's own sign-in page when
  empty) with a one-time token. The game passes that token to `complete_sign_in_link(token)`, so
  it needs a page at `redirect_uri` that hands the token to the game (or shows it for the player
  to paste). The link creates the account on the first sign-in.
- **Social providers.** Show a button for each provider `fetch_sign_in_providers()` lists, never a
  fixed list: on 2026-12-01 the dev and prod platforms listed none, so social sign-in could not
  be tried yet. `start_social_sign_in(provider, redirect_uri)` answers the provider's
  `authorize_url` and a `state`; open the URL (`OS.shell_open()`). The provider sends the player's
  browser back to `redirect_uri` with a `code` and the same `state`, which the game passes to
  `complete_social_sign_in(provider, code, state)`. `redirect_uri` must be a callback registered
  for the app, and the game must receive what arrives there: a desktop game usually listens on a
  loopback address (`http://127.0.0.1:<port>/callback`) with a `TCPServer`, a mobile game uses its
  own URL scheme. Whether the platform accepts a loopback callback for an app is for the app's
  admins to set up and was not tried.
- **Adding a way to sign in.** A signed-in player adds a social sign-in with the same start, then
  `link_identity(provider, code, state)` instead of `complete_social_sign_in()`, and a password
  with `set_password()`. `fetch_linked_identities()` lists them and `unlink_identity()` removes one.

## Managing the account

Each of these needs the player signed in (`is_signed_in()`), and refuses with `UNAUTHENTICATED`
once the session has expired.

- **Gamertag.** `change_gamertag(gamertag, disambiguation)` sets the name other players see. A
  gamertag is 1 to 64 characters, its disambiguation at most 128, and the pair is unique on the
  platform: a change to a pair another player has is refused, so offer a disambiguation. An empty disambiguation is a name with none. The platform keeps the old names'
  history. Rooms find players by the name they had when their game last called
  `Crowdy.kit.rooms().watch_invites()`, so call it again after a change.
- **Password.** `change_password(current, new)` refuses with `INVALID_CURRENT_PASSWORD` for a
  wrong current password and `PASSWORD_NOT_SET` for an account without one (use
  `set_password()`, which refuses `PASSWORD_ALREADY_SET` the other way round). Neither signs the
  player out: treat them as typing mistakes, not as an expired session. A forgotten password goes
  through `request_password_reset(email)` and the emailed page.
- **Sessions.** `sign_out()` ends this device's session; `sign_out_everywhere()` ends all of
  them, for a player who thinks someone else has their account. The app tokens minted from them
  end too: call `Crowdy.kit.stop()`, `Crowdy.safety.stop()` and `Crowdy.session.stop()` after
  either.
- **Deleting the account.** `delete_account()` closes the account at once and erases its player
  data within minutes: the profile, sign-ins, hubs' data, contacts and blocks, memberships.
  Purchases, billing and legal records stay, and world edits stay under an anonymous id. It cannot
  be undone: ask the player to confirm, and stop the kit, safety and session afterwards.

```gdscript
func _on_rename_pressed() -> void:
	var result: CrowdyResult = await Crowdy.identity.change_gamertag(name_edit.text, tag_edit.text).completed
	if not result.ok:
		status.text = result.error_message  # taken: suggest a disambiguation
		return
	status.text = "You are now %s" % result.data.gamertag
	if Crowdy.kit.is_started():
		Crowdy.kit.rooms().watch_invites()  # findable under the new name

## API

Every native class below is also documented in the editor's help (F1).

### `Crowdy` (autoload)

| Member | Description |
|---|---|
| `identity: CrowdyIdentity` | The player's account. |
| `session: CrowdyGameSession` | The realtime session; lives as long as the game, so connected signals survive restarts of the session. |
| `kit: CrowdyKit` | The Game Kit: matchmaking, game sessions, ratings, rooms, and any hub of the app. Started by `start_session()`. |
| `safety: CrowdySafety` | The player's safety controls in the app: voice and video reach, contacts, blocks, reports. Started by `start_session()`. |
| `played_app_id: String` | The app `session` was last started in. |
| `start_session(config: CrowdySessionConfig = null, app_id := "") -> CrowdyResult` | Mints an app token, starts `session`, then `kit` and `safety`. A coroutine: `await` it. |

### `CrowdyIdentity`

Created with `CrowdyIdentity.create(api_url, persist_session)`; `Crowdy.identity` is one.

| Method | `data` on success |
|---|---|
| `sign_in(email, password)` | `{user_id, email, gamertag}` |
| `register_user(email, password, gamertag = "")` | `{user_id, email, gamertag}` |
| `sign_out()` | — (the local session ends immediately) |
| `sign_out_everywhere()` | — Ends every session of the account, on every device, and every app token minted from one; this one ends too. |
| `fetch_sign_in_providers()` | `PackedStringArray` of the social providers the platform has enabled (`google`, `apple`, `discord`); empty when none is. See [Other ways to sign in](#other-ways-to-sign-in). |
| `start_social_sign_in(provider, redirect_uri)` | `{authorize_url, state}`: open `authorize_url` in the browser. |
| `complete_social_sign_in(provider, code, state)` | `{user_id, email, gamertag}`, signed in. Creates the account on the first sign-in. |
| `request_sign_in_link(email, redirect_uri = "")` | — Emails a one-time sign-in link (creating the account on first sign-in). Succeeds whether or not the address has an account. |
| `complete_sign_in_link(token)` | `{user_id, email, gamertag}`, signed in with the link's one-time token. |
| `fetch_profile()` | `{user_id, email, gamertag, disambiguation, is_confirmed, age_bracket, country}` |
| `change_gamertag(gamertag, disambiguation = "")` | `{gamertag, disambiguation}`. See [Managing the account](#managing-the-account). |
| `change_password(current_password, new_password)` | — Every other session of the account ends; this one stays. |
| `set_password(password)` | — Adds a password to an account made by an emailed link or a social provider. |
| `fetch_linked_identities()` | Array of `{identity_id, provider, email, email_verified, created_at, last_sign_in_at}`: the ways the player signs in (`provider` is a social provider, `email` for links or `password`). |
| `link_identity(provider, code, state)` | The new `{identity_id, ...}`: adds a social sign-in to the signed-in account, from a `start_social_sign_in()` callback. |
| `unlink_identity(identity_id)` | `true` once removed. The last way to sign in cannot be removed. |
| `delete_account()` | — Deletes the account and erases its player data. Cannot be undone. |
| `fetch_player_profiles(players: PackedInt64Array)` | Other players' public names, to show instead of ids: `{<player id>: {gamertag, disambiguation}}` for up to 100 players (ids with no account are left out; none answers `{}` without a request). A player id is the platform user id (`Crowdy.kit.get_player_id()`, the ids in rooms, invites and queues). |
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
  microphone only when sending is allowed (`Crowdy.safety.fetch_settings()`, see
  [`CrowdySafety`](#crowdysafety)), and show the refusal.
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

### `CrowdySafety`

The player's own safety controls in the app being played: who hears and sees them, their
contacts, the players they blocked, a parent's consent to voice or video, and reports to the
app's moderators. The realtime servers enforce all of it (blocks in both directions, the scopes
on sending and receiving, the cap for players under 18), and a change reaches the player's live
sessions within a second, so the game only offers the controls and shows the state.

The calls need the app token: `Crowdy.start_session()` starts `Crowdy.safety` with the
session's, and every call before that fails with `NOT_STARTED`. Players are named by their
platform user id, the id `Crowdy.kit.get_player_id()`, rooms and queues use; show names with
`Crowdy.identity.fetch_player_profiles()`.

| Method | `data` on success |
|---|---|
| `start(session) -> Error`, `stop()`, `is_started() -> bool` | Like `CrowdyKit`'s. `stop()` fails open requests with `NOT_STARTED`. |
| `fetch_settings()` | The player's voice and video settings, below. |
| `set_settings(choices: Dictionary)` | Changes the player's choices, any of `voice_send`, `voice_receive`, `video_send`, `video_receive`, each a `Scope`; a key left out keeps its choice. Answers the new settings. |
| `request_parental_consent(medium: Medium, parent_email)` | For a player under 18: the consent service emails the parent, and once they consent the medium opens up to `SCOPE_CONTACTS`. `{status: ConsentStatus}`. Refusals: `PARENTAL_CONSENT_UNAVAILABLE`, `RATE_LIMITED` (three requests an hour). |
| `fetch_contacts()` | The accepted contacts, newest first: Array of `{player, accepted, created_at, accepted_at}`. |
| `fetch_contact_requests()` | Requests waiting for an answer, incoming first: Array of `{player, incoming, created_at}`. |
| `request_contact(player)` | Asks a player to be a contact: `{player, accepted, created_at, accepted_at}`, accepted at once when they had asked too. Refusals: `SOCIAL_LIMIT_REACHED`, `NOT_FOUND`. |
| `accept_contact(player)` | Accepts their request; both are contacts. `NOT_FOUND` when they did not ask. |
| `remove_contact(player)` | Removes a contact, declines their request or cancels the player's own. `true`, or `false` when there was nothing. |
| `fetch_blocks()` | The blocked players, newest first: Array of `{player, created_at}`. |
| `block_player(player)` | Nothing passes between the two players, either way, and any contact between them goes. The blocked player is not told. `{player, created_at}`. |
| `unblock_player(player)` | Lifts the block (a removed contact does not come back). `true`, or `false` when there was none. |
| `report_player(player, reason: ReportReason, details := "", occurred_at := "", actor_id := "")` | Reports a player to the app's moderators; the reported player is not told. `details` is the player's own words (at most 1,000 characters), `occurred_at` when it happened (ISO-8601, within the past year; empty is now), `actor_id` the reported player's actor in the session when known. The report covers both players' recorded sessions from 15 minutes before. `{report_id, filed_at}`. Refusal: `RATE_LIMITED` (20 reports an hour). |

**Settings.** `fetch_settings()` and `set_settings()` answer `{is_minor, voice_send, voice_receive,
video_send, video_receive, choices, voice_allowed, video_allowed, voice_consent, video_consent,
updated_at}`. The four scopes are what the servers enforce: the player's choice, never more than
`voice_allowed` / `video_allowed`. `choices` holds only what the player picked (a medium left at
the default, everyone, has no key); a choice above what is allowed is kept and applies up to the
cap, so a player can only ever lower what they send and receive. A player under 18 (`is_minor`)
has voice and video at `SCOPE_OFF` until a parent consents (`voice_consent`, `video_consent`),
then at most `SCOPE_CONTACTS`.

Enums: `Scope` (`SCOPE_OFF`, `SCOPE_CONTACTS`, `SCOPE_EVERYONE`), `Medium` (`MEDIUM_VOICE`,
`MEDIUM_VIDEO`), `ConsentStatus` (`CONSENT_REQUESTED`, `CONSENT_ALREADY_GRANTED`,
`CONSENT_NOT_REQUIRED`: the last two send no email), `ReportReason` (`REASON_CHILD_SAFETY`,
`REASON_HARASSMENT`, `REASON_SEXUAL_CONTENT`, `REASON_HATE`, `REASON_SELF_HARM`,
`REASON_CHEATING`, `REASON_OTHER`).

```gdscript
# A "Mute and block" button on another player's name tag.
func _on_block_pressed(player_id: int) -> void:
	var result: CrowdyResult = await Crowdy.safety.block_player(player_id).completed
	if not result.ok:
		status.text = result.error_message

# Voice only from contacts, and the microphone offered only when voice can be sent.
var settings: CrowdyResult = await Crowdy.safety.set_settings(
		{"voice_send": CrowdySafety.SCOPE_CONTACTS, "voice_receive": CrowdySafety.SCOPE_CONTACTS}).completed
if settings.ok:
	mic_button.visible = settings.data.voice_send != CrowdySafety.SCOPE_OFF
```

### `CrowdyKit`

CrowdyCPP's Game Kit ([docs](https://docs.crowdedkingdoms.com/game-kit/intro)): typed calls to
the app's hubs on the platform's compute (ck-exec). The app must have the starter hubs deployed:
`world`, `matchmaker` and `session` (and `leaderboard` for `CrowdyLeaderboard`), by an org admin with `manage_compute` (the kit's
`topology.deploy`). The SDK calls them and does not deploy them. `Crowdy.start_session()` starts the kit with the session's client, so it signs in
with the same app token and refreshes it with the session. It opens its own hub connection on
the first call.

| Method | Description |
|---|---|
| `start(session) -> Error` | Starts on a started `CrowdyGameSession`; `ERR_UNCONFIGURED` otherwise. Restarting stops the previous kit first. |
| `stop()` | Fails open requests with `NOT_STARTED` and ends every watch. Objects handed out stay, and work again after the next `start()` (watch them again). |
| `is_started() -> bool` | |
| `queue(name) -> CrowdyMatchQueue` | The `matchmaker` starter's queue `name` (`casual`, ...), which hands out game sessions. One object per name, kept across restarts. |
| `ranked_queue(pool) -> CrowdyMatchQueue` | The app's `ranked` queue for rating pool `pool` (`chess:ranked`): matches by the `rating` hub's ratings and hands out ranked rooms (see Ratings and rooms). One object per pool. |
| `session(key) -> CrowdyKitSession` | The game session `key`, usually the one `CrowdyMatchQueue.matched` gave. One object per key. |
| `ratings(pool) -> CrowdyRatings` | The Elo ratings of `pool`, usually a queue's name (`chess:ranked`). One object per pool. |
| `leaderboard(name) -> CrowdyLeaderboard` | The board `name` of the `leaderboard` starter hub (`weekly`). One object per name. |
| `rooms(directory := "main") -> CrowdyRoomDirectory` | Creates, lists and finds rooms, and holds the player's invites. One object per directory. |
| `room(key) -> CrowdyRoom` | The room `key`: players, spectators, invites, turns and moves of one game. One object per key. |
| `topic(node_type, key, topic) -> CrowdyHubTopic` | Mirrors a public topic of any hub, for the app's own hubs. One object per topic. |
| `call_hub(node_type, key, method, args = null, action := false) -> CrowdyRequest` | Calls any hub's method with hub data. `action` adds an action id, so a call resent after a lost reply runs once (use it for anything that changes state). |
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
var queue := Crowdy.kit.queue("casual")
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

### `CrowdyLeaderboard`

A board of the app's `leaderboard` starter hub: scores ranked best first, in seasons the board's
schedule rolls (a new season starts empty). Players only read boards. A score comes from a hub
that decided it (a game hub calls the board's `submit` when a match ends); a player's own
`submit` is refused, so a client cannot post a score it made up. The hub must be deployed with
the app's other starters, and some hub of the app must submit to it: the `rating` and `room`
hubs in this repository do not. Board settings (`keep`, `order`, `top_size`, `season_cron`,
`max_entries`) are the developer's, not the game's.

| Method | Description |
|---|---|
| `top(limit := 0, offset := 0) -> CrowdyRequest` | A page of the board from `offset`: Array of `{rank, player, score}`, best first. A `limit` of 0 is the board's top size. |
| `around(radius := 5, player := 0) -> CrowdyRequest` | The entries ranked within `radius` of `player`, or of the player themself with 0: Array of `{rank, player, score}`. |
| `me() -> CrowdyRequest` | The player's own `{rank, player, score}`, or null without a score this season. |
| `season() -> CrowdyRequest` | `{season, started, entries, last}`: the season's number, its start (Unix milliseconds), how many players have a score, and `last`, which the starter fills from the season before (empty in the first season). |
| `watch() -> CrowdyRequest`, `unwatch()`, `get_board() -> Dictionary` | Mirrors the public `board` topic: `{season, season_started, entries, top}`, `top` being the board's top entries. |

Signal: `board_changed(board)`.

```gdscript
var weekly := Crowdy.kit.leaderboard("weekly")
weekly.board_changed.connect(func(board: Dictionary) -> void: _show_top(board.top))
await weekly.watch().completed
var mine: CrowdyResult = await weekly.around(3).completed  # the player and three either side
```

### Ratings and rooms

`CrowdyRatings`, `CrowdyRoomDirectory`, `CrowdyRoom` and `ranked_queue()` call four hubs the app
deploys: `rating`, `rooms`, `room` and `ranked`. They are not starter hubs: [docs/hubs.md](../../docs/hubs.md) is the contract
they implement, what each call takes and answers; [hubs/](../../hubs/README.md) holds them and
their deploy guide. Until they are deployed every call fails with `NOT_FOUND`.
[docs/turn-based-games.md](../../docs/turn-based-games.md) shows how to build a game on them.

They are game-agnostic, so one app (and one set of hubs) can host many games: every room names
its `game` (`"chess"`, `"ludo"`), and rating pools and queues are named `<game>:<mode>`
(`chess:ranked`). The hubs keep who plays, whose turn it is and the moves; the game's own rules
run in the game, which checks every move it receives (or in a hub written for that game).

**Ranked matchmaking.** `Crowdy.kit.ranked_queue("chess:ranked")` is a `CrowdyMatchQueue` on
the app's `ranked` hub, used as above, with three differences: it takes each player's rating
from the `rating` hub and ignores the one sent with `join()`, a proposal's place carries each
player's `ratings`, and `matched` gives the key of a ranked room reserved for the matched players
(open it with `room(key)` and `join()`). A match has 2 players, or `n` for a pool named
`...-<n>p` (`ludo:casual-4p`, 2 to 64). A room created with `ranked` is rated the same way,
but anyone can create one. Players never set ratings: the `room` hub reports the result, and
the `rating` hub moves both sides' ratings (Elo).

#### `CrowdyRatings`

| Method | Description |
|---|---|
| `me() -> CrowdyRequest` | The player's own entry: `{player, rating, games, wins, losses, draws, rank, provisional}`. A player with no games yet gets the pool's starting rating. |
| `lookup(players: PackedInt64Array) -> CrowdyRequest` | Entries of 1 to 100 players, in order: to show opponents' ratings. |
| `top(limit := 10, offset := 0) -> CrowdyRequest` | A page of the ranking (limit 1 to 100), best first. |
| `around(radius := 5) -> CrowdyRequest` | The entries ranked within `radius` (0 to 50) of the player. |
| `history(limit := 20) -> CrowdyRequest` | The player's last rated games: `{room, at, before, after, result, opponents}`. |
| `watch() -> CrowdyRequest`, `unwatch()`, `get_board() -> Dictionary` | Mirrors the public `board` topic: `{top, entries}`. |

Signal: `board_changed(board)`.

#### `CrowdyRoomDirectory`

| Method | Description |
|---|---|
| `create(options: Dictionary) -> CrowdyRequest` | Creates a room; the caller is its host and first player. `options`: `game` (required), `name`, `visibility` (`public` or `private`, default `public`), `max_players`, `min_players`, `spectators` (`anyone`, `invited`, `none`), `ranked` (a rating pool, or absent), `config` (the game's own). Answers `{key, code}`. |
| `list(filter := {}) -> CrowdyRequest` | Public rooms: `filter` takes `game`, `phase` (`lobby`, `playing`), `open` (has a free seat), `limit`, `after` (the last key of the previous page). Answers `{rooms, next}`. |
| `find(code: String) -> CrowdyRequest` | The room an invite code names (case does not matter): `{key, game, visibility}`. Refusal: `not_found`. |
| `decline(room: String) -> CrowdyRequest` | Declines an invite. |
| `find_player(gamertag: String, disambiguation := "") -> CrowdyRequest` | Players to invite by gamertag (whole, any case; the disambiguation narrows it down): `{players: [{player, gamertag, disambiguation}]}`, at most 10, empty when nobody matches. Only players whose game has called `watch_invites()` once can be found. |
| `watch() -> CrowdyRequest`, `get_rooms() -> Array` | Mirrors the public listing (`rooms` topic). Private rooms are never listed. |
| `watch_invites() -> CrowdyRequest`, `get_invites() -> Array` | The player's own invites, `{room, game, name, from, role, at}` (`role` is `player` or `spectator`), read again whenever the hub says they changed. It also lists the player under their gamertag, so others can `find_player()` them. |
| `unwatch()` | Stops both. |

Signals: `rooms_changed(rooms)`, `invites_changed(invites)`.

#### `CrowdyRoom`

A room goes from `lobby` to `playing` to `finished`, and `closed` once empty or idle. Its state
is `{key, game, name, visibility, code, host, phase, players, spectators, invited, ready, turn,
waiting, min_players, max_players, allow_spectators, config, moves, state, result, ranked,
resigned}`; `waiting` lists the players who may move now (`turn` is the first of them);
`invited` is a list of `{player, role}`, `state` is the game's own data (whatever the last move
set), and `code` is shown to members only. `moves` is the log, in order: `{player, move, at,
rolls?, revealed?}` for a move, `{player, at, resigned: true}` where a player resigned, left or
ran out of time (so a game of three or more can drop that seat at the same point everywhere). The hub reads the room
for each caller and tells members and invited players when it changed, so a private room's
state never reaches anyone else.

**Hidden information** (hands, decks, secret roles) lives in the room's **piles**, which the game
declares when it creates the room (`config.piles`): `secret` piles nobody reads (a deck, which
the hub shuffles itself), `owner` piles one player reads (`hand:<id>`), and `public` ones. A move
changes piles with `ops`, which the hub applies without knowing the rules:

```gdscript
# Create: a 52-card deck nobody sees, a hand per player, a public discard pile.
await Crowdy.kit.rooms().create({"game": "rummy", "max_players": 4, "config": {"piles": {
		"deck": {"visibility": "secret", "items": DECK},
		"hand": {"visibility": "owner", "per_player": true},
		"discard": {"visibility": "public"}}}}).completed
# A turn: draw one card unseen, then discard a card from the hand.
await room.act({"move": "draw_discard", "ops": [
		{"op": "move", "from": "deck", "to": "hand", "count": 1},
		{"op": "move", "from": "hand", "to": "discard", "items": ["7H"]}]}).completed
# The player's own hand: room.get_private().piles["hand:%d" % Crowdy.kit.get_player_id()]
```

Everyone else sees only pile sizes (`state.pile_sizes`) until the game ends (`state.final`).
Hidden **counters** (resources: `config.counters`, ops `add` and `transfer`) work the same way,
and the hub rolls dice (`roll`) and shuffles with numbers no player can predict.
See [docs/hubs.md](../../docs/hubs.md) for every op, and [hubs/](../../hubs/README.md) for the
hubs themselves.

| Method | Description |
|---|---|
| `watch() -> CrowdyRequest`, `unwatch()`, `refresh() -> CrowdyRequest` | Reads the room and reads it again on every change; `state_changed` fires each time. Refusal: `forbidden` (a private room you are not in or invited to). |
| `get_state() -> Dictionary` | The last state read; empty before `watch()`. |
| `get_private() -> Dictionary` | The player's own hidden view, `{piles: {name: [item]}, counters: {name: n}, data}` (a per-player pile or counter by its full name: `hand:<id>`, `gold:<id>`), read with the state and again when it changes; empty for spectators. |
| `join(code := "") -> CrowdyRequest` | Takes a seat. A private room needs an invite or its code. Refusals: `forbidden`, `full`, `started`, `reserved` (a ranked match's room). |
| `spectate(code := "") -> CrowdyRequest` | Watches without a seat, when the room's `spectators` allows it, or with a spectator invite. Refusals: `forbidden`, `full`. |
| `leave() -> CrowdyRequest` | Leaves the seat or stops spectating. Leaving a game in play resigns it. |
| `invite(player, as_spectator := false) -> CrowdyRequest` | The host invites a player to play or to watch; the invitee sees it in `CrowdyRoomDirectory.get_invites()`. Refusals: `forbidden`, `full`. |
| `uninvite(player)`, `kick(player) -> CrowdyRequest` | The host withdraws an invite or removes a player or spectator. |
| `configure(config: Dictionary) -> CrowdyRequest` | The host, in the lobby: `name`, `visibility`, `max_players`, `spectators`, `config`. |
| `ready(ready := true)`, `start_game() -> CrowdyRequest` | As in `CrowdyKitSession`: everyone ready, then the host starts. |
| `act(action: Dictionary) -> CrowdyRequest` | Plays a move in turn: `{move, state, next, ops, private}` (the move, the public game state after it, who plays next, pile and counter `ops`, and players' private `data`). `next` is a player id, or a list of ids who then each move once, in any order (simultaneous turns: only the last of them sends the next `next`); without it the turn passes round the seats. Refusals: `not_your_turn`, `finished`, `bad_request`, and an op's own (`empty`, `insufficient`, ...). |
| `report_result(result: Dictionary) -> CrowdyRequest` | Ends the game: `{winner: id}`, `{draw: true}`, `{ranking: [ids]}`, or `{winners: [ids]}` (the winning side: a team; everyone or nobody in a co-op game, which changes no rating). The result stands once every player reported the same one; reports that differ leave the game `disputed` and unrated. |
| `resign() -> CrowdyRequest` | Loses the game at once. |
| `get_role() -> String` | `player`, `spectator`, `invited`, or empty. |
| `is_host() -> bool`, `is_my_turn() -> bool`, `current_turn() -> int` | From the last state read: whether the player is among those `waiting` to move, and the first of them (0 outside `playing`). |

Signals: `state_changed(state)`, `private_changed(view)`.

```gdscript
# Host a private chess room and invite a friend to play and another to watch.
var created: CrowdyResult = await Crowdy.kit.rooms().create(
		{"game": "chess", "visibility": "private", "max_players": 2, "spectators": "invited"}).completed
var room := Crowdy.kit.room(created.data.key)
room.state_changed.connect(_show_room)
await room.watch().completed
var found: CrowdyResult = await Crowdy.kit.rooms().find_player("Ada").completed
if found.ok and found.data.players.size() == 1:  # several: let the player pick by disambiguation
	await room.invite(int(found.data.players[0].player)).completed
await room.invite(viewer_id, true).completed

# The friend, elsewhere: accept from the invite list.
var directory := Crowdy.kit.rooms()
directory.invites_changed.connect(func(invites: Array) -> void: _show_invites(invites))
await directory.watch_invites().completed
# ... on "Accept": await Crowdy.kit.room(invite.room).join().completed (or spectate()).
```

#### `CrowdyHubTopic`

| Method | Description |
|---|---|
| `watch()`, `resync() -> CrowdyRequest`, `unwatch()` | Subscribes and takes a snapshot; `resync()` takes a fresh one. |
| `get_state() -> Dictionary`, `is_watching() -> bool` | The last snapshot's body. |

Signals: `state_changed(state)`, `event_received(event)` (the topic's `event` messages).

## Not wrapped yet

CrowdyCPP has more than this extension exposes: the voxel grid store (`ChunkStore`: dense
16 × 16 × 16 grids, loading them around the player, writing them back), grid claims, channel voice
(party and guild), video, choosing whose voice a player receives (speaker lists), channel and
team management, completing an emailed confirmation or password reset in the game
(`confirmEmail`, `resetPassword`: the emailed pages do it), and the app's safety-log notice a game
shows while sessions are recorded (`admin().apps().recording(appId)`). Each fits as another class
beside `CrowdyIdentity` and `CrowdyGameSession`.

Of the Game Kit, matchmaking, game sessions, ratings, leaderboards and rooms have classes; any other hub
(starter or the app's own) is reached with `CrowdyKit.call_hub()` and `CrowdyKit.topic()`.
Not wrapped yet:

- The developer paths: deploying the app's hubs (`topology()`), connecting as a developer, and
  the admin endpoints (`MatchQueue::configure`, liveops `schedule`, a leaderboard's `submit`,
  `configure` and `roll`).
- A party member confirming a party (`MatchJoin::leader`), and a queue's public counts
  (`MatchQueue::counts()`, the `queue` topic).
- Private state of other hubs (a hand of cards: `PrivateState`), except a room's and invites.
- Typed classes for the other modules: the world and liveops, NPC areas and pets, card tables,
  tactics, encounters, minigames, instances, arenas, racing, territory, the economy (player,
  inventory, wallet, progression, achievements, quests, crafting, loot, production, markets,
  shops, trades), social (parties, guilds, chat), spectate, emotes and shard keys.
