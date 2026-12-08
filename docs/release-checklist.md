# Zeitklus 2.0 release checklist

## Release tracks

- Develop 2.0 on `codex/release-2.0` during Game Off 2026 voting. Keep the jam submission and its existing exports frozen.
- Put all 2.0 playtest and release artifacts under `build/2.0/`.
  - Windows ZIP: `build/2.0/zeitklus-2.0-windows-x64.zip`
  - Loose Windows build: `build/2.0/windows/`
  - macOS ZIP: `build/2.0/zeitklus-2.0-macos.zip`
  - Web ZIP: `build/2.0/zeitklus-2.0-web.zip`, with `index.html` at the ZIP root
- Merge 2.0 into `main` and update the public itch.io files after [Game Off voting ends](https://itch.io/jam/game-off-2026) on January 2, 2027 at 6:37 a.m. JST.

## Windows build

- Install the exact Godot 4.7.2 stable Windows x64 export template.
- Prefer `scripts/install_windows_export_template.ps1`; it verifies the pinned official template SHA-256 before installing it.
- Set `SHIFT_GODOT_BIN` to the Godot 4.7.2 console executable when Godot is not on `PATH`.
- Run `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/export_windows.ps1`.
- Confirm the script reports `export_ok` and updates both the 2.0 Windows ZIP and loose build.
- Extract the ZIP into a new folder on a clean Windows x64 machine and launch `Zeitklus.exe`.
- Expect an unsigned-app warning until a signing certificate is added. Allow the Windows Firewall prompt for the host on private networks; do not require public-network access for local testing.

## Replay and highlights smoke test

- Complete a match and open it from Match History. Switch seats, play a round, and check that private hands stay private during live play.
- For MP4 capture and merging on Windows or macOS, install FFmpeg with H.264 encoding on PATH or set `ZEITKLUS_FFMPEG` to its executable. Export a round, open it in Highlights, then merge two clips in reverse order and play back the result.
- On Web, verify playback and local history. MP4 capture and merging use the desktop build.

## Multiplayer smoke test

- Set `shift/network/signaling_url` in `project.godot` before export. For temporary local testing, `SHIFT_SIGNALING_URL` overrides the project URL at runtime.
- Configure the intended secure WebSocket signaling URL for the release environment; the checked-in URL points to a local signaling service for development only. Keep the checked-in ICE configuration as a public STUN fallback and never embed permanent TURN credentials in the project or export.
- Create a Cloudflare Realtime TURN key. Store `CLOUDFLARE_TURN_KEY_ID` and `CLOUDFLARE_TURN_API_TOKEN` only in the signaling host's encrypted secret settings; set `TURN_CREDENTIAL_TTL_SECONDS=14400` unless a different bounded lifetime is intentional.
- Request signaling `GET /health`. Confirm `relay.provider` is `cloudflare`, `relay.configured` is `true`, and the response contains no key ID, API token, temporary username, or temporary credential.
- On machine 1, host a lobby and verify the six-character room code is shown without exposing its IP address.
- On machine 2, join by room code over a different home/mobile network when possible and confirm gameplay uses a direct WebRTC route.
- Block direct traversal on a test network while allowing TURN/TLS on TCP 443; repeat the join and confirm gameplay connects through Cloudflare TURN.
- Confirm Cloudflare Realtime analytics records the relay smoke test, review current free-tier/pricing limits, and enable usage plus billing alerts before publishing.
- Repeat with four active players and, separately, up to four spectators.
- Start a match and exercise every phase: start, Main 1, simultaneous hand play, reveal/resolution, Main 2, and turn end.
- Verify a disconnected non-host freezes appropriately, can reconnect inside the grace period, and forfeits after the deadline.
- Verify host loss closes the match for all remaining participants with the distinct host-disconnected result.
- Temporarily remove/disable the Cloudflare secrets and verify signaling health reports relay unconfigured while direct-capable clients can still use STUN. On a restrictive network where neither direct nor relay is available, verify the actionable `direct_connection_failed` result.

## itch.io upload

- Upload the three 2.0 ZIPs to the existing Zeitklus project. Mark the Windows and macOS downloads for their platforms and select the Web ZIP for browser play.
- For manual uploads, keep the ZIP structure flat so `Zeitklus.exe`, `Zeitklus.pck`, and the exported WebRTC DLL are together as produced.
- For Butler, run `butler push build/2.0/zeitklus-2.0-windows-x64.zip <account>/<game>:windows-x64` after installing and authenticating Butler.
- Download the uploaded build through the itch.io app or browser and repeat the clean-machine launch plus a two-machine direct-connect check.
