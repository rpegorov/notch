# Notch

A quiet, native macOS control center for media, display and audio controls, file handoff and agent conversations.

The panel stays out of view until you call it or a short activity appears. Integrations are optional and run locally. Remote conversations use the hosts you explicitly connect in Orca.

**Development preview** · Apple silicon · macOS 26+ · Russian interface · Swift 6

[Download Notch for macOS](https://github.com/rpegorov/notch/releases/latest) · [Update feed](https://github.com/rpegorov/notch/releases/latest/download/appcast.xml)

Open the DMG and drag Notch to Applications. This preview uses Apple Development signing without Apple notarization. macOS may require first-launch approval. The app checks daily for signed Sparkle updates. You can change automatic checks and downloads in Settings. Replace an older ad-hoc copy manually once to join the update channel.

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

Click the display cutout or press **Option-Command-N** to open Hub. The menu bar icon opens a quick menu by default. Choose independent styles for the cutout, Hub and menu in **Настройки → Оформление**. Click the album cover to expand the mini player, drag the waveform to seek, or click the right indicator to toggle playback. The waveform is decorative and uses no audio capture. Press Escape to dismiss. Hide or restore the menu bar icon in Settings. The cutout and shortcut remain available. Calendar and reminder connections and alerts are saved independently, along with the selected calendars and lists. Drag an item toward the middle of the top edge to show the shelf. Hover-to-open is off by default.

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
| Inbox | In-memory cards, source filtering, snooze and delivery rules, mirrored system banners | Optional Accessibility access for visible system banners, enabled in Settings → Календарь и звук |

See [integration setup](Integrations/README.md), [validation and manual checks](Tests/README.md) and the [theme studio](Design/Studio.html) ([themes](Design/Studio.png), [music controls](Design/Music.png)) and [original design comparison](Design/Notch.html) (download and open locally).

## Boundaries and privacy

- Apple does not expose every other app's notifications through UserNotifications. Banner mirroring is best effort and depends on the accessible window hierarchy. The original macOS banner can still appear.
- HUD replacement is opt-in per key group and requires Accessibility. The event tap filters system-defined media events only. Volume and mute use Core Audio. Built-in brightness uses the private DisplayServices framework, which may change with macOS updates. Unsupported keys remain with macOS. BetterDisplay is optional.
- Normal Orca chat responses do not resolve native permission prompts. A remote hook requires its own SSH connection. Hook files and the local account are a trust boundary. Keep your private keys outside the repository.
- Inbox text is held in memory. Delivery rules, timer state, drafts, pinned shelf entries and local preferences persist. External media adapters write transient local state. Disabling an adapter in the panel does not uninstall the sender.
- No telemetry or Notch account. Album artwork can load from the player-provided URL. Paired agents, optional integrations and Sparkle use their respective connections.

## Distribution

Local builds produced by `Scripts/build-app` are ad hoc and have no active update feed. The release build signs the nested Sparkle components, Safari extension, app and DMG with the same Apple identity. Sparkle additionally signs the disk image and XML feed with the Notch Ed25519 key. Only the public key belongs in `Config/Updates.plist`.

1. Increment both versions in `project.yml` and write `Releases/<version>.md`. Commit the release changes and push them to main.
2. Use the original signing Mac with the matching Keychain identity and Sparkle account `org.rpegorov.notch`. The release script defaults to the single available Apple Development identity. For notarized distribution, specify a Developer ID Application identity in `SIGN_ID` and a stored notarytool profile in `NOTARY_PROFILE`. The IINA packaging utility is required for the plugin asset.
3. Run `swift test -j 2`, `Scripts/release --dry-run`, then `Scripts/check-app dist/release-<version>/Notch.app`. Inspect the archive in that release directory. A dirty checkout cannot be published.
4. Run `Scripts/release --publish` once. It verifies signatures, checksums and version ordering, creates a draft with the assets and makes it the latest GitHub release. If the connection drops, check the existing release before taking further action.
5. Run `Scripts/verify-publication` on the same Mac. It compares the public downloads to the prepared assets and runs Sparkle's information-only check against the public feed.
