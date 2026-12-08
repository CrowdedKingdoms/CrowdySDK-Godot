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
- On Linux and macOS it is plain text only your user can read, and the Account page says so.
  Sign out on a shared machine.

**Sign out** ends the session on the platform and deletes the file.

Organization tokens (`cko_...`) cannot be used: the platform takes them only for managed players,
and answers `ORG_TOKEN_NOT_ALLOWED` to everything Studio does.

## Pages

| Page | What it does |
|---|---|
| **Setup** | The steps above. |
| **Account** | The signed-in account, and where its session is kept. |
| **Apps** | The apps of your organizations. The selected one is the app every other page works on. Create (the datacenter is final), edit, archive and restore apps, and sync one to the project. |

## For contributors

`addons/crowdy_sdk/editor/` has two parts. `platform/` talks to the platform and knows no UI: one
class per area, whose methods answer a `CrowdyResult`. `ui/` has the pages, each a subclass of
`studio_page.gd`. Calls go through `studio_session.gd` and the native `CrowdyAdmin`, which sends
CrowdyCPP's generated operations by name, so no GraphQL is written here.

`tests/fake_platform.gd` stands in for the platform in the tests of `tests/studio/`.
