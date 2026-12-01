# Crowdy SDK: native library

The C++ GDExtension behind `addons/crowdy_sdk`. Games never need this folder: they use the built
library in `addons/crowdy_sdk/bin/`. Change things here only to change what the SDK can do.

```text
native/
├── src/                 The extension (C++). One class per file pair; see below.
├── third_party/
│   ├── crowdycpp/       CrowdyCPP, the Crowded Kingdoms C++ SDK (submodule).
│   └── godotcpp/        godot-cpp, Godot's C++ bindings (submodule).
├── CMakeLists.txt       Builds godot-cpp, CrowdyCPP and the extension in one build tree.
├── build_windows.ps1    Configures and builds into build/, output into addons/crowdy_sdk/bin/.
└── build/               Build tree (not committed).
```

## Build (Windows)

Visual Studio 2022 or newer with the C++ workload, and vcpkg with libcurl (with WebSockets, for the
Game Kit's hub connection), OpenSSL and libopus (voice chat):

```powershell
git submodule update --init --recursive
vcpkg install curl[websockets] openssl opus --triplet x64-windows
.\native\build_windows.ps1 -VcpkgRoot D:\path\to\vcpkg
godot --headless --path . res://tests/smoke_test.tscn
.\addons\gdUnit4\runtest.cmd --godot_binary path\to\godot.exe -a res://tests
```

`-Config RelWithDebInfo` adds debug symbols; `-Clean` deletes the build tree first (needed after
changing `-VcpkgRoot` or moving the submodules). Restart the Godot editor after a build: it does
not reload the library while running. The extension targets the Godot 4.7 API
(`GODOTCPP_API_VERSION` in `CMakeLists.txt`, `compatibility_minimum` in the `.gdextension`).

## Source files

| File | Godot class or role |
|---|---|
| `register_types.cpp` | Entry point: registers the classes below. |
| `crowdy_identity.*` | `CrowdyIdentity`: sign-in (password, emailed link, social), the gates a new account passes, account management (gamertag, password, linked sign-ins, sessions, deletion), app-token mint. |
| `crowdy_game_session.*` | `CrowdyGameSession`: the realtime session (CrowdyCPP's `startGameSession` and `WorldSession`) as signals, voxel edits sent, heard and read, and proximity voice sent and received. |
| `voice_chat.*` | `VoiceChat` (not a Godot class): Godot audio to Opus voice packets and back, with CrowdyCPP's voice convention (packetizer, jitter buffer). |
| `crowdy_request.*`, `crowdy_result.*` | `CrowdyRequest` (awaitable) and `CrowdyResult`; `PendingRequests` tracks a class's open requests. |
| `crowdy_kit.*` | `CrowdyKit`: CrowdyCPP's Game Kit over the game session's client. It owns the one `KitRuntime` (hub connection) every kit object shares, builds the `matchmaker`, `session` and `leaderboard` modules on it, hands out the classes below, and calls any hub (`call_hub`). |
| `crowdy_match_queue.*` | `CrowdyMatchQueue`: one matchmaking queue (`MatchQueue`). |
| `crowdy_kit_session.*` | `CrowdyKitSession`: one game session (`GameSessionHandle`). |
| `crowdy_leaderboard.*` | `CrowdyLeaderboard`: one board of the `leaderboard` starter (`LeaderboardHandle`, built by the kit's `LeaderboardsKit`). |
| `crowdy_ratings.*` | `CrowdyRatings`: one pool of the `rating` hub (calls, and the `board` topic as a `HubState`). |
| `crowdy_room_directory.*` | `CrowdyRoomDirectory`: the `rooms` hub (calls, the `rooms` topic, the player's invites as a `PrivateState`). |
| `crowdy_room.*` | `CrowdyRoom`: one room of the `room` hub, its state a `PrivateState` read with `state`. |
| `crowdy_safety.*` | `CrowdySafety`: the player's safety controls in one app (CrowdyCPP's `client.safety()`) on the game session's client, as `CrowdyKit` uses it. |
| `crowdy_hub_topic.*` | `CrowdyHubTopic`: any hub's public topic (`HubState`). |
| `hub_endpoint.h` | `HubEndpoint` (not a Godot class): one hub (node type, key) called by method name over the kit's runtime, with its `KitCalls`. |
| `client_calls.h` | `ClientCalls` (not a Godot class): the GraphQL requests of an object that shares a client it does not own (`CrowdySafety`), held until its poll. |
| `kit_calls.h` | `KitCalls` (not a Godot class): a kit object's requests and listener events, held until its poll. |
| `crowdy_app_token.*` | `CrowdyAppToken`: the opaque token passed from identity to session. |
| `async_host_election.*` | Host election that does not block the main thread. |
| `background_call.h` | Runs one blocking call (connecting) on its own thread. |
| `client_config.*` | Transport and timeout settings every CrowdyCPP client uses. |
| `conversions.*` | Strings, bytes, chunks, actor ids, hub data (Json/JVal and Variant) and error codes between CrowdyCPP and Godot. |

## Threading rules

- Scripts only run on the main thread. CrowdyCPP delivers callbacks from `CrowdyClient::poll()` and
  `WorldSession::tick()`, which the classes call from their own `poll()`.
- Signals raised inside a CrowdyCPP callback are queued and emitted after it returns, so a script
  may call any method from a handler, `stop()` included.
- Closures handed to CrowdyCPP capture plain C++ values (a request id, `this`), never Godot
  objects: CrowdyCPP may copy or destroy them on its own threads. Game Kit closures capture a
  weak link to their object's inbox (`KitCalls`) instead of `this`: the kit runs callbacks still
  queued when it closes, after the object may be gone. `CrowdySafety`'s do the same
  (`ClientCalls`), since the game session's client it shares can outlive it.
- Blocking calls run in a `BackgroundCall` on copies of what they need. No thread is detached:
  destroying the owner waits for the call, so nothing runs after Godot unloads the library.

## Game Kit objects

`CrowdyRatings`, `CrowdyRoomDirectory` and `CrowdyRoom` call hubs that are not CrowdyCPP starters,
so CrowdyCPP has no typed module for them: they call `KitRuntime::call()` by method name through a
`HubEndpoint`, and mirror with CrowdyCPP's `HubState` and `PrivateState`. What those hubs answer
is specified in [docs/hubs.md](../docs/hubs.md); change both together.
