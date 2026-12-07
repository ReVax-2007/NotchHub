# NotchHub

A notch tray for macOS 14+: hidden menu bar items (Ice-style), AI quota tracking for Claude Code, Codex CLI and Antigravity, an app and website launcher with a file shelf, and media, clipboard and system readouts.

## Build and run

```sh
scripts/bundle.sh          # release build, signed, installed to ~/Applications/NotchHub.app
open ~/Applications/NotchHub.app
scripts/test.sh            # unit tests (works with Command Line Tools only)
scripts/release.sh         # dist/NotchHub-<version>.dmg
```

`bundle.sh` takes `CONFIG=debug`, `VERSION=1.2.0`, `SIGN_IDENTITY=…` and `INSTALL=0`. The build number is the build time.

## Signing

Every build uses the hardened runtime, with two entitlements (`Resources/NotchHub.entitlements`): Apple Events, for Now Playing, and Calendars, for the Today card. `bundle.sh` signs with the first of these it finds in your keychain:

1. **Developer ID Application**: for distribution. With it, `NOTARY_PROFILE=<profile> scripts/release.sh` also notarizes and staples the DMG, so it opens on any Mac without a warning. Create the profile once with `xcrun notarytool store-credentials`.
2. **Apple Development**: for running on your own Macs.
3. **NotchHub Local Signing**: a self-signed certificate that `scripts/make-local-cert.sh` creates, for this Mac only. Privacy permissions survive rebuilds and are tied to this certificate.
4. Otherwise ad-hoc, with the requirement pinned to the bundle identifier so privacy permissions survive rebuilds.

The keychain tracks apps without an Apple team ID (3 and 4) by their exact build, so after each rebuild macOS asks again before NotchHub can read Claude Code's sign-in. Only an Apple-issued certificate (1 or 2) stops that. Installed release builds aren't affected: the prompt comes once per build, not per launch.

Changing how NotchHub is signed makes macOS ask once more for each permission and for keychain access.

## GitHub

- **Test** (`.github/workflows/test.yml`) runs the unit tests and a release build on pushes to `main` and on pull requests that change code. Docs-only changes skip it, since macOS runners use private-repo minutes 10x faster.
- **Release** (`.github/workflows/release.yml`): push a tag such as `v0.2.0` and it builds `NotchHub-0.2.0.dmg` and publishes a GitHub Release with it. It signs and notarizes when the repository has these secrets: `DEVELOPER_ID_P12` (base64 of the exported certificate), `DEVELOPER_ID_P12_PASSWORD`, `NOTARY_KEY` (an App Store Connect API key's .p8), `NOTARY_KEY_ID` and `NOTARY_ISSUER`. Without them the DMG is ad-hoc signed.
- `main` can't be force-pushed or deleted.

## Opening the tray

- Push the pointer up into the notch, or click it.
- Press **⌃⌥Space** from anywhere. NotchHub comes to the front and the tray opens on the Menu Bar tab with search ready. Type to filter, use the arrow keys to move the highlight, and press Return to open the highlighted item. The tray stays open until you press Esc, press the shortcut again or click elsewhere, and then the app you were in gets focus back. Turn the shortcut off in Settings.
- The notch appears on the built-in display (or the main display with the lid closed). Settings → Notch → Show on → All displays puts one on every display.
- Settings → General → **Open at login** registers NotchHub as a login item.

## Setup and Settings

On first launch the **Setup Checklist** opens: Accessibility, Screen Recording, Music and Spotify, Claude Code alerts, Open at login and Claude plan limits, each with a live status and a button. Reopen it from Settings → General.

Settings has four tabs: General, Notch, Claude Code and Alerts. With the tray open, ⌘, opens it. Settings → Claude Code shows the last limits check: when it ran, or why it failed (waiting for keychain access, signed out, offline, rate limited).

**Uninstall NotchHub…** (Settings → General) removes the Claude Code hooks, the login item, NotchHub's settings and privacy permissions and its Application Support folder, then moves the app to the Trash. The hooks also check that NotchHub still exists before running, so deleting the app by hand leaves Claude Code working quietly.

## Permissions

| Permission | Used for |
|---|---|
| Accessibility | listing menu bar items, opening them, moving them across the divider, global Esc |
| Screen Recording | real images of menu bar items (falls back to app icons) |
| Automation (Music, Spotify) | the current track at launch, artwork and playback controls |
| Calendars | the next event and its meeting link in the Today card, and the Join icon on the closed notch; asked only when you click Show Calendar |

An ad-hoc build pins its requirement to the bundle identifier, so permissions survive rebuilds. The tradeoff: anything signed as `dev.notchhub.NotchHub` on this Mac would match those grants. A certificate (see Signing) removes that.

**Quit Ice (or Hidden Bar, Bartender) first.** Only one app can manage the hidden section. While Ice runs, its divider pushes NotchHub's divider off-screen.

## Menu bar hiding

NotchHub adds two status items. Items left of the `│` divider form the hidden section. While hiding, the divider grows to 10,000pt and pushes them off-screen, so they only appear in the tray. Further left, the `┊` divider always stays stretched. Items left of it form the always-hidden section, which stays out of the menu bar even when you switch the hidden section to Showing.

- **Click the `│` divider** in the menu bar to show or hide the hidden section, as in Ice. Settings can hide it again automatically after 10 seconds, 30 seconds or a minute.
- **Tuck all into notch** puts the divider next to Control Center, which hides everything except Control Center and the clock.
- **Clicking a tile** opens that item's menu without un-hiding the rest. Clicking another tile while a menu is open closes it first. The divider shortens just enough to slide that one item to a spot left of the camera, where macOS draws nothing. Then, like Ice, NotchHub clicks it with events addressed to its window, via Control Center, so the cursor doesn't move. The divider stretches again once the menu closes. Accessibility's press is the fallback.
- **Right-click → Keep in Menu Bar / Tuck into Notch / Always Hide** moves one item across the divider. Like Ice, NotchHub sends the ⌘ mouse-down and mouse-up to the item's window rather than to a screen position. That works on items macOS isn't drawing, and the cursor doesn't move. If that fails, it falls back to a real ⌘-drag.

Limits:

- Ice, Hidden Bar and Bartender must be quit, because only one app can own the hidden section.

Debug builds (`CONFIG=debug scripts/bundle.sh`) listen for the `dev.notchhub.debug.menubar` distributed notification, with `"<bundle id>|<press, left, right or always>"`, `"x|<dump, open, hotkey, show, hide or state>"` or `"esc"`, so moves can be tested from a script. Release builds don't include this hook.

## Limit notifications and history

At 80% and again at 95% of any real limit window (Claude's plan limits, Codex, Antigravity), NotchHub posts one notification; the next window starts over. macOS asks once to allow notifications. Turn it off in Settings → Alerts. Estimates never notify.

Each ring has a 7-day sparkline of the percentages NotchHub has seen, one point every ten minutes, saved in `~/Library/Application Support/NotchHub/usage-history.json`. A reset shows as a drop.

## Codex alerts

Settings → Alerts → Install sets Codex's `notify` command in `~/.codex/config.toml`, so a finished Codex turn shows a check in the notch like Claude Code's. Codex runs only one notify command, so an existing one (Codex Computer Use sets one) is kept inside NotchHub's and still runs after it with the same arguments; Remove puts it back exactly. NotchHub refuses to edit a `notify` setting it can't parse safely, and saves a backup beside the file.

## Menu bar layouts

The layers icon in the Menu Bar tab saves the current arrangement under a name ("Presenting") and switches back to it later: each item moves to the section it was in. Items installed since are left alone.

## Pinned sites, shelf and clipboard

The Apps tab has a **Sites** row for websites you visit often. Click a site to open it in your default browser.
- **Pin a site:** click **+** and type an address like `github.com`. A link already on the clipboard is filled in for you. You can also drag a link from a browser's address bar or a page onto the card.
- **Manage a site:** right-click it to copy the link, rename it, move it, or unpin it.
- **Icons:** each site's icon is downloaded from that site once and kept in `~/Library/Application Support/NotchHub/site-icons`. Until it arrives, or if the site has none, the tile shows the name's first letter.

Shelf files have AirDrop, Compress (a zip beside the file, added to the shelf) and Copy Path, on each file and for the whole shelf. The clipboard list has a search field, and Pin keeps an item at the top across restarts. Only pinned text and file references are written to disk (`clipboard-pins.json`); images and everything else stay in memory.

## Today, timer and volume

The Live tab's **Today** card shows your next calendar event: the one in progress, or the next one once it's 15 minutes away. Zoom, Meet, Teams and Webex links get a **Join** button; click the event to open it in Calendar. All-day, cancelled and declined events are skipped, and events never leave the Mac.

A minute before a meeting with one of those links, the closed notch shows a green video icon and the minutes to go. Click the icon to join; the pointer resting on it doesn't open the tray. It stays until you join or until ten minutes after the start.

Under it, start a 5, 15, 25 or 50-minute timer, or click **⋯** and type any length up to a day: `10` (minutes), `1:30`, `90s`, `1h 30m`. The last length you typed is offered again; press Return on the empty field to reuse it. While a timer runs, the closed notch shows the minutes left and a ring; **+** adds five minutes. At the end NotchHub plays a sound and posts a notification. A running timer carries on if NotchHub quits or the Mac restarts; if it ran out meanwhile, you get a notification saying when.

The System card lists connected Bluetooth devices' charge (AirPods, headphones, Apple's mice, keyboards and trackpads), read every five minutes while it's on screen. In the background they're read every 15 minutes: when one drops to 15% or less, the closed notch shows it in red for a few seconds, once per charge.

When the volume or mute changes, the closed notch shows a speaker and the level for a moment. macOS's own volume overlay still appears; Settings → General turns NotchHub's off.

## Claude Code alerts

Settings → Agent alerts → **Install** adds four hooks (`Notification`, `Stop`, `UserPromptSubmit`, `SessionEnd`) to `~/.claude/settings.json`. Your other hooks and settings are kept, and the previous file is saved as `settings.json.notchhub-backup`. **Remove** takes NotchHub's hooks out again.

Each hook runs NotchHub's own binary with `--agent-hook`. It reads the event from standard input, hands it to the running app and exits without starting the app. The handover uses a socket in `~/Library/Application Support/NotchHub` that only your user can open, and the app accepts it only from its own executable, so other apps can't read the events or fake an alert. If NotchHub moves or the hook list changes, the hooks are rewritten at the next launch. The notch then shows an amber bell when Claude Code is waiting for you, or a green check when it has finished. An alert clears when you send that session a new prompt, when the session ends, or when you open it from the tray. Switching to the app it runs in clears its green checks but keeps bells, since another tab may still be waiting. Bells expire after 2 hours and checks after 30 minutes. Claude Code's "waiting for your input" reminder doesn't turn a finished session amber. Click the notch for the Sessions card. Click a session to switch to the terminal, editor or Claude app it runs in. Switching to that app yourself also clears its alerts. Nothing leaves the machine.

## Where usage data comes from

- **Claude Code**: your plan's real limits, read the way Codenotch reads them. NotchHub takes Claude Code's sign-in from the `Claude Code-credentials` keychain item and calls `GET https://api.anthropic.com/api/oauth/usage`, at most every five minutes. The answer gives the 5-hour session and weekly windows, plus per-model weekly windows where the plan has them. macOS asks once for keychain access. NotchHub never refreshes the token: if it has expired, the rings use the estimate until Claude Code renews it. Turn this off in Settings to keep everything local.
- **Claude Code estimate**, used when the limits are off or unavailable: `~/.claude/projects/**/*.jsonl`, the last 14 days of it. Each poll reads only the lines added since the last one. Counts input, output and cache-write tokens in 5-hour sessions and 7-day windows. Claude publishes no token limits, so the session ring compares against your busiest recent session unless you set budgets in Settings.
- **Codex CLI**: the newest `rate_limits` snapshot in `~/.codex/sessions` and `~/.codex/archived_sessions`. These are the server's own percentages and reset times.
- **Antigravity**: its language server's `GetUserStatus` on 127.0.0.1. The port and CSRF token are read from the running process. This endpoint is undocumented and may change.

## Resource budget

Measured on an M-series MacBook: the first row on 3 December 2026 over 30 seconds, the others on 7 December over 3 minutes:

| | CPU | Memory |
|---|---|---|
| NotchHub, closed, an agent working (pulsing dot) | 0.4% | about 38 MB |
| NotchHub, closed, nothing showing | 0.33% | |
| NotchHub, closed, a timer running | 0.25% | |
| Now Playing bridge (`perl`) | 0.0% | about 7 MB |

The budget is under 1% CPU while the notch is closed. Looping animations (the pulsing dot, the alert bell and the waveform) run in Core Animation (`LayerAnimations.swift`). Before that change, a single pulsing dot cost 6.6% CPU, because SwiftUI re-laid out the whole notch on every frame. Expect a short burst of work for about 15 seconds after launch, while the menu bar is scanned, and brief spikes when usage refreshes (once a minute). Measure over a few minutes, not seconds.

To measure again:

```sh
p=$(pgrep -x NotchHub); a=$(ps -o time= -p $p); sleep 30; ps -o time= -p $p
```

Take the second time minus the first, divide by 30 seconds, and that's the average CPU.

## Known limits

- Now Playing shows whatever the system's Now Playing shows: Music, Spotify, YouTube and YouTube Music in a browser, podcasts and video players. It includes the source app, artwork, position and controls.
  - Since macOS 15.4, only Apple's own processes can read this, so a small library bundled with the app (`NowPlayingBridge`) runs inside `/usr/bin/perl` and streams changes back. Nothing polls.
  - If the library can't run, Now Playing falls back to Music and Spotify's own notifications.
  - While something plays, the closed notch shows the artwork and a waveform. The waveform follows the play state, not the audio signal.
- When Spotify publishes no artwork to the system, NotchHub asks Spotify for it, which gives a web address, and downloads the picture once per track. Apart from the Claude limits request and pinned sites' icons, this is the app's only network request.
- Clipboard history skips items marked concealed (password managers), and the scratchpad is cleared when the app quits.
- Swipe left or right with two fingers over the open tray, or press ← and →, to change page. Each page turn gives a light haptic tap, and the first and last pages bounce. Vertical scrolling in lists is unaffected, and in the Menu Bar search the arrow keys still move the highlight.
- Click or drag the Now Playing progress bar to jump within a track.
- When two or more apps have a media session (a paused video and Spotify, say), the card's app name becomes a menu: choose one to play it.
- Swipe over the notch itself, open or closed, while something plays: left for the next track, right for the previous one.
- Swipe up over the open tray's top strip to close it, and swipe down on the closed notch to open it.
- Digit keys 1–4 switch tabs only after you click inside the tray or open it with the shortcut. The tray doesn't take keyboard focus on hover, so your editor keeps it.
