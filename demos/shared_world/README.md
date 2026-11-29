# Shared World

A flat world where everyone who plays the app walks around together and chats with the players
near them. Play it from the main menu: **Shared World > Online** (sign in first) or **Offline**
(alone, nothing is sent).

## Controls

| Input | Action |
|---|---|
| WASD or arrow keys, mouse | Move and look |
| Enter | Open the chat line; Enter again sends what you typed |
| Esc | Close the chat line while typing; otherwise back to the main menu |

While the chat line is open, typed keys go to it and the player stands still.

## Chat

- **Text** reaches the players within the session's `distance` (8 chunks of 16 m). Each message
  shows its sender's gamertag, or the start of their actor id when they have none. If the app
  refuses text chat, a notice in the chat box says so.

## Crowdy features it shows

| Feature | Where |
|---|---|
| Actor state replication: position, facing, animation and name in at most 82 bytes, sent with `set_actor_state` (only when changed) | `player/player.gd`, `world.gd` |
| Remote actors from `actor_joined`, `actor_updated`, `actor_left` and `get_remote_actors()` | `world.gd`, `player/remote_player.gd` |
| Proximity text with `send_text` and `text_received`; refusals from `send_rejected` | `world.gd`, `hud/chat_panel.gd` |
| The player's gamertag from `identity.fetch_profile()` | `_load_player_name()` in `world.gd` |
