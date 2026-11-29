# Shared World

A flat world where everyone who plays the app walks around together and chats with the players
near them. Play it from the main menu: **Shared World > Online** (sign in first) or **Offline**
(alone, nothing is sent).

## Controls

| Input | Action |
|---|---|
| WASD or arrow keys, mouse | Move and look |
| Enter | Open the chat line; Enter again sends what you typed |
| V (hold) | Talk: the players near you hear your microphone. "Talking..." shows at the top left. |
| Esc | Close the chat line while typing; otherwise back to the main menu |

While the chat line is open, typed keys go to it, the player stands still and V does not talk.

## Chat

- **Text** reaches the players within the session's `distance` (8 chunks of 16 m). Each message
  shows its sender's gamertag, or the start of their actor id when they have none. If the app
  refuses text chat, a notice in the chat box says so.
- **Voice** is push-to-talk, online only. It reaches the players in your chunk and the chunks
  next to it, plays from the speaker's body, so it gets quieter with distance, and shows
  "((( talking )))" over their head. The microphone is open only while V is held. If the server
  refuses your voice (the app has no voice permission, or your account's voice settings are off,
  as they are by default for players under 18), the chat box says so and V stops working until
  you leave the world.
- To try voice alone, run two instances from the editor (Debug > Customize Run Instances) signed
  in with two accounts; use headphones, or each instance hears the other through your speakers.

## Crowdy features it shows

| Feature | Where |
|---|---|
| Actor state replication: position, facing, animation and name in at most 82 bytes, sent with `set_actor_state` (only when changed) | `player/player.gd`, `world.gd` |
| Remote actors from `actor_joined`, `actor_updated`, `actor_left` and `get_remote_actors()` | `world.gd`, `player/remote_player.gd` |
| Proximity text with `send_text` and `text_received`; refusals from `send_rejected` | `world.gd`, `hud/chat_panel.gd` |
| Proximity voice with `send_voice`, `end_voice` and `voice_received`: microphone capture on a muted bus, playback through an `AudioStreamGenerator` in an `AudioStreamPlayer3D` | `voice/push_to_talk.gd`, `player/remote_player.gd`, `world.gd` |
| The player's gamertag from `identity.fetch_profile()` | `_load_player_name()` in `world.gd` |
