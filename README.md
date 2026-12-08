# CrowdySDK-Godot

Crowded Kingdoms for Godot 4.7: player accounts and realtime multiplayer, as a Godot addon built
on the CrowdyCPP C++ SDK.

```text
addons/crowdy_sdk/   The SDK. This folder is all a game needs.
native/              C++ source of the addon's library, its dependencies and build scripts.
tests/               Smoke test and GdUnit4 tests of the SDK.
tools/               Checks run by hand with real accounts (hubs, account calls, Studio).
docs/                Beyond the SDK API: Crowdy Studio, turn-based games, and the hubs' contract.
hubs/                The Rust hubs those classes call (ratings, rooms), with their deploy guide.
demos/               Example games built on the SDK (moving to their own repository later).
project.godot        Opens this repository in Godot, to run the demos and tests.
```

## Add Crowdy to a game

1. Build the library once (below), or take `addons/crowdy_sdk/` from someone who has.
2. Copy `addons/crowdy_sdk/` into the game, at the same path, and commit it there.
3. In the game: Project Settings > Plugins > enable **Crowdy SDK**.
4. Open the editor's **Crowdy Studio** tab, sign in, choose or create the app and press **Sync to
   project** ([docs/studio.md](docs/studio.md)).

The game then uses the `Crowdy` autoload; see the [SDK README](addons/crowdy_sdk/README.md).
To update a game, build here and copy the folder again:

```powershell
robocopy addons\crowdy_sdk D:\path\to\game\addons\crowdy_sdk /MIR
```

## Work on the SDK

```powershell
git submodule update --init --recursive
.\native\build_windows.ps1 -VcpkgRoot D:\path\to\vcpkg
godot --headless --path . res://tests/smoke_test.tscn
.\addons\gdUnit4\runtest.cmd --godot_binary path\to\godot.exe -a res://tests
```

`addons/gdUnit4/` is [GdUnit4](https://github.com/godot-gdunit-labs/gdUnit4) 6.2.3, the test
framework of `tests/`; games do not copy it.

Demos, tests and tools `preload()` by UID, so a preload survives moving its file: right-click the
file in the FileSystem dock and choose **Copy UID**. Commit each script's `.uid` file.
`addons/crowdy_sdk/` preloads by path: games keep it at that path, and a UID there prints errors the
first time the editor opens a game that has no `.godot/` cache yet.

`tests/` runs offline. What needs a real account runs by hand from `tools/`: open the scene,
run it (F6), type the account and press Run. `tools/account_check.tscn` signs in, reads the
profile and linked sign-ins, and changes the gamertag; `tools/hubs_online_check.tscn` plays the
hubs with two accounts (see [hubs/README.md](hubs/README.md)); `tools/studio_check.tscn` reads
everything Crowdy Studio shows of the project's app, with the account signed in on the editor's
Crowdy Studio tab, and changes nothing.

On Linux, build with `native/build_linux.sh` (not yet run on a Linux system). Details in [native/README.md](native/README.md).
Run the demos by opening this folder in Godot.
