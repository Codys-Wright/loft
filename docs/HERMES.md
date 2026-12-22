# Mirror Hermes Desktop voice on Plasma

This is a client of the [proposed Desktop voice socket](https://github.com/Codys-Wright/loft/issues/90#issuecomment-7943268235), not a standalone voice assistant. It needs a Desktop build that implements the proposal. Without one the pill says “Desktop offline”. Loft never opens the microphone, signs into a gateway, starts a separate session, transcribes audio or plays speech.

## Use

Enable local sharing in a compatible Hermes Desktop, then enable the pill in Loft → Settings → Menu Bar → Hermes. Sharing allows processes running as your user to read voice captions and control the call. Leave it off if that is inappropriate. Loft saves the display preference and falls back to the rightmost connected output. Desktop owns the mic mode, mute and spoken replies. Reconnecting does not change them.

- Click the mode to cycle Off → PTT → Talk → Wake → Off. In PTT, hold Right Ctrl until LIVE, speak and release to send. Double-tap (or hold the second press) for conversation; tap again to return to PTT. A single short tap in PTT sends nothing.
- Use Right Ctrl requires Loft's Plasma keyboard layer. It maps Right Ctrl to F23 for KWin's `loft-hermes` shortcut. Turn off competing remaps, and turn off Use Right Ctrl to restore the key independently of the pill.
- Click Mic to toggle Desktop mute, the square to cancel, or the text to focus the thread. LIVE reflects Desktop capture, not the last button pressed. Partial text depends on what the active engine provides. No caption history is saved by Loft.

## Protocol and checks

`src/services/Hermes.qml` connects to `$XDG_RUNTIME_DIR/hermes/voice-v1.sock`. It subscribes once per connection and expects newline-delimited v1 snapshots. Sequence numbers increase across composer changes. Desktop sends a snapshot at least every 5 seconds; after 12 seconds without a valid one Loft drops the connection and clears the pill. Commands carry the opaque owner, never a guessed thread ID. Desktop must refuse stale commands and close any held input gate on disconnect, mute, mode change, lock or ownership loss. The protocol and Desktop hook locations are in the design linked above.

Run `node tests/hermes.test.js src/services/hermes.js` or `nix build --no-link .#loft-shell .#checks.x86_64-linux.hermes-protocol .#checks.x86_64-linux.theme-unit`. For UI tests use `loft-dev --session voice-test --compositor kwin --output-count 3 "$PWD"` with an isolated test socket, then `loft-dev --stop voice-test`.

Before rollout, check GPT-Live and chained calls, wake, interrupted captions, tool activity, silent replies, multi-window ownership, reconnect while held and thread focus. Verify that muting Hermes leaves another app's mic untouched.