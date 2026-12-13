# Optional integrations

Enable only the features you use. The app does not install hooks, modify your SSH config or switch on system permissions.

## Music, displays and audio

Allow Automation for running Music or Spotify when enabling native playback. A player must be open to receive commands. The selected source gets a short playback card when a track starts. Click the artwork or title to open Now, or use its play/pause button directly. Only finite tracks with a known duration show a scrubber. Browser and IINA sources supply metadata without artwork.

### Standalone HUD

Open «Настройки → HUD · звук и яркость». Choose a style, position, transition, color, percentage visibility and duration. Click the preview to replay without changing hardware settings. Reduce Motion overrides animation preferences.

Enable volume/mute and built-in brightness independently. Grant Notch Accessibility access and press «Проверить». Only successfully handled system-defined keys are consumed. Hold Option and Shift together for fine control. Privacy mode and any delivery rule other than «Карточка» leave the keys with macOS. Disable competing keyboard handlers for the same keys. The display adapter dynamically loads the private DisplayServices framework for the built-in panel. If unavailable, macOS keeps brightness key handling.

### Optional BetterDisplay integration

1. In [BetterDisplay keyboard settings](https://betterdisplay.pro/guide/interface-reference/settings/keyboard/native-keyboard-control/), enable the brightness and audio listeners for keys and devices you want BetterDisplay to handle. Check that the listeners are active. Keys passed through to macOS retain the native HUD. Some outputs have fixed gain.
2. Enable notification-based integration under Application → Integration & AI in BetterDisplay. In Notch settings, open «HUD · звук и яркость → Дополнительно · BetterDisplay» and enable «Заменить HUD BetterDisplay». Keep «Звук и яркость» set to «Карточка» and privacy mode off.
3. Notch saves the basic overlay and dispatch preferences, enables dispatch, disables BetterDisplay’s basic overlay and verifies both values. Custom overlays stay untouched. Turning replacement off or quitting normally restores the saved settings. If BetterDisplay is unavailable, reconnect and retry. After a forced quit, reopen Notch and turn replacement off to restore. See the [integration protocol](https://betterdisplay.pro/guide/integration/third-party-apps/).
4. For manual setup, leave replacement off and enable OSD dispatch yourself. The separate receiving switch controls whether Notch shows those events. Hide duplicate overlays in BetterDisplay keyboard settings.

## Chrome and Safari

1. Install the built app. In Chrome, load the `Integrations/Web` directory as an unpacked extension in developer mode.
2. Run `Scripts/install-chrome-host EXTENSION_ID --app /Applications/Notch.app` with the ID displayed by Chrome. The script writes a launcher under the current user's Application Support/Notch and a Chrome native messaging manifest restricted to that extension ID. Re-run it after moving the app or changing the extension ID.
3. Enable the external media integration in Notch. Reload YouTube or YouTube Music. For another HTML5 video page, click the extension icon to connect the current tab. Grant access only to sites you trust.
4. Safari uses the embedded extension from the Xcode build. It requires a signed app and extension with the same registered application group. Enable Notch Media in Safari settings and grant site access. The ad-hoc developer build is not sufficient for a distribution test.

## IINA

Enable the external player integration in Notch to create its private media directory. Run `Scripts/package-iina` to build `dist/Notch.iinaplgz` using the plugin tool shipped with IINA. Open this archive with IINA and enable the plugin. IINA requires the file-system permission to exchange playback state. The extension and plugin share titles, artist, source host, playback position and a random player ID locally. A player receives commands addressed to its ID. Disable the extension/plugin to stop publishing metadata. The running bridge removes stale records after eight seconds. When disabled or quit, metadata may remain in that directory until the bridge runs again.

## Orca

Use the Agents tab to choose local or paired Orca environments. Notch calls the CLI in /Applications/Orca.app and periodically refreshes session summaries while enabled. Text replies target chat sessions on the selected machine. The CLI carries the message as a process argument. Do not paste secrets. After Orca admits the message, Notch checks the ticket on that same host. If the turn takes longer than seven seconds, use the status check button to look up that ticket without sending another message. If admission itself is uncertain, check the original chat before resending. A normal message cannot resolve a tool permission prompt.

### Optional local status events

The Orca plugin under `Integrations/Orca` shortens the refresh delay for terminal agents. It needs Orca 1.4.246 or later. Enable the local host in Notch, then review and validate the plugin with `orca plugin validate Integrations/Orca --json`. Install it through the usual Orca plugin flow only after reviewing the trusted-worker grant and `agent:read` capability.

On a terminal status transition the plugin atomically replaces an empty marker under Application Support/Notch/Orca. Notch coalesces changes and retrieves fresh session data using the CLI. No terminal text, credentials or decision is accepted from the marker. Remote chat sessions still use the paired CLI, and regular refresh remains available without a plugin.

## Explicit permission and question hooks

The optional helper requires Python 3.9+. From a checkout on each chosen host, run the user-scoped installer. It creates `~/.local/bin/notch-requests` and refuses to replace a different executable. It does not modify any agent or SSH configuration.

```sh
Scripts/install-agent-bridge
```

Merge the following into your existing hooks configuration, preserving other hooks and policies. Use the relevant command in Codex hooks.json or Claude Code settings.json. Check your client's current schema and trust the hook only after reviewing the helper.

```json
{
  "hooks": {
    "PermissionRequest": [{
      "hooks": [{
        "type": "command",
        "command": "\"$HOME/.local/bin/notch-requests\" codex --timeout 45",
        "timeout": 55
      }]
    }]
  }
}
```

Replace `codex` with `claude` for Claude Code. Enable the corresponding integration in Notch. For remote hooks enter a previously authenticated SSH alias such as `macmini`. Connections are non-interactive with strict host key checking. SSH and Orca pairing are independent. No inbound listening port is needed.

OpenCode 2.5 agents may also use the optional OpenCode toggle. The helper queries the current host's OpenCode CLI default location with `permission.request.list`. It rereads the request before sending a single-use decision to `session.permission.reply`. No permanent grants are issued. The CLI needs to be installed under ~/.opencode/bin or available on PATH. A separate OpenCode server or non-default location may have its own queue.

For an explicit multiple-choice or free-form question, pipe JSON containing `session_id`, `question`, optional `choices` and `detail` to `notch-requests question`. It prints a JSON object with an answer or nothing on timeout. This is a separate adapter, not an interception of arbitrary terminal menus.

The helper keeps pending tool inputs under `~/.local/state/notch-requests` with user-only permissions. The host account is a trust boundary. Processes running as the same user can access these files. No answer on timeout lets the harness continue its native decision flow. A response acknowledges delivery to the helper only. Confirm outcomes in the originating client. Remove the hook entries before uninstalling the helper.
