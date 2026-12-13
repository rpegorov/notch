# Validation

Use Xcode with a macOS 26 or newer SDK and Swift 6.2+. Run focused tests during development. Prepare a candidate with the full sequence below on an Apple Silicon Mac.

```sh
swift test -j 2
python3 Tests/Bridge/test_requests.py
node Tests/Bridge/web.mjs
Scripts/build-app
Scripts/check-app
```

The check script creates a temporary home for fixture data and exercises a real bundle using an unordered AppKit panel. It verifies native media messages, file import, pin recovery, original file survival and the idle/card/Hub lifecycle. It reports a short CPU sample and renders seven screens. A second process places a transparent, non-key test panel outside all display bounds. It sends in-process mouse events to the real SwiftUI controls, checking navigation, close, card handling and Pomodoro start/pause while refusing normal input. This is not a test of visible window ordering, interactive permissions or long-term power usage.

## Playback and HUD checks

Use the same temporary home as in `Scripts/check-app` and add `--player-example` after the render output path to render a sample IINA track, a compact playback card and a volume HUD. The offscreen interaction check also sends pause to an in-memory player and opens Now from the HUD.

For standalone HUD checks, turn off competing key handlers. Verify volume, mute and built-in brightness independently, including repeats, Option-Shift fine steps, normal Option shortcuts, fixed outputs, revoked permission, disabled channels and quit. Compare the four styles, check Reduce Motion and confirm that preview clicks leave hardware levels unchanged. The offscreen check decodes local system-defined events without installing a global tap or writing a hardware level.

With a real player, pin a source and change tracks. Check the compact card, pause/resume, unknown-duration streams and Reduce Motion. With BetterDisplay handling the keys, record initial OSD preferences, enable replacement, hold volume, mute and change brightness. Expect one updating indicator. Check restoration on disable and normal quit, including with dispatch already enabled.

## Optional read-only checks

Run each only for integrations you configured. They query actual devices and applications. The Orca check contacts the paired environments returned by your local CLI. The Drafta check looks for the specified text and reads one matching note. Output contains counts and host names, not messages or note text.

```sh
dist/Notch.app/Contents/MacOS/Notch --check-controls
dist/Notch.app/Contents/MacOS/Notch --check-access
dist/Notch.app/Contents/MacOS/Notch --check-orca
dist/Notch.app/Contents/MacOS/Notch --check-drafta "Your test note"
```

The access report checks already-running automation targets without prompting. Launch context affects privacy decisions, so verify the installed application's own status in Settings as well. To validate the optional Orca plugin without installing it, use `orca plugin validate Integrations/Orca --json` and `orca plugin test Integrations/Orca --json`.

## Opt-in end-to-end tests

The following tests are excluded from regular test runs. Each one uses the actual integration and must be enabled explicitly.

- **Browser.** With Playwright 1.66 and its Chromium browser installed, run `node Tests/Bridge/browser.cjs` after building the app. The script loads the unpacked extension into a disposable, muted, headless profile. It intercepts the YouTube page URL locally, supplies a generated media stream and uses the Swift bridge to pause, seek and resume. It does not test the live YouTube user interface.
- **IINA.** Run `Scripts/check-iina` with IINA installed. This packs the plugin, executes its unmodified script in JavaScriptCore with test host bindings, and exercises the installed libmpv with a temporary 48 kHz silent WAV file, a YUV video and null audio/video output. Verify the installed plugin inside IINA separately.
- **Agent helper.** After installing the helper, use `NOTCH_RUN_HOOK_CHECK=YES swift test -j 2 --filter LiveHookTests`. Add `NOTCH_HOOK_HOST` with a trusted SSH alias for the remote check. The test creates a synthetic question, replies only to its random session and verifies replay rejection.
- **Orca chat.** Use only a new disposable chat with an agent instructed to return `NOTCH_READY`, then echo the next message verbatim prefixed with `RECEIVED_`. Set `NOTCH_RUN_CHAT_CHECK=YES`, `NOTCH_CHAT_HOST` (local or a paired environment UUID), `NOTCH_CHAT_SESSION` (the new chat UUID), `NOTCH_CHAT_NONCE` (a fresh UUID) and `NOTCH_CHAT_READY` (the exact initial marker or previous verified echo). Run `swift test -j 2 --filter LiveChatTests`. This sends a real message and may use provider credit. Inspect the destination before any retry.

## Interactive checks

- On a separate display, test a passive event while typing, then open with Option-Command-N, paste a draft and dismiss with Escape. Repeat in a full-screen Space and after wake.
- Play two different sources. Pin one and change tracks in the other. Seek and pause should affect only the pinned source. Revoke automation and retry.
- Change volume and brightness, check the actual device and watch for a second overlay. Repeat with a fixed-level output, a disconnected monitor and no BetterDisplay.
- Transfer a folder, text and image to another app. Use the multi-item drag grip, Quick Look, Share and AirDrop. Clear the shelf and check that the originals remain.
- With disposable test chats on two hosts, send one message to each, inspect the original conversation and verify no cross-delivery. Disconnect the remote host, then test a rejected, already-resolved and expired permission.
- On test accounts, create an event, postpone a reminder and append a Drafta note. Test Apple Notes, Mail and missing permissions. Inspect the original applications for a single resulting change.
- On a clean machine, install the signed release candidate, confirm Gatekeeper and Safari extension validation, and test an update from a previous signed build.

## Connection preferences

With a disposable home, hide the menu bar icon and reopen the panel from the cutout. Restore the icon and check for duplicates. Repeat across a relaunch. Verify that Option-Command-N still opens the panel when available. Disconnect one Day source, relaunch and reconnect. The other source, selected calendars and lists, alert choices and event delivery rules should remain unchanged. Revoking system access must prevent loading without clearing the saved selection or prompting on launch.
