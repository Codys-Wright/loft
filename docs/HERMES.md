# Mirror Hermes Desktop voice on Plasma

This is a client of the [Desktop voice socket](https://github.com/Codys-Wright/hermes-agent/tree/feat/local-voice-share), not a standalone voice assistant. Use a compatible Desktop build (dfefcec or later for multiline captions and engine/agent metadata). The lab launcher sets `HERMES_DESKTOP_ATTACH_AS_IS=1` to attach to a ready, protocol-compatible gateway without replacing it solely for a different build SHA. Without one the pill says “Desktop offline”. Loft never opens the microphone, signs into a gateway, starts a separate session, transcribes audio or plays speech.

## Use

Enable local sharing in a compatible Hermes Desktop, then enable the pill in Loft → Settings → Menu Bar → Hermes. Sharing allows processes running as your user to read voice captions and control the call. Leave it off if that is inappropriate. Loft saves the display preference and falls back to the rightmost connected output. Desktop owns mute and spoken replies. Click Ready to turn input off, Off to re-arm, or Talk to start a conversation. Reconnection never reopens Talk.

- Ready accepts Right Ctrl and listens for configured wake words together. “Wake armed” means capture is actually running. Hold until LIVE, speak and release; wake resumes after the turn. Double-tap for Talk, tap once to hang up. Off disables both. Disconnect, timeout and lock close capture; reconnect or unlock returns to Ready unless you chose Off. Mute still wins.
- Click Mic for mute. Hang up, saying “stop” and tapping in Talk end audio only. Only Stop task requests an interrupt. The panel follows the same composer while it works, including after hang-up.
- Voice Chat and delegated GPT-Live tasks show the final visible assistant chat message. Show more expands the preview; Open thread focuses Desktop. Task results stay until dismissed or the next turn in that composer. Playback uses a short extract; GPT-Live may paraphrase. Direct live exchanges without a Hermes message show the voice transcript instead (15 seconds). No caption history is saved by Loft.

## Right Ctrl on Plasma

A QML override alone is not enough. All three pieces must agree:

1. Use the updated `loft` CLI and its `cli/loft/keymap/mac.json`. Menu Bar → Use Right Ctrl calls `loft keys group hermes-voice on` (off by default). `loft keys show --json` should list the enabled group, `wmKey: meta` and `xremap.following: true`. Disable the competing `right-ctrl-mod` group first.
2. Enable `programs.loft.plasma.enable` and `programs.loft.keyboard.enable`. `loft-plasma-keys.service` runs KDE xremap with device and config watching, reading `$LOFT_STATE_DIR/xremap/config.json`. Its modmap must contain `Ctrl_R` → `F19`. The shell watches this mapping too, so an unrelated F19 press cannot start a call when the switch is off. FK23 is XF86TouchpadOff on the tested evdev layout, not F23.
3. The updated `cli/loft/kwinkeys.py` must also be in the package used by `loft-plasma-shell.service`'s shortcut loader. Its generated `$XDG_RUNTIME_DIR/loft/plasma-keys/loft-keys.js` must be loaded in KWin with `loft-hermes` bound to F19 (no conflicting F19 action or cached F23 binding). `loft-kwin` already relays kglobalaccel press/release for all `loft-*` shortcuts to `KWin.qml`; no new daemon or per-press command. Check the actual binding with `gdbus call --session -d org.kde.kglobalaccel -o /kglobalaccel -m org.kde.KGlobalAccel.shortcutKeys '["kwin","loft-hermes","",""]'` (F19 = 16777282). A stale binding needs normal shortcut unload/unregister and reload, not just a shell source change.

## Protocol and checks

v1 `ptt` means Ready, `conversation` means Talk; legacy `wake` is accepted as Ready by Desktop. `wakeArmed`, `busy`, `notice`, `working` and `result` describe independent state. `controls` advertises hangup, dismiss and stopTask (requires the current opaque task and owner). Active call, agent and engine labels remain optional. Subscribers requesting `fullReply: true` accept frames up to 1 MiB including newline; otherwise the legacy 8192-byte budget applies. Oversized frames fall back to trimmed captions. No session or connection IDs are required.

`src/services/Hermes.qml` connects to `$XDG_RUNTIME_DIR/hermes/voice-v1.sock`. It subscribes once per connection and expects newline-delimited v1 snapshots. Sequence numbers increase across composer changes. Desktop sends a snapshot at least every 5 seconds; after 12 seconds without a valid one Loft drops the connection and clears the pill. Commands carry the opaque owner, never a guessed thread ID. Desktop must refuse stale commands and close any held input gate on disconnect, mute, mode change, lock or ownership loss. The protocol and Desktop hook locations are in the design linked above.

Run `node tests/hermes.test.js src/services/hermes.js` or `nix build --no-link .#loft-shell .#checks.x86_64-linux.hermes-protocol .#checks.x86_64-linux.theme-unit`. For UI tests use `loft-dev --session voice-test --compositor kwin --output-count 3 "$PWD"` with an isolated test socket, then `loft-dev --stop voice-test`.

Before rollout, check GPT-Live and chained calls, wake, interrupted captions, tool activity, silent replies, multi-window ownership, reconnect while held and thread focus. Verify that muting Hermes leaves another app's mic untouched.