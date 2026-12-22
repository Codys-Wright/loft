# Hermes voice on Plasma

Loft is a separate voice client. It does not read Desktop's windows, attach to an existing live call, or change the system default mic. The pill and the Right Ctrl remap are both opt-in.

## Connect

Use a Hermes Webapp origin with session-token authentication, socket tickets, transcription and (optionally) speech synthesis. In `$XDG_CONFIG_HOME/loft/hermes.json` (normally `~/.config/loft/hermes.json`) set:

```json
{
  "origin": "https://hermes.example.org",
  "profile": "default",
  "tokenFile": "~/.config/loft/hermes-session-token"
}
```

Reference a separately provisioned, user-only file containing the session token. Never put the token in the Nix store or shell settings. Re-enable the pill after changing the connection. Sign into the same Webapp in your browser for thread links.

In Settings → Menu Bar → Hermes, enable the pill. Choose an output or leave it on Rightmost. Turn on Use Right Ctrl if Loft's Plasma keyboard layer is enabled. This dedicates Right Ctrl to F23 via xremap; KWin's `loft-hermes` action supplies press and release, not repeats. Disable any competing Right Ctrl mapping first. Turn off Use Right Ctrl to restore the key, independently of the pill.

- Click the mode to cycle Off → PTT → Talk → Wake → Off. In PTT, hold Right Ctrl until LIVE, speak and release to send. Double-tap (or hold the second press) to enter Talk; tap once to exit. Talk returns to PTT on restart.
- Talk uses pauses to end utterances. Capture stops during processing and playback. The Mic button mutes just this client. The square cancels the turn and exits hands-free capture. The LIVE label indicates capture, including wake detection.
- Wake requires an enabled GUI client listener on the gateway. Disarm Desktop's listener first: the owner socket receives `wake.detected`. The detected profile selects the thread. Wake takes one utterance and re-arms. Do not leave hands-free capture enabled in private conversations.
- Click the middle of the pill to open the stored thread. The first line (up to 180 characters) is shown and optionally spoken. Preview partials depend on the gateway's streaming STT policy; the final WAV transcription is authoritative. This is chained voice, not GPT-Live.

## Verification

`nix build .#loft-shell .#checks.x86_64-linux.theme-unit --no-link` builds the shell and runs the Python checks. `tests/test_hermes.py` uses a local test server and generated frames, not a live login or microphone. For UI checks use an isolated `loft-dev --session voice-test --compositor kwin --output-count 3 "$PWD"` with the new shell package. Verify placement, unplug fallback, a missing-config error, and Off. Stop with `loft-dev --stop voice-test`.

With an authorized test account and real audio, check both Ctrl keys, double-tap-and-hold, wake latency, partial text, tool names, cancel, reply playback without self-triggering, and that the browser opens the right profile and thread. Check that mute does not affect a second application. No live deployment is required for the automated checks.
