# Mirror Hermes Desktop voice on Plasma

This is a client of the [Desktop voice socket](https://github.com/Codys-Wright/hermes-agent/tree/feat/local-voice-share), not a standalone voice assistant. Use a compatible Desktop build (dfefcec or later for multiline captions and engine/agent metadata). The lab launcher sets `HERMES_DESKTOP_ATTACH_AS_IS=1` to attach to a ready, protocol-compatible gateway without replacing it solely for a different build SHA. Without one the pill says “Desktop offline”. Loft never opens the microphone, signs into a gateway, starts a separate session, transcribes audio or plays speech.

## Use

Enable local sharing in a compatible Hermes Desktop, then enable the pill in Loft → Settings → Menu Bar → Hermes. Sharing allows processes running as your user to read voice captions and control the call. Leave it off if that is inappropriate. Loft saves the display preference and falls back to the rightmost connected output. Desktop owns the mic mode, mute and spoken replies. Reconnecting does not change them.

- Click the mode to cycle Off → PTT → Talk → Wake → Off. In PTT, hold Right Ctrl until LIVE, speak and release to send. Double-tap (or hold the second press) for conversation; tap again to return to PTT. A single short tap in PTT sends nothing.
- An active call or fresh answer opens a non-keyboard layer under the pill. Scroll for older words; incoming text follows the newest line. Desktop expires replies after 15 seconds, not on a Loft heartbeat.
- Click Mic to toggle Desktop mute, the square to cancel, or the text to focus the thread. LIVE reflects Desktop capture, not the last button pressed. Partial text depends on what the active engine provides. No caption history is saved by Loft.

## Right Ctrl on Plasma

A QML override alone is not enough. All three pieces must agree:

1. Use the updated `loft` CLI and its `cli/loft/keymap/mac.json`. Menu Bar → Use Right Ctrl calls `loft keys group hermes-voice on` (off by default). `loft keys show --json` should list the enabled group, `wmKey: meta` and `xremap.following: true`. Disable the competing `right-ctrl-mod` group first.
2. Enable `programs.loft.plasma.enable` and `programs.loft.keyboard.enable`. `loft-plasma-keys.service` runs KDE xremap with device and config watching, reading `$LOFT_STATE_DIR/xremap/config.json`. Its modmap must contain `Ctrl_R` → `F19`. The shell watches this mapping too, so an unrelated F19 press cannot start a call when the switch is off. FK23 is XF86TouchpadOff on the tested evdev layout, not F23.
3. The updated `cli/loft/kwinkeys.py` must also be in the package used by `loft-plasma-shell.service`'s shortcut loader. Its generated `$XDG_RUNTIME_DIR/loft/plasma-keys/loft-keys.js` must be loaded in KWin with `loft-hermes` bound to F19 (no conflicting F19 action or cached F23 binding). `loft-kwin` already relays kglobalaccel press/release for all `loft-*` shortcuts to `KWin.qml`; no new daemon or per-press command. Check the actual binding with `gdbus call --session -d org.kde.kglobalaccel -o /kglobalaccel -m org.kde.KGlobalAccel.shortcutKeys '["kwin","loft-hermes","",""]'` (F19 = 16777282). A stale binding needs normal shortcut unload/unregister and reload, not just a shell source change.

## Protocol and checks

Optional v1 fields `active`, `agent` (profile) and `engine` (latched mode) identify the call; older publishers still work without those labels. Transcript and reply each retain up to 4096 UTF-16 units, further trimmed from the start when necessary to fit the 8192-byte JSON frame including newline. No session or connection IDs are required.

`src/services/Hermes.qml` connects to `$XDG_RUNTIME_DIR/hermes/voice-v1.sock`. It subscribes once per connection and expects newline-delimited v1 snapshots. Sequence numbers increase across composer changes. Desktop sends a snapshot at least every 5 seconds; after 12 seconds without a valid one Loft drops the connection and clears the pill. Commands carry the opaque owner, never a guessed thread ID. Desktop must refuse stale commands and close any held input gate on disconnect, mute, mode change, lock or ownership loss. The protocol and Desktop hook locations are in the design linked above.

Run `node tests/hermes.test.js src/services/hermes.js` or `nix build --no-link .#loft-shell .#checks.x86_64-linux.hermes-protocol .#checks.x86_64-linux.theme-unit`. For UI tests use `loft-dev --session voice-test --compositor kwin --output-count 3 "$PWD"` with an isolated test socket, then `loft-dev --stop voice-test`.

Before rollout, check GPT-Live and chained calls, wake, interrupted captions, tool activity, silent replies, multi-window ownership, reconnect while held and thread focus. Verify that muting Hermes leaves another app's mic untouched.