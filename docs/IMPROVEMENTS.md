# NotchHub improvements

Round 3, reviewed 2 December 2026 against `main` at the first commit. Earlier rounds are done.
Each item gives the problem, where it is, the fix, and a size: **S** (under an hour), **M** (a few hours), **L** (a day or more).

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
