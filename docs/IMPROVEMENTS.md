# NotchHub improvements

Round 5 was written on 3 December 2026, after round 4 was finished. Rounds 4 and 3 follow it.
Each item gives the problem, where it is, the fix and a size: **S** under an hour, **M** a few hours, **L** a day or more.

# Round 5

## Still open
- **B1. Apple-issued signing certificate (needs you).** Also unblocks J4 (Focus) and N7 (weather).
- **B4. Sparkle updates:** skipped. **B5. Universal build:** needs full Xcode.
- **E2 and G5. Fallback counters:** both still 0 on 3 December. Delete the ⌘-drag fallback and the AppleScript path once they have stayed at 0 for two weeks.

## K. Found while building round 4

### K1. A running timer is lost when NotchHub quits (S): done 3 December
`NotchTimer` keeps `endsAt` in memory only, so a restart or crash drops it silently. Save `endsAt` and `duration` in UserDefaults; on launch, resume a timer that hasn't ended and announce one that ended while NotchHub was closed.

### K2. Split `LiveTabView.swift` (S): done 7 December
It now holds five cards and their helpers in about 470 lines. Move each card to its own file under `Modules/MediaSystem/Live/`, as the Apps tab already does with its site views.
Done: `Live/` holds `LiveTabView` (12 lines) and one file per card: Today (with the timer field), Now Playing (with the progress bar and `PlayerApp`), Clipboard and System.

### K3. A volume snapshot, and the timer's CPU cost (S): done 7 December
CI snapshots cover the timer but not the volume ears; add a state that sets `VolumeWatcher` directly. Then measure idle CPU with a timer running (the ear redraws once a second) against the 1% budget in the README.
Done: `VolumeWatcher.show(level:muted:)` drives a new `collapsed-volume` snapshot. Three-minute averages: 0.33% with the notch idle, 0.25% with a timer running, so the timer costs nothing measurable. Short bursts of up to 12% for a few seconds still show up in 5-second slices; the 60-second usage refresh (which lists Claude's transcript folders) and pointer movement are the likely causes, but the averages stay well under 1%.

### K4. VoiceOver pass over the Live tab (M)
The Today card, device rows and timer buttons have labels, but nobody has walked the tab with VoiceOver. Check the reading order, that the event's tap target is reachable, and that the timer announces time left on request.

## N. Features

### N1. Low battery ear (S): done 3 December
When a connected device drops to 15% or less, show its symbol in red in the closed notch's left ear for a few seconds once per device per charge. `SystemMonitor.devices` already has the numbers; the read only runs while the Live tab is open, so it needs a slow background read (every 15 minutes) too.
Done with `LowBatteryWatch`: the device's symbol on the left and its percentage on the right, for six seconds. It warns again once the device has been above 20%.

### N2. Join from the closed notch (M): done 3 December
One minute before an event with a meeting link, show a video icon in the closed notch; clicking it opens the link. Needs a background calendar refresh (the card only reads while visible) and the hover-versus-click handling from G3.
Done: the calendar now reads in the background (EventKit once a minute, a re-pick every 15 seconds). The icon stays until you join or ten minutes after the start, and hovering on it doesn't open the tray. It always takes the left ear, so it can't move under the pointer.

### N3. Today's agenda (S)
Clicking the event in the Today card opens Calendar. Instead, show the rest of today's timed events in a popover, each with its Join button, and keep "Open in Calendar" at the bottom.

### N4. Any timer length (S): done 3 December
Type a length in the Today card ("7", "1h30", "90s") as well as the four presets, and remember the last custom one as a fifth button.
Done as a **⋯** button that opens a length field, up to a day. A fifth button didn't fit the 178 pt card, so the last length is the field's placeholder instead and Return on an empty field reuses it.

### N5. Downloads in the notch (M)
Watch `~/Downloads` for `.download` (Safari) and `.crdownload` (Chrome) files; while one grows, show a progress ear, and when it finishes, put the file on the shelf for a minute so it can be dragged straight on.

### N6. Paste as plain text (S)
A clipboard row's right-click gets "Copy as Plain Text", which drops fonts and links from rich text, the way ⌥⇧⌘V does in some apps.

### N7. Weather (M, needs B1)
Today card: current temperature and the next rain. WeatherKit needs an App ID with the WeatherKit capability, so it waits for B1.

# Round 4

# Round 4

## F. Done in this round (2 December)

### F1. Now Playing shows every app that plays media (M)
Now Playing used to follow only Music and Spotify, through their own change notifications. Since macOS 15.4, MediaRemote gives now-playing info only to Apple's own processes, so YouTube, YouTube Music, browsers and video players never showed up.
**Fix:**
- A small Objective-C library, `Sources/NowPlayingBridge`, runs inside `/usr/bin/perl`. macOS still answers that process.
- The library writes one JSON line per change (app, title, artist, album, position, duration, artwork) and takes playback commands on stdin.
- `MediaRemoteStream` starts the library and restarts it if it crashes. After three quick failures it falls back to the Music and Spotify path. The library exits when the app quits, because its stdin closes.
- The Live card shows the source app's icon and name, a progress bar, and elapsed and total time.
- `bundle.sh` ships the library in `Contents/Frameworks` and signs it.

### F2. Swipe between pages (S)
A two-finger horizontal swipe over the open tray moves to the next or previous page, one page per swipe. Pages slide in the direction of the swipe.
- The first 6 pt of movement decide the axis, so vertical scrolling in lists is never taken over (`TabSwipe`).
- It follows the natural-scrolling setting.
- Clicking a tab and the digit keys use the same slide.

### F3. Pinned websites (S)
A **Sites** row in the Apps tab, between pinned apps and running ones. Clicking a site opens it in the default browser.
- **Pin:** click **+** (a link on the clipboard is filled in), or drag a link onto the card.
- **Right-click:** rename, reorder, copy the link, or unpin.
- **Icons:** each site's own icon is fetched once and cached; the name's first letter shows until it arrives.

### F4. Copy and paste in text fields (S)
NotchHub had no main menu. AppKit routes ⌘X, ⌘C, ⌘V, ⌘A and ⌘Z to text fields through the Edit menu, so none of them worked in the site and layout prompts, clipboard search or settings. The fix is a hidden Edit menu (`App/EditMenu.swift`).

## Still open from round 3
- **B1. Apple-issued signing certificate (needs you).** This is the only fix for keychain prompts after every rebuild, and it's needed before notarized releases.
- **B4. Sparkle updates:** skipped for now.
- **B5. Universal build:** needs full Xcode.
- **E2. ⌘-drag fallback:** being counted. Delete it after two weeks at 0.

## G. Media, next steps

### G1. Seek by clicking or dragging the progress bar (S) — done 3 December
The bridge can already send commands. Add a "seek <seconds>" command that calls `MRMediaRemoteSetElapsedTime`, and make `PlaybackProgress` (`LiveTabView.swift`) respond to clicks and drags.

### G2. Pick between several players (M) — done 3 December: a source menu when two or more apps have sessions; choosing one sends it play (`MRMediaRemoteSendCommandToApp`). Not yet tried with two real players
MediaRemote reports one "now playing" app. When a video and Spotify both have sessions, you can't reach the other one.
**Fix:** list clients with `MRMediaRemoteGetNowPlayingClients` in the bridge, and add a source menu next to the output menu.

### G3. Track controls from the closed notch (S) — done 3 December as a swipe over the notch (open or closed). A click on the closed notch can't work: hovering opens the tray first
While something plays, a swipe over the closed notch could skip to the next or previous track, and a click on the artwork could play or pause. `TabSwipe` already does the gesture work.

### G4. Check the bridge in CI (S) — done 3 December: `BridgeTests` runs the library under perl
If a macOS update stops perl from loading the library, Now Playing quietly falls back to Music and Spotify. Add a test that runs the library under perl and expects a JSON line within five seconds. The runner has nothing playing, so the line is `{"playing":false}`. Also log every time the app has to use the fallback.

### G5. Remove the AppleScript path once the bridge has held up (S) — counting started: `defaults read dev.notchhub.NotchHub mediaFallbacks`
`ScriptedPlayer` is now only a fallback. Count fallback uses, as E2 does for menu bar moves. If the count stays at 0 through the next macOS release, delete the notification observers and the launch-time AppleScript read. Keep only the Spotify artwork request.

### G6. Video picture-in-picture shortcut (M) — dropped 3 December: browsers start picture-in-picture only from a click inside the page (`requestPictureInPicture` needs a user gesture), so a button in the notch can't do it
For browser video, a button that asks the browser to enter picture-in-picture. Chrome and Safari expose this through AppleScript JavaScript, which needs a one-time permission. Do this only if people ask for it.

## H. The notch itself

### H1. Feedback at the ends and on each page change (S) — done 3 December
- Give a light haptic tap (`NSHapticFeedbackManager`) when a swipe turns the page.
- Add a small rubber-band movement when you swipe past the first or last page, so it doesn't feel ignored.

### H2. ← and → keys to change page (S) — done 3 December; the Menu Bar search keeps its arrows
`handleKey` (`NotchWindowController.swift`) already handles 1 to 4. Add the arrow keys when no text field has focus.

### H3. Close the tray with an upward swipe (S) — done 3 December over the top strip, where nothing scrolls; swipe down on the closed notch opens it
A two-finger swipe up over the tray, with the axis decided the same way, would close it. This is the counterpart to the hover that opens it.

### H4. Volume and brightness overlays in the notch (L) — volume done 3 December, without the catch: a CoreAudio listener on the default output's volume and mute shows a speaker and a level ring in the ears for 1.5 s. No event tap or permission needed. The system overlay stays (hiding it needs private calls); Settings → General can turn ours off. Brightness has no public API and is left out
A common notch-app feature: replace macOS's centre-screen volume and brightness overlay with a bar that grows out of the notch.
**Catch:** this needs the media keys through an event tap, which needs Input Monitoring permission. The system overlay can only be hidden with private calls.
**Recommendation:** do it only after B1, so the extra permission doesn't reset with every build.

## I. Reliability and performance

### I1. CPU and memory budget (S) — done 3 December: idle went from 6.6% to 0.4% CPU by moving looping animations to Core Animation; budget in the README
NotchHub runs two processes now (the app and the perl bridge). Measure them while idle and while playing (`top -l`), set a budget (for example under 1% CPU idle) and record it in the README. Then check the 30 fps waveform `TimelineView`: it should pause when the tray is closed.

### I2. Snapshot renders in CI (S) — done 3 December: every CI run uploads `notch-snapshots`, drawn through a real hosting view so scroll views and menus render
`SnapshotRender.swift` renders the notch with `ImageRenderer`, but only when asked. Run it in CI and upload the PNGs as an artifact, so every change to the layout can be seen in the pull request. Right now nobody checks the UI by eye before release.

### I3. Crash and hang reports (M) — done 3 December: MetricKit reports saved to Application Support (latest 30); Settings → General → Show in Finder
Subscribe to MetricKit (`MXMetricManager`) and save its diagnostics to `~/Library/Application Support/NotchHub/diagnostics`. Add a "Show diagnostics" button in Settings, so the reports can be attached to an issue without sending anything anywhere.

## J. Features

### J1. Next calendar event in the Live tab (M) — done 3 December in a new Today card: the next timed event (or the current one, until the next is 15 min away), with a Join button for Zoom, Meet, Teams and Webex links. Click the event to open it in Calendar. Access is asked only from the card or the setup checklist
Show the next event from EventKit, with its time and a join link when there is one, in the space under the system card. This needs calendar permission, so add a row to the setup checklist.

### J2. Device batteries (S) — done 3 December: connected Bluetooth devices from `system_profiler` (earbuds show the lower side) and Apple's mice, keyboards and trackpads from `ioreg`, read every 5 minutes while the System card is visible. The low-battery ear is in round 5 (N1)
Show the Mac's battery (already read by `SystemMonitor`), plus connected AirPods and other Bluetooth devices from the IOBluetooth battery properties. A low battery could also show as an ear on the closed notch.

### J3. Timer in the notch (S) — done 3 December: 5, 15, 25 or 50 minutes from the Today card, +5 and stop; the closed notch shows minutes left and a ring. At the end: the Glass sound and a notification
Start a timer from the Live tab and see it count down in the closed notch's right ear, with a notification when it ends. The ear system is already there for media and alerts.

### J4. Focus mode indicator (S) — blocked: `INFocusStatusCenter` needs the Communication Notifications entitlement, which needs an Apple-issued certificate (B1); the Focus files under `~/Library/DoNotDisturb` need Full Disk Access. Revisit after B1
When a Focus mode is on, show a small moon in the closed notch. Reading the active Focus needs the Intents framework's `INFocusStatusCenter`, which reports only whether a Focus is on, after permission.

# Round 3 (done)

## A. Bugs found in this review (fixed 2 December, with tests)

### A1. A pending keychain prompt freezes the whole AI tab (M)
`ClaudeLimitsClient.fetch` calls `SecItemCopyMatching`, which blocks until the prompt is answered (`Modules/AIUsage/ClaudeLimits.swift:115`). `AIUsageService.refresh` waits for every provider in one task group (`AIUsageService.swift:35`) and ignores new refreshes while one is running. So while the prompt is up, which after a rebuild can be hours, Codex and Antigravity stop updating too and the refresh button does nothing.
**Fix:** read the keychain on a dedicated thread with a timeout and treat "still waiting" as unavailable. Publish each provider's result as it arrives instead of waiting for all three.

### A2. Going offline briefly drops your real limits for five minutes (S)
A failed request is cached the same as a success (`ClaudeLimits.swift:109`): `last = (now, nil)`. On 1 December at 07:52 one offline request made the card show the estimate until the next check.
**Fix:** cache only successes. On failure, keep the last good answer for up to 30 minutes and mark it "as of 07:47". Retry sooner after a network error (one minute) than after a 4xx.

### A3. "resets in now" stays on screen with a stale percentage (S)
The countdown ticks every second (`UsageTabView.swift:91`), but the data only refreshes every 60 s. Once a window's reset time passes, the card shows "resets in now" next to the old percentage (seen in the 1 December screenshot at 22%).
**Fix:** when `resetsAt` is past, render the window as reset (0%, "Reset") and trigger a refresh for that provider.

### A4. Codex's 30-day window is labelled "720h" (S)
`CodexRateLimitParser` only names 10080 minutes ("Weekly"); everything else becomes hours (`CodexUsageProvider.swift:30`). A 43200-minute window reads "720h".
**Fix:** label by days from 1440 minutes up ("Daily", "Weekly", "Monthly", or "30d"), and add a test.

### A5. Antigravity's `ps` and `lsof` block a Swift concurrency thread every minute (S)
`Shell.run` waits synchronously for the process (`AntigravityUsageProvider.swift:60` and `:71`) inside an async fetch. That ties up one of the few cooperative threads for as long as `lsof` takes.
**Fix:** run the process with a `terminationHandler` and a continuation. Cache the server's pid and port while the pid is alive, so `ps` and `lsof` run only when Antigravity restarts.

### A6. Codex rereads whole rollout files every minute (S)
`String(contentsOf:)` loads up to five full rollout files each refresh (`CodexUsageProvider.swift:57`). Long sessions grow to many megabytes.
**Fix:** read only the last 64 KB, then go further back only if no `token_count` line is in it. Or reuse the byte-offset cache from `ClaudeUsageProvider`.

## B. Signing, release and GitHub

### B1. Apple-issued signing certificate (S, needs you)
With a self-signed certificate, the keychain prompt returns after every rebuild because the build has no team ID. A free Apple Development certificate (Xcode → Settings → Accounts) fixes that; `bundle.sh` picks it up automatically. A Developer ID ($99 a year) also lets `release.sh` notarize.

### B2. CI on GitHub Actions (S) — done
Add `.github/workflows/test.yml`: on every push and pull request, run `scripts/test.sh` and `swift build -c release` on `macos-15`. Note that macOS runners use private-repo minutes at 10× the Linux rate (about 200 macOS minutes of the free 2,000 a month), so run it on pull requests only, or only for paths under `Sources/` and `Tests/`.

### B3. Tagged releases (M) — done; signing and notarization wait on B1
A workflow that runs on a `v*` tag: build, sign, notarize (using repository secrets for the certificate and a notary API key), and attach the DMG to a GitHub Release. Read the version from the tag instead of `Info.plist`.

### B4. Automatic updates with Sparkle (M) — skipped for now (2 December)
Add Sparkle 2 as a Swift package. Sign the appcast with an EdDSA key, and host it on GitHub Releases or Pages. That needs the repository or the appcast to be public, or a token, so decide that first. Without it, every update means downloading a new DMG.

### B5. Universal build (S, needs full Xcode)
The release is arm64 only. `swift build --arch arm64 --arch x86_64` needs Xcode's build system. Only worth it if someone on an Intel Mac will use NotchHub.

### B6. Repository hygiene (S) — done: `main` ruleset, LICENSE, Dependabot for actions
Protect `main` (no force-push), add a LICENSE (or a clear "all rights reserved" line, since the repository is private), and turn on Dependabot alerts once Sparkle brings in a dependency.

## C. First run and settings (done 2 December)

### C1. Onboarding window (M)
On first launch NotchHub asks for nothing and features quietly stay off. Add a short checklist window: Accessibility, Screen Recording, Automation, the keychain, Claude Code alerts and Open at login. Each line gets a status and a button, and it updates live as permissions arrive (the app already checks `AXIsProcessTrusted` and `CGPreflightScreenCaptureAccess`).

### C2. Status line for limits (S)
Settings → Claude Code shows only the on/off switch. Show the last result there: "Checked 2 min ago", "Waiting for keychain access", "Signed out of Claude Code" or "Offline". The logging added on 1 December already knows each case.

### C3. Remove the agent hooks when NotchHub is deleted (S)
If the user deletes the app, Claude Code keeps calling a hook that no longer exists. Make the hook command exit silently when the binary is missing, or add Settings → "Uninstall NotchHub…", which removes the hooks, the login item and the socket directory, then moves the app to the Trash.

### C4. Settings as a SwiftUI `Settings` scene (S) — done differently: tabs in the existing window, frame remembered, ⌘, from the open tray. A real `Settings` scene needs the SwiftUI `App` lifecycle, which `main.swift`'s hook relay and `AppDelegate` don't use.
Replace the hand-built `NSWindow` (`AppDelegate.showSettings`) with SwiftUI's `Settings` scene. This gives tabs, ⌘, and window position memory, and moves General, Notch, Claude Code and Alerts into tabs.

## D. Features (done 2 December)

### D1. Notifications when a limit is close (S)
Post a notification at 80% and 95% of any window, once per window. The data is already there in `attentionItems`.

### D2. Usage history sparkline (M)
Keep the last 7 days of the percentages NotchHub has seen (a small JSON file in Application Support) and draw a sparkline under each ring. That shows whether you're on pace for the week.

### D3. Codex and Gemini alerts (M) — Codex done (Settings → Alerts); Antigravity has no hook to use
The alert system only covers Claude Code. Codex CLI has a `notify` command in `~/.codex/config.toml`. Point it at the same `--agent-hook` relay so a finished Codex turn shows a check too.

### D4. Menu bar profiles (M)
Save sets of placements, for example "Presenting", which tucks everything except the clock and battery. Switch between them from the tray or a shortcut. The moves are reliable now, so this is mostly storage and UI.

### D5. Shelf drop actions (M) — AirDrop was already there; added Compress and Copy Path
Files dropped on the shelf could go to AirDrop, be compressed, or be copied as a path. Use `NSSharingService` for AirDrop.

### D6. Clipboard ring search and pinning (S)
The clipboard ring keeps 20 items with no search. Add a search field and pinned items that survive a restart. Pinned text goes in Application Support; skip anything marked concealed, as the ring already does.

## E. Code health (done 2 December)

### E1. Split `MenuBarManager.swift` (M) — done as three files (state and hiding, `+Scanning`, `+Actions`) rather than three types
At 587 lines it holds scanning, capture, hiding, pressing and moving. Split it into `MenuBarScanner` (AX plus window matching plus capture), `MenuBarHider` (the two dividers) and `MenuBarMover` (routed moves plus the HID fallback), and keep `MenuBarManager` as the observable surface the views use.

### E2. Remove the HID fallback if routed moves hold up (S) — counting started: `defaults read dev.notchhub.NotchHub menuBarDragFallbacks`; delete after two weeks at 0
`tuck`, `keepVisible` and `bringWithinReach` (`MenuBarManager.swift:464` and `:484`) exist only for when a routed move fails. Log every fallback for a couple of weeks; if none happen, delete them, and the cursor never moves again.

### E3. Swift 6 language mode (M) — done; needed 7 fixes, one of them a compiler crash workaround
The package builds in Swift 5 mode, with `MainActor.assumeIsolated` in many callbacks. Switching to Swift 6 turns data races into compile errors. Fix one module at a time with `swiftLanguageModes` per target.

### E4. Tests for the parts that broke recently (S) — done; identity selection moved to `scripts/signing-identity.sh`
Add tests for: the limits cache keeping successes (A2), expired windows (A3), Codex labels (A4), and `bundle.sh` picking the right identity (a shell test with a fake `security` on `PATH`).
