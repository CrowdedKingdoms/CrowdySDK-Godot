# Crowdy Studio

The **Crowdy Studio** tab at the top of the Godot editor (beside 2D, 3D and Script) manages what
a game has on the Crowded Kingdoms platform, without leaving the editor. It comes with the SDK:
enable **Crowdy SDK** in Project Settings > Plugins. It is never part of an exported game.

Everything it does happens with your account's own rights. A page that changes something says
what, and asks before anything players notice.

## Set up a game

1. Open **Crowdy Studio** > **Setup** and choose the environment: Production, Development, or the
   address already in `crowdy/api_url`.
2. Sign in: with email and password, with a link sent by email, or with a provider the
   environment offers. The link returns to the editor by itself when the platform allows it;
   otherwise copy it from the email into **Sign-in link**.
3. Choose the app the game plays, or create one.
4. Press **Sync to project**. It writes `crowdy/api_url` and `crowdy/app_id` in
   `project.godot`, after showing what changes.

An account that has not yet accepted the platform's documents or given its age is asked when the
platform first requires it. The terms are yours to read and accept; Studio never accepts them
by itself.

Organizations, their members and billing are managed on the Studio website: **Web console**.

## Where the sign-in is kept

The session is in your user's settings folder, one file per environment, shared by all your
projects: `%APPDATA%\CrowdyStudio` on Windows, `~/.config/CrowdyStudio` on Linux,
`~/Library/Application Support/CrowdyStudio` on macOS. It is never in the project, so it cannot be
committed.

- On Windows it is encrypted for your Windows user (DPAPI).
- On Linux and macOS it is plain text only your user can read, and the Setup page says so.
  Sign out on a shared machine.

**Sign out** ends the session on the platform and deletes the file.

Organization tokens (`cko_...`) cannot be used: the platform takes them only for managed players,
and answers `ORG_TOKEN_NOT_ALLOWED` to everything Studio does.

## Pages

| Page | What it does |
|---|---|
| **Setup** | The steps above. |
| **Account** | Your gamertag, password and sessions. |
| **Apps** | The apps of your organizations. The selected one is the app every other page works on. Create (the datacenter is final), edit, archive and restore apps, and sync one to the project. |
| **Server Compute** | The app's hubs: the running version and its node types, switching one or all off and on, restarting a type, and activating another version. |
| **Deploy hubs** | Builds hubs on the platform and puts them live (below). |
| **Hub logs** | What hubs logged in the last 24 hours, by type and level. |
| **Access tiers** | What the players of each tier may do, and the features of your game they have: keys you define, which hubs read of a player. |
| **Players** | Who has access and on which tier. Grant it, change the tier, or revoke it, which also disconnects the player. |
| **Teams**, **Channels** | The app's teams and chat channels: the rules for all of them, and one's members, join requests and roles. |
| **Grids** | Boxes of the world's chunks with their own permissions (below). |
| **Inspector** | What a game started from the editor knows now: its sign-in, session state, traffic, kit, and the actors around the player. With several instances running (Debug > Customize Run Instances), choose which. It never shows tokens. |

## Deploy hubs

A hub is server code the platform runs for an app (Server Compute, ck-exec). An app runs one
version at a time, made of node types. **Deploy hubs** makes the next one:

1. Check the types it should have. The platform's starters are listed beside the project's own.
   A type left out stops, so include those that should keep running.
2. **Build** sends the sources; the platform compiles them, which takes about a minute. Its log
   is shown. Nothing is live yet.
3. **Deploy** lists what starts and what stops, asks, and puts the version live for every player.

To go back, activate an earlier version on **Server Compute**. Your role in the organization needs
`manage_compute` for this, and `view_compute_diagnostics` for logs.

### The project's own hubs

Put each hub's Rust crate in its own folder under `res://hubs` (or the folder in the
`crowdy/hubs_dir` project setting), beside a `hubs.json` that says how they are deployed:

```json
{
	"starters": ["world"],
	"types": {
		"rating": {"kind": "hub", "parent": "world", "crate": "rating", "client": true}
	},
	"seeded": ["rating"]
}
```

| Field | Meaning |
|---|---|
| `starters` | The platform's starter types to deploy beside them. |
| `types` | Your types by name, as in the platform's [manifest](https://docs.dev.crowdedkingdoms.com/exec/intro#the-manifest). `crate` is the folder's name. |
| `seeded` | Types that need secret randomness: each deploy gives them a new random `seed_b64`. Seeds are never saved; do not write one yourself. |
| `root` | The root type, when it is not the starters' (`world`). |

Only a crate's `Cargo.toml` and the `.rs` files under its `src/` are sent. To change a starter, put
a crate with its name in the folder: it is then used instead. [hubs/](../hubs) is a complete
example.

A mistake in `hubs.json`, such as an unknown field or a seeded type that does not exist, is named and
nothing is built.

## Grids

A grid decides who may do what in a box of chunks, such as `update_voxel_data` in a build area.
The smallest grid around a chunk counts. **Find** lists those between two corners.

| Tab | Decides |
|---|---|
| **Every player** | What every player with access to the app may do there. |
| **One player** | What one player is granted. The list shows all they may do, from every source. |
| **Team or channel** | What its members are granted, or only those with one role. |
| **Limits** | The only permissions possible there, whoever grants them. None checked: no limit. |

Teams, channels and grids are the app's own data: Studio signs in to the app as you to manage them,
so your account needs access to play it, and `manage_apps` in its organization for grids.

## Command line

The same operations, for scripts:

```powershell
godot --headless --path . -s res://addons/crowdy_sdk/editor/cli.gd -- --op=versions
godot --headless --path . -s res://addons/crowdy_sdk/editor/cli.gd -- --op=deploy --yes
```

It uses the sign-in of the editor's Crowdy Studio tab, so sign in there first; there is no password
or token option. The answer is printed as JSON. A change without `--yes` only says what it would do.
The exit code is 0 when the operation succeeded, else 1.

| Option | Meaning |
|---|---|
| `--app=<id>` | The app; the project's when left out. |
| `--env=prod`, `dev` or an address | The environment; the project's when left out. Another one needs `--app`. |
| `--out=<file>` | Writes the JSON there instead of printing it. |
| `--yes` | Makes the change. |

| Area | Operations (*changes, which need `--yes`*) |
|---|---|
| Account, apps | `whoami`, `apps`, *`createapp`*, *`sync`* |
| Access | `tiers`, `features`, *`definefeature`*, *`grantfeature`*, *`revokefeature`*, `players`, *`grantaccess`*, *`revokeaccess`* |
| Hubs | `status`, `versions`, `instances`, `logs`, `starters`, `build`, *`deploy`*, *`activate`*, *`enable`*, *`disable`*, *`restart`* |
| Teams, channels | `teams`, `channels`, `groupdetail`, `teampolicy`, `channelpolicy`, *`createteam`*, *`createchannel`*, *`updategroup`*, *`deletegroup`*, *`addmember`*, *`removemember`*, *`setroles`*, *`createrole`*, *`updaterole`*, *`deleterole`*, *`setteampolicy`*, *`setchannelpolicy`* |
| Grids | `grids`, `gridpermissions`, `gridgrants`, `gridlimits`, `gridopen`, *`creategrid`*, *`deletegrid`*, *`grantgrid`*, *`revokegrid`*, *`setgridlimits`*, *`setgridopen`* |

`--op=help` lists every operation with its options, without a sign-in. Lists are separated by commas
(`--types=world,room`, `--keys=`, `--roles=`, `--perms=`; `--roles=` with nothing is an empty list),
and a chunk is `x,y,z`. `--kind` is `team` or `channel`. A limit of 0 in a policy is no limit.

`build` compiles the hubs without putting anything live. `deploy` builds and puts live the types in
`hubs.json`, or those in `--types`.

## For contributors

`addons/crowdy_sdk/editor/` has these parts:

| Folder | Role |
|---|---|
| `platform/` | Talks to the platform and knows no UI: one class per area, whose methods answer a `CrowdyResult`. |
| `ui/` | The pages, each a subclass of `studio_page.gd`, and what they are built from. |
| `cli/` | The command line. Its operations are in the `*_commands.gd` files. |
| `inspector/` | The editor's side of the Inspector, over Godot's debugger. The game's side is `inspector_reporter.gd`, beside `crowdy.gd`. |

Every call goes through `studio_session.gd` and the native `CrowdyAdmin`, which sends CrowdyCPP's
generated operations by name, so no GraphQL is written here.

Every call is a round trip to the platform, so a page reads what it shows with one `send_all()`, which
sends its calls together. Use `send()` after another only when a call needs the earlier answer.

`tests/fake_platform.gd` stands in for the platform in the tests of `tests/studio/`. To check Studio
against the real one, run `tools/studio_check.tscn`: it reads everything and changes nothing.
