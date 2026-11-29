# Kit Match

Two players meet through matchmaking and play a turn-based game to 10 points, all of it run by
the app's Game Kit hubs: `Crowdy.kit` ([SDK README](../../addons/crowdy_sdk/README.md#crowdykit)).
Online only: play it from the main menu with **Kit Match > Online**.

## Before you play

The app (`crowdy/app_id`) must have the `world`, `matchmaker` and `session` starter hubs deployed
([Game Kit deploy](https://docs.crowdedkingdoms.com/game-kit/deploy)). The SDK does not deploy
them. Without them, Find match fails with `NOT_FOUND`.

## Play a match

1. In the editor, Debug > Customize Run Instances: 2 instances. Sign each in with its own account.
2. Both press **Find match**. Each joins the `ranked` queue and waits. When the queue proposes a
   match, the demo accepts it, and both open the session the match names.
3. Both press **Ready**. The host (whoever joined the session first) then presses **Start**.
4. On your turn, score 0 to 3 points. A player who does not move in time (30 s) loses the turn.
   The first to 10 points wins, and both instances show who won.

**Back** leaves the queue or the session first, so neither keeps a player who has gone.

## How it works

`match.gd` shows only what the hubs say: the queue's place (`place_changed`) and the session's
state (`state_changed`). Its buttons send calls and show refusals as the status line, for
example `not_your_turn`. The hub decides whose turn it is and who won, so both instances always
agree.
