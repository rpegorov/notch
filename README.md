# Notch

A quiet, native macOS control center for media, display and audio controls, file handoff and agent conversations.

The panel stays out of view until you call it or a short activity appears. Integrations are optional and run locally. Remote conversations use the hosts you explicitly connect in Orca.

**Development preview** · Apple silicon · macOS 26+ · Russian interface · Swift 6

No notarized public binary is available. The local build has an ad-hoc signature. This source repository does not include signing keys or an update feed.

## Build

Install Xcode with the macOS 26 or newer SDK, Swift 6.2+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen). Xcode resolves Sparkle 2.10.1 on the first build.

```sh
git clone https://github.com/rpegorov/notch.git
cd notch
Scripts/build-app
Scripts/check-app
open dist/Notch.app
```

The check script uses Python 3.9 or later. Run `Scripts/package-dmg` for a local disk image. SwiftPM supports `swift test -j 2` and standalone development. Use the Xcode build for the app's permission descriptions, Safari extension and update framework.

Click the display cutout or the menu bar icon, or press **Option-Command-N**. Press Escape to dismiss. Drag an item toward the middle of the top edge to show the shelf. Hover-to-open is off by default.

## Features

| Area | What it does | Dependency |
| --- | --- | --- |
| Now | Switch and pin players, play, pause, seek and skip | Music or Spotify with Automation, or optional browser and IINA adapters |
| Controls | Change output, input, volume, mute and per-display brightness | Core Audio, DisplayServices for built-in brightness, optional BetterDisplay for other displays |
| Shelf | Drag files, folders, links, images and text between apps, pin, preview, share or AirDrop | Local filesystem and system sharing services |
| Agents | Read session summaries and send a chat response on the selected Mac | Orca and optionally a paired host |
| Decisions | View a concrete request and return a single decision or a text answer | Opt-in per-host helper for Codex, Claude Code, OpenCode or explicit questions |
| Day | Calendar, reminders, meeting links, Pomodoro, timers and stopwatch | EventKit permissions for calendar and reminder data |
| Capture | Recover a draft, search, create or append notes, inspect recent unread mail | Drafta MCP, or Apple Notes and Mail with Automation |
| Inbox | In-memory cards, source filtering, snooze and delivery rules | Optional Accessibility access for visible system banners |

See [integration setup](Integrations/README.md), [validation and manual checks](Tests/README.md) and the [interactive design comparison](Design/Notch.html) (download and open locally).

## Boundaries and privacy

- Apple does not expose every other app's notifications through UserNotifications. Banner mirroring is best effort and depends on the accessible window hierarchy. The original macOS banner can still appear.
- HUD replacement is opt-in per key group and requires Accessibility. The event tap filters system-defined media events only. Volume and mute use Core Audio. Built-in brightness uses the private DisplayServices framework, which may change with macOS updates. Unsupported keys remain with macOS. BetterDisplay is optional.
- Normal Orca chat responses do not resolve native permission prompts. A remote hook requires its own SSH connection. Hook files and the local account are a trust boundary. Keep your private keys outside the repository.
- Inbox text is held in memory. Delivery rules, timer state, drafts, pinned shelf entries and local preferences persist. External media adapters write transient local state. Disabling an adapter in the panel does not uninstall the sender.
- No telemetry or Notch account. Album artwork can load from the player-provided URL. Paired agents, optional integrations and Sparkle use their respective connections.

## Distribution

`Scripts/release` requires a Developer ID Application identity, a registered app group for the Safari target, matching signing configuration, a notarytool keychain profile, an HTTPS appcast URL and an EdDSA public key. The release machine must provide `SIGN_ID`, `TEAM_ID`, `NOTARY_PROFILE`, `NOTCH_FEED_URL` and `NOTCH_UPDATE_KEY`. The script signs, submits and staples the app and disk image. Appcast signing and hosting are separate release operations. No updater starts without valid configuration.
