<p align="center"><img src="assets/artwork/logo.png" width="460" alt="Zeitklus: The Cycle of Ages logo"></p>

# Zeitklus: The Cycle of Ages

[Play Zeitklus on itch.io](https://anarchira.itch.io/zeitklus) · [Game Off 2026 submission](https://itch.io/jam/game-off-2026/rate/5477351)

Zeitklus is a competitive card game where the table cycles through **Rise**, **Flourish**, and **Fall**. Each card has two halves. Flip cards to play the half that fits the current context, then build a hand that earns the most from its ranks, shape, context, and field effects. Play abilities to reshape your hand, turn the context clock, or disrupt an opponent.

![Hand Play in Zeitklus with the score preview above the hand and the ability tray open on the right](docs/images/hand-play.jpg)

## Play

- **Tutorial** teaches the controls, scoring, and abilities in a guided match.
- **Practice** is an offline match with configurable bots and on-demand hints from Zetty.
- **Create Lobby** or **Join Lobby** for online play with up to four players. Share the six-character code with friends or spectators. The host can fill open player seats with bots.

Play in your browser on itch.io or download the Windows or macOS build. To play from source, open `project.godot` in Godot 4.7.2. Online play from source requires the Godot WebRTC Native extension. [WebRTC Native downloads](https://github.com/godotengine/webrtc-native/releases/tag/1.2.2-stable)

### Practice

In the Practice lobby, click **Avatar** next to **You** to choose your portrait. If a bot has it, you swap portraits. Play against up to three bots, choose their portraits, and set each bot to **Easy**, **Standard**, or **Hard**. Practice defaults to an untimed race to three round wins. Use **Practice Settings** to change the win condition, timers, or ability deck.

During **Hand Play**, click **Zetty** above the score display for your best guaranteed hand, then click again for the play sequence. Card numbers count from the left and update as you sort or move cards. Zetty tracks your progress through the sequence and recalculates when an action invalidates the plan, such as when a random ability resolves. Drag Zetty to move it.

## 2.0 playtest

- **Match History** saves completed matches locally. Watch replays at 1080p and switch viewpoints to follow each player's card choices, ability tray, and targets. Favorite a match to keep it beyond the ten most recent unfavorited matches.
- **Highlights** lets you export rounds as 1080p MP4s, watch them in-game, and merge clips in the order you select them. Rename clips, mark favorites, or use **Upload GIF** to share a clip or merged highlight on Catbox. Once the upload finishes, use **Copy Link** to share it.
- **Shared pen** gives each player a seat color for drawing on the table, with an eraser and a clear button for their own lines. Menu and lobby buttons now have hover and press feedback, and the live score is easier to read.

On desktop, clip recording, merging, playback, and GIF conversion use FFmpeg with libx264, Theora, and Vorbis support. Add FFmpeg to `PATH` or set `ZEITKLUS_FFMPEG` to its executable. [FFmpeg downloads](https://ffmpeg.org/download.html)

## Credits

Made by **anarchira** and **akts625**. Music by Serjo De Lua (Keys of Moon Music), used with the composer's published permission for games. [The Epic Hero](https://www.youtube.com/watch?v=6wMNM0BjJGM) · [Composer's channel](https://www.youtube.com/@KeysofMoonMusic)

The in-game Credits list the [sound and ambience creators](assets/sound_effects/README.md), [typeface](assets/fonts/mountain_king/ATTRIBUTION.md), and tools used to make Zeitklus. The game code is available under the [MIT License](LICENSE).
