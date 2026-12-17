# NotchHub

NotchHub turns the camera notch on a Mac into a tray. When the tray is closed, the notch looks like the hardware notch, with small indicators ("ears") on either side when something needs a glance. Hover over the notch, click it or press **⌃⌥Space**, and it grows into a panel with five pages:

| Page | What it holds |
|---|---|
| **AI** | How much of your Claude Code, Codex CLI and Antigravity limits you've used, with reset countdowns and a 7-day history, plus Claude Code and Codex sessions that are waiting for you or have finished. |
| **Menu Bar** | The menu bar items NotchHub hides, as a searchable grid you can click, rearrange and save as layouts. It works like Ice or Bartender. |
| **Apps** | Pinned and running apps, pinned websites, and a file shelf you can drop files onto. |
| **Live** | Now Playing for any app, clipboard history and a scratch note, a timer, and CPU, memory, network and battery readouts, including Bluetooth devices. |
| **Calendar** | Your next event with a Join button, and everything in the next seven days, from every calendar on the Mac, Google Calendar included. |

NotchHub is a native Swift and SwiftUI app for macOS 14 (Sonoma) and later. It has no Dock icon and runs in the background. Apart from three optional requests listed under [Privacy](#privacy-and-network-use), nothing leaves your Mac.

## Contents

- [Requirements](#requirements)
- [Install](#install)
- [First launch](#first-launch)
- [Using NotchHub](#using-notchhub)
  - [Opening and closing the tray](#opening-and-closing-the-tray)
  - [The closed notch](#the-closed-notch)
  - [AI page](#ai-page)
  - [Menu Bar page](#menu-bar-page)
  - [Apps page](#apps-page)
  - [Live page](#live-page)
  - [Calendar page](#calendar-page)
  - [Claude Code and Codex alerts](#claude-code-and-codex-alerts)
- [Keyboard and gestures](#keyboard-and-gestures)
- [Settings](#settings)
- [Permissions](#permissions)
- [Privacy and network use](#privacy-and-network-use)
- [Files NotchHub writes](#files-notchhub-writes)
- [Uninstall](#uninstall)
- [Troubleshooting](#troubleshooting)
- [Building and development](#building-and-development)
- [Known limits](#known-limits)
- [License](#license)

## Requirements

- **macOS 14 Sonoma or later.**
- **A Mac with a notch** for the intended look. On a Mac without one, NotchHub draws its notch at the top centre of the main display. Settings → Notch → Show on → **All displays** adds one to every display.
- **To build from source:** a Swift 6 toolchain. The Xcode Command Line Tools are enough (`xcode-select --install`); full Xcode isn't needed. The project uses Swift Package Manager in Swift 6 language mode.
- **Optional, for the features that use them:** Claude Code, Codex CLI, Antigravity, Music or Spotify, and a calendar in the Calendar app.

## Install

### Option A: Homebrew

```sh
brew tap ReVax-2007/notchhub
brew trust revax-2007/notchhub      # Homebrew 7 asks you to trust a tap once
brew install --cask notchhub
```

Update with `brew upgrade --cask notchhub`. The cask installs the release DMG and checks it against the checksum pinned in the [tap](https://github.com/ReVax-2007/homebrew-notchhub). The first launch still needs **Open Anyway**, as below.

### Option B: download a release

1. Download `NotchHub-<version>.dmg` from the latest release on the [Releases page](https://github.com/ReVax-2007/NotchHub/releases/latest).
2. Open the DMG and drag **NotchHub** onto the **Applications** shortcut.
3. Open NotchHub from Applications.

A release is notarized only when the repository has a Developer ID certificate set up (see [Releases](#releases)). Releases built without one, which so far is all of them, are ad-hoc signed, and macOS blocks their first launch. To allow it:

1. Try to open NotchHub once, and close the warning.
2. Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to the NotchHub message.
3. Confirm with your password or Touch ID.

You only need to do this once per downloaded version.

### Option C: build from source

```sh
git clone https://github.com/ReVax-2007/NotchHub.git
cd NotchHub
scripts/make-local-cert.sh   # optional, recommended: see below
scripts/bundle.sh            # builds, signs and installs ~/Applications/NotchHub.app
open ~/Applications/NotchHub.app
```

`bundle.sh` builds a release binary and wraps it in an app bundle at `build/NotchHub.app`, together with the Now Playing helper library, `Info.plist`, icon and entitlements. It signs the bundle with the hardened runtime and copies it to `~/Applications/NotchHub.app`. It has to be a real, signed bundle, because macOS ties Accessibility, Screen Recording, Automation, Calendar and keychain permissions to the app's signature.

To update later, pull and run `scripts/bundle.sh` again, then quit and reopen NotchHub. Settings and permissions carry over.

#### Signing, and why `make-local-cert.sh` helps

`bundle.sh` signs with the first of these it finds in your keychain:

1. **Developer ID Application:** for distributing to other Macs. With it, `NOTARY_PROFILE=<profile> scripts/release.sh` also notarizes and staples the DMG.
2. **Apple Development:** for running on your own Macs.
3. **NotchHub Local Signing:** a self-signed certificate that `scripts/make-local-cert.sh` creates in your login keychain, good on this Mac only. macOS asks for your password once while it's trusted for code signing.
4. **Otherwise ad-hoc**, with the signature's requirement pinned to the bundle identifier (`dev.notchhub.NotchHub`).

Privacy permissions survive rebuilds with any of the four. Rebuilds don't cause keychain prompts either: NotchHub reads Claude Code's sign-in through `/usr/bin/security`, which Claude Code itself uses and has already allowed, so the program asking is always the same Apple tool.

The tradeoff of ad-hoc signing: any app signed as `dev.notchhub.NotchHub` on this Mac would match the permissions you granted. A certificate removes that, which is why the local certificate is recommended.

Changing how NotchHub is signed (for example, creating the local certificate after using ad-hoc builds) makes macOS ask once more for each permission. To remove the local certificate: `security delete-identity -c "NotchHub Local Signing"`.

## First launch

### Quit other menu bar managers first

Quit **Ice**, **Hidden Bar** or **Bartender** before you start NotchHub, and take them out of your login items. Only one app can manage the hidden part of the menu bar. While Ice runs, its divider pushes NotchHub's off-screen.

### The Setup Checklist

The first time NotchHub opens, the **Setup Checklist** window appears. Each row shows a live status and a button. Every feature works on its own, so skip anything you don't use. Reopen the checklist later from Settings → General → **Setup Checklist…**.

| Row | What it's for | What the button does |
|---|---|---|
| **Accessibility** | Listing, opening and moving menu bar items, and closing the tray with Esc from any app. | Asks macOS, then opens Privacy & Security → Accessibility. Turn NotchHub on there. |
| **Screen Recording** | Real pictures of menu bar items in the grid. Without it, tiles show the app's icon. | Asks macOS, then opens Privacy & Security → Screen & System Audio Recording. |
| **Music and Spotify** | Reading the current track from these two apps, and sending play, pause and skip, when the system's Now Playing doesn't answer. | Asks for Automation access. If neither app has run yet, macOS asks the first time one plays. |
| **Calendar** | Your next seven days and meeting links on the Calendar page, and the Join icon on the closed notch. | Shows macOS's calendar prompt, or opens Privacy & Security → Calendars if you declined before. |
| **Google Calendar** | Your Google calendars, with Join for Google Meet. | Opens System Settings → Internet Accounts. Sign in to Google there, with Calendars on. Shows **Connected** once your Google calendars are on the Mac. |
| **Claude Code alerts** | A bell in the notch when Claude Code needs you, and a check when it finishes. | Installs NotchHub's hooks in `~/.claude/settings.json` (see [Claude Code alerts](#claude-code-alerts)). |
| **Open at login** | Starting NotchHub when you log in. | Registers NotchHub as a login item. |
| **Claude plan limits** | Your real Claude session and weekly limits. | Shows whether the last check worked. There's no keychain prompt (see [Where the numbers come from](#where-the-numbers-come-from)). |

Some permissions only take effect after NotchHub restarts. If a row stays unticked after you allow it, quit NotchHub from the tray's **⋯** menu and open it again.

## Using NotchHub

### Opening and closing the tray

**To open it:**

- Move the pointer up into the notch. It opens after a short pause (150 ms by default; change it in Settings → Notch → Hover delay).
- Click the notch.
- Swipe down with two fingers on the closed notch.
- Press **⌃⌥Space** from any app. NotchHub comes to the front and opens on the Menu Bar page with search ready. Type to filter, use the arrow keys to move the highlight, and press Return to open the highlighted item. Turn the shortcut off in Settings → General.
- Drag a file to the top edge of the screen, near the notch. The tray opens on the Apps page, so you can drop the file on the shelf.

Clicking the closed notch also picks a page: the AI page if Claude Code is waiting for you, the Calendar page if a meeting is about to start, the Live page if something is playing, a timer is running or a device's battery is low, and otherwise the page you used last.

**To close it:**

- Move the pointer away from the tray.
- Press **Esc**. This works from other apps too, once Accessibility is allowed.
- Swipe up with two fingers over the tray's top strip.
- If you opened it with ⌃⌥Space, press the shortcut again or click elsewhere. The app you were in gets focus back.

The tray doesn't take keyboard focus when it opens on hover, so typing keeps going to the app you're working in. Click inside the tray to type in it.

**Which display:** by default the notch appears on the built-in display, or on the main display while the lid is closed. Settings → Notch → Show on → **All displays** puts one on every display.

### The closed notch

While the tray is closed, NotchHub stays the size of the hardware notch. When something needs a glance, it grows two small ears, one on each side. Each ear shows the most important thing for its side, in this order:

| Left ear | Right ear | When |
|---|---|---|
| Green video icon | Minutes to go ("1m", then "now") | A meeting with a video link starts within a minute. It stays until you join, or until ten minutes after the start. **Click the icon to join.** Hovering over it doesn't open the tray. |
| Device icon, in red | Its charge, in red | A Bluetooth device dropped to 15% or less. Shown for six seconds, once per charge. |
| Speaker | Volume ring | You changed the volume or mute. Shown for 1.5 seconds. |
| Amber bell, pulsing | | Claude Code is waiting for you. A number shows how many sessions are. |
| Green check | | A Claude Code or Codex session finished. |
| Album art | Waveform | Something is playing. |
| Coloured dots | Usage ring | An AI limit is getting high, or an agent is working (its dot pulses). |
| Minutes left | Countdown ring | A timer is running. |

Two-finger swipes on the closed notch: left for the next track and right for the previous one, while something plays. Swipe down to open the tray.

### AI page

There's one card per tool: **Claude Code**, **Codex CLI** and **Antigravity**. A tool that isn't installed or has no data says so in its card. A **Running** badge means a session is active right now.

Each card shows up to two rings, then smaller bars for any further limit windows:

- **Rings:** the share of a limit window you've used. For Claude, the 5-hour session and the weekly window. Plans with per-model limits also get bars for each model's weekly window.
- **Colour:** green below 60%, amber from 60%, red from 85%.
- **Countdown:** the time until that window resets, updated every second.
- **Sparkline:** a 7-day history of the percentages NotchHub has seen, one point every ten minutes. A reset shows as a drop.

The **Sessions** card on the left lists sessions that are waiting for you (amber bell) or have finished (green check), with the project name and the last message. Click a session to switch to the terminal, editor or Claude app it runs in. **Clear** dismisses them all.

The **↻** button in the top right refreshes every tool now. NotchHub also refreshes once a minute on its own, and right after a limit window resets.

#### Where the numbers come from

- **Claude Code, real limits** (on by default): NotchHub reads Claude Code's sign-in from the `Claude Code-credentials` keychain item (or `Claude Code-credentials-<suffix>`, which Claude Code uses with a custom config folder, or the file `~/.claude/.credentials.json`) and calls `GET https://api.anthropic.com/api/oauth/usage`, at most every five minutes. The answer contains the 5-hour session window, the weekly window and any per-model weekly windows. NotchHub reads the item through `/usr/bin/security`, the tool Claude Code uses to write it, so the item already allows it and macOS shows no prompt, even after NotchHub is rebuilt or updated. NotchHub never refreshes the sign-in: if it has expired, the rings use the estimate below until Claude Code renews it. Settings → Claude Code shows when the last check ran, or why it failed (waiting for keychain access, signed out, offline, rate limited). Turn the toggle off there to keep everything local.
- **Claude Code, estimate:** used when real limits are off or unavailable. NotchHub reads the last 14 days of `~/.claude/projects/**/*.jsonl`, only the lines added since its last read, and counts input, output and cache-write tokens in 5-hour sessions and 7-day windows. Anthropic doesn't publish limits in tokens, so the session ring compares against your busiest recent session, unless you enter your own budgets in Settings → Claude Code.
- **Codex CLI:** the newest `rate_limits` snapshot in `~/.codex/sessions` and `~/.codex/archived_sessions`. These are the server's own percentages and reset times.
- **Antigravity:** its language server's `GetUserStatus` endpoint on `127.0.0.1`. NotchHub reads the port and CSRF token from the running process. This endpoint is undocumented and may change.

#### Limit notifications

At 80% and again at 95% of any real limit window (Claude's plan limits, Codex, Antigravity), NotchHub posts one notification. The next window starts over. macOS asks once to allow NotchHub's notifications. Estimates never notify. Turn this off in Settings → Alerts.

### Menu Bar page

NotchHub hides menu bar items you don't need to see, and shows them as a grid in the tray.

#### How hiding works

NotchHub adds two dividers to your menu bar:

- **`│`:** items to its left are hidden. While hiding, this divider stretches to 10,000 points wide and pushes them off the screen, so they only appear in the tray.
- **`┊`:** further left. Items left of it stay hidden even while the others are showing.

The grid groups items by where they are:

| Group | Where the items appear |
|---|---|
| **In the notch** | Only in the tray, until you show them. |
| **In the menu bar** | In the menu bar as usual. |
| **Always hidden** | Only in the tray, always. |

To show the "In the notch" items in the menu bar for a while, **click the `│` divider** in the menu bar, or click the **Hidden** / **Showing** switch at the top of the page. Settings → Notch can hide them again automatically after 10 seconds, 30 seconds or a minute.

Hover over a tile to see its full name. Items marked "behind the camera notch" are ones macOS has placed behind the camera because the menu bar ran out of room, so you can't see or click them in the menu bar itself.

#### Using the grid

- **Click a tile** to open that item's menu, without showing the rest. NotchHub shortens the divider just enough to slide that one item into view, clicks it with events sent to its window (so your pointer doesn't move), and stretches the divider again when the menu closes.
- **Right-click a tile** and choose **Keep in Menu Bar**, **Tuck into Notch** or **Always Hide** to move it between groups. While it moves, the page says "Moving… keep the mouse still".
- **Search** at the top filters by app and item name. With ⌃⌥Space it's focused straight away: arrow keys move the highlight, Return opens it.
- **Tuck *N* into notch** hides everything except Control Center and the clock.
- **Layouts** (the layers icon): **Save Current Layout…** saves where every item is, under a name such as "Presenting". Choose a layout later to move each item back to its saved group. Items installed after you saved it are left alone. **Delete** removes a saved layout.

Some system items, such as Control Center and the clock, can't be moved: their menu says "macOS keeps this item in the menu bar".

#### On macOS 27

macOS 27 draws the whole menu bar itself and folds items that don't fit behind its own arrow, next to the notch. NotchHub works with that:

- **Hiding** folds the "In the notch" items behind macOS's arrow. While hiding, the `│` divider stretches to about a third of the screen: too wide to fit right of the notch, so it and everything left of it fold away. **Showing** expands the arrow, so the items appear left of the notch. Clicking macOS's arrow yourself does the same.
- **Clicking a tile** expands the arrow, opens the item's menu, and folds the arrow again when the menu closes.
- **Moving** items is a real ⌘-drag: the pointer moves for a moment, so keep the mouse still. A drag that doesn't take is tried once more, slowly; the log (`log show --predicate 'subsystem == "dev.notchhub.NotchHub" AND category == "menubar"'`) records where the item, divider and arrow were for each drag.
- **Listing** items briefly expands the arrow, because macOS hides folded items from other apps until then.
- **Not available:** the Always Hidden group (macOS shows every folded item when the arrow is expanded) and real pictures of items (macOS 27 gives them no windows to capture, so tiles show app icons).

If the page can't list items, it says why. Most often it shows **Grant Accessibility Access**: click it and turn NotchHub on in System Settings.

### Apps page

- **Pinned:** apps you keep at hand. Right-click any app on the page and choose **Pin** or **Unpin**. Click an app to open it or switch to it.
- **Sites:** websites you visit often. Click one to open it in your default browser.
  - **Pin a site:** click **+** and type an address such as `github.com`. If there's a link on your clipboard, it's filled in for you. You can also drag a link from a browser's address bar, or from a page, onto the card.
  - **Manage a site:** right-click it for **Open**, **Copy Link**, **Rename…**, **Move Left**, **Move Right** and **Unpin**.
  - **Icons:** each site's icon is downloaded from that site once and kept on your Mac. Until it arrives, or if the site has none, the tile shows the first letter of its name.
- **Running:** the apps you have open. Click one to switch to it. **⌘-click** one, or right-click it and choose **Quit**, to quit it.
- **Shelf:** a holding place for files. Drop files on it, or drag them to the top of the screen while the tray is closed. Drag a file back out to use it anywhere. The shelf remembers its files across restarts, and still finds a file after you move it.
  - Right-click a file for **Open**, **Show in Finder**, **AirDrop**, **Compress** (makes a zip beside the file and adds it to the shelf), **Copy Path** and **Remove from Shelf**.
  - Buttons beside the shelf's title AirDrop every file, compress every file, or (**✕**) clear the shelf.

### Live page

#### Now Playing

Shows whatever macOS's own Now Playing shows: Music, Spotify, Apple TV, podcast apps, and YouTube or YouTube Music in a browser. You get the app, title, artist, artwork, position and controls.

- **Controls:** previous, play or pause, next.
- **Seek:** click or drag the progress bar.
- **Choose the app:** when two or more apps have something loaded (say, a paused video and Spotify), the app name becomes a menu. Choose one to play it.
- **Audio output:** the speaker or AirPods icon in the corner lists your outputs. Choose one to switch to it.
- **On the closed notch:** the album art and a waveform appear while something plays. The waveform follows the play state, not the sound itself.

Since macOS 15.4, only Apple's own processes may read Now Playing. NotchHub works around this with a small helper library, bundled in the app, that runs inside `/usr/bin/perl` and streams changes back. Nothing polls. If the helper can't run, Now Playing falls back to Music's and Spotify's own notifications, which need the Music and Spotify permission.

#### Clipboard and Notes

- **Clipboard:** the last 20 things you copied, text and images. Click one to copy it again, or use the search field to filter. Right-click an item to **Pin** it (pinned items stay at the top and survive restarts), **Unpin** it or **Remove** it. Items that password managers mark as concealed are never recorded.
- **Notes:** a scratch note for quick text. It's cleared when NotchHub quits.

Only pinned text and pinned file references are saved to disk. Everything else, including every image, stays in memory and is gone when NotchHub quits.

#### Timer

Click **5 min**, **15 min**, **25 min** or **50 min** to start a timer, or click **Other length…** and type any length up to a day:

| You type | Length |
|---|---|
| `10` | 10 minutes |
| `7.5` | 7 minutes 30 seconds |
| `1:30` | 1 minute 30 seconds |
| `1:02:00` | 1 hour 2 minutes |
| `90s`, `45 sec` | seconds |
| `5m`, `5 min` | minutes |
| `2h`, `1.5h`, `1h 30m`, `1h 30m 15s` | hours, or a mix |

Return starts it and Escape closes the field. An entry it can't read gets a red outline. The last length you typed is shown as a hint, and pressing Return in the empty field starts it again.

While a timer runs, the card shows the time left and when it ends; **+5 min** adds five minutes and **Stop** stops it. The closed notch shows the minutes left and a ring. When it ends, NotchHub plays a sound and posts a notification. A running timer carries on if NotchHub quits or the Mac restarts. If it ran out in the meantime, you get a notification saying when it ended.

#### System

- **CPU** and **Memory** with bars, and **network** download and upload speeds, updated every 1.5 seconds while the page is open.
- **Battery** on a MacBook: charge, power draw in watts and time left.
- **Devices:** the charge of connected Bluetooth devices, such as AirPods, headphones, and Apple's mice, keyboards and trackpads. The two lowest are shown. They're read every five minutes while the page is open, and every 15 minutes in the background for the low-battery warning on the closed notch.

### Calendar page

The Calendar page shows events from every calendar in macOS's Calendar app: iCloud, Google, Exchange, subscribed calendars and calendars on the Mac. Nothing appears until you click **Show Calendar** and allow access. Cancelled events and events you declined are left out.

- **Next:** your current event, or the next one once it's 15 minutes away, with its title, the calendar's colour, when it starts ("In 12 min", "At 14:30", "Tomorrow 09:00", "Friday 09:00") and its time. **Show in Calendar** opens it in the Calendar app.
- **Join:** an event with a Zoom, Google Meet, Microsoft Teams or Webex link (in its URL, location or notes) gets a **Join** button, here and on its agenda row. A minute before it starts, the closed notch offers it too (see [The closed notch](#the-closed-notch)).
- **Next 7 days:** every event from now until the end of the sixth day after today, grouped under **Today**, **Tomorrow** and then the weekday. All-day events come first in their day. An event that's under way shows **Now** in green. Click a row to open it in Calendar. Scroll for later days.
- **Google Calendar:** sign in to Google once in System Settings → Internet Accounts (the **Add Google Calendar…** link on this page, or the Setup Checklist, opens it) and leave **Calendars** on. macOS keeps your Google calendars in sync from then on, so NotchHub always has them, with no sign-in of its own. NotchHub never sees your Google password or token. The link disappears once a Google account is connected. A Google Workspace account whose name doesn't mention Google still works; the link just stays visible.

The page reads the calendar again once a minute, and straight away when a calendar changes.

### Claude Code and Codex alerts

#### Claude Code alerts

Settings → Alerts → **Alerts from Claude Code hooks → Install** (or the Setup Checklist row) adds four hooks to `~/.claude/settings.json`: `Notification`, `Stop`, `UserPromptSubmit` and `SessionEnd`. Your other hooks and settings are kept, and the previous file is saved as `settings.json.notchhub-backup`. **Remove** takes NotchHub's hooks out again.

What you'll see:

- An **amber bell** in the notch when Claude Code is waiting for you, such as for a permission or a question.
- A **green check** when a session finishes.
- A sound with each, unless you turn off **Play a sound**.

An alert clears when you send that session a new prompt, when the session ends, or when you open it from the tray. Switching to the app it runs in clears its green checks but keeps bells, since another tab in that app may still be waiting. Bells expire after 2 hours and checks after 30 minutes. Claude Code's "waiting for your input" reminder doesn't turn a finished session amber.

How it works: each hook runs NotchHub's own binary with `--agent-hook`. It reads the event from standard input, hands it to the running app and exits, without starting the app if it isn't running. The handover uses a socket in `~/Library/Application Support/NotchHub` that only your user can open, and the app accepts connections only from its own executable, so other apps can't read the events or fake an alert. If you move NotchHub, or a new version changes the hooks, they're rewritten at the next launch. If you delete NotchHub, the hooks check that it exists before running, so Claude Code keeps working quietly. Nothing leaves your Mac.

#### Codex alerts

Settings → Alerts → **Alerts when a Codex turn finishes → Install** sets Codex's `notify` command in `~/.codex/config.toml`, so a finished Codex turn shows a check in the notch, like Claude Code's.

Codex runs only one `notify` command. If you already have one (Codex's Computer Use sets one, for example), NotchHub keeps it inside its own and runs it afterwards with the same arguments. **Remove** puts it back exactly as it was. NotchHub refuses to edit a `notify` setting it can't parse safely, and saves a backup beside the file.

## Keyboard and gestures

| Key or gesture | Where | What it does |
|---|---|---|
| **⌃⌥Space** | Anywhere | Opens the tray on the Menu Bar page with search ready, or closes it. |
| **Esc** | Tray open | Closes the tray. From other apps too, once Accessibility is allowed. |
| **1**–**5** | Tray open | Jumps to AI, Menu Bar, Apps, Live or Calendar. Only after you click inside the tray or open it with ⌃⌥Space. |
| **←** **→** | Tray open | Previous or next page. In the Menu Bar search they move the highlight instead. |
| **↑** **↓**, **Return** | Menu Bar search | Move the highlight; open the highlighted item. |
| **⌘,** | Tray open | Opens Settings. |
| **⌘C**, **⌘V**, **⌘X**, **⌘A**, **⌘Z** | Text fields | Copy, paste, cut, select all, undo. |
| Two-finger swipe left or right | Open tray | Previous or next page. Each turn gives a light haptic tap, and the first and last pages bounce. Scrolling lists up and down still works. |
| Two-finger swipe left or right | On the notch, open or closed, while something plays | Next or previous track. |
| Two-finger swipe down | Closed notch | Opens the tray. |
| Two-finger swipe up | Top strip of the open tray | Closes the tray. |
| ⌘-click | A running app on the Apps page | Quits it. |
| Right-click | Tiles, sites, apps, shelf files, clipboard items | More actions. |

## Settings

Open Settings with **⌘,** while the tray is open, or from the **⋯** menu in the tray's top right. It has four tabs.

### General

| Setting | Default | What it does |
|---|---|---|
| Open at login | Off | Starts NotchHub when you log in (a login item in System Settings → General → Login Items). |
| Open the tray with ⌃⌥Space | On | The global shortcut. |
| Show volume changes in the notch | On | The speaker and level ears. macOS's own volume overlay appears either way. |
| Setup Checklist… | | Reopens the first-launch checklist. |
| Diagnostics: Show in Finder | | Opens the folder of crash and hang reports. macOS hands these to NotchHub at most once a day, and they stay on your Mac. Attach one to an issue if something went wrong. |
| Uninstall NotchHub… | | See [Uninstall](#uninstall). |
| Quit NotchHub | | Quits. Hidden menu bar items come back. |

### Notch

| Setting | Default | What it does |
|---|---|---|
| Show on | Built-in display | **Built-in display** (or the main display with the lid closed, or on a Mac without a notch), or **All displays**. |
| Hover delay | 150 ms | How long the pointer has to rest in the notch before the tray opens, from 0 to 600 ms. |
| After showing hidden items, hide them again | Never | **Never**, **After 10 seconds**, **After 30 seconds** or **After 1 minute**. |

### Claude Code

| Setting | Default | What it does |
|---|---|---|
| Read my plan's limits from Anthropic | On | Uses your real plan limits (see [Where the numbers come from](#where-the-numbers-come-from)). Off keeps everything local and uses the estimate. |
| Status | | When the last check ran, or why it failed. |
| 5-hour session budget (tokens) | 0 | For the estimate only. 0 compares against your busiest recent session. |
| Weekly budget (tokens) | 0 | For the estimate only. |

### Alerts

| Setting | Default | What it does |
|---|---|---|
| Alerts from Claude Code hooks: Install / Remove | Not installed | See [Claude Code alerts](#claude-code-alerts). |
| Play a sound | On | A sound with each Claude Code alert. |
| Alerts when a Codex turn finishes: Install / Remove | Not installed | See [Codex alerts](#codex-alerts). |
| Notify at 80% and 95% of a limit | On | See [Limit notifications](#limit-notifications). |

## Permissions

NotchHub asks for each permission only when you use the feature that needs it. Everything else works without the ones you skip.

| Permission | Used for | Without it |
|---|---|---|
| Accessibility | Listing, opening and moving menu bar items; Esc from other apps. | The Menu Bar page asks for access; Esc works only inside the tray. |
| Screen Recording | Pictures of menu bar items. | Tiles show app icons. |
| Automation: Music, Spotify | The current track at launch, artwork and controls, when the system's Now Playing doesn't answer. | Now Playing relies on the system alone. |
| Calendars (full access) | The next event, meeting links and the Join icon. | The Calendar page shows **Show Calendar**. |
| Notifications | Limit warnings and timer endings. | No banners; the notch still shows everything. |
| Keychain item `Claude Code-credentials` (or `Claude Code-credentials-<suffix>`), file `~/.claude/.credentials.json` | Reading Claude Code's sign-in to ask for your real limits. Read through `/usr/bin/security`, which Claude Code already allows, so normally there's no prompt. | Rings use the estimate. If a prompt for `security` appears and you click **Deny**, NotchHub stops asking until you turn the setting off and on again. |

## Privacy and network use

NotchHub makes only these network requests:

1. **Claude plan limits:** `api.anthropic.com/api/oauth/usage`, at most every five minutes, with Claude Code's existing sign-in. Turn it off in Settings → Claude Code.
2. **Pinned sites' icons:** one download per site, from that site, when you pin it.
3. **Spotify artwork:** when Spotify doesn't give the system any artwork, NotchHub asks Spotify for the image's address and downloads it once per track.

Everything else stays on your Mac: transcripts, usage history, calendar events, clipboard contents, shelf files and agent alerts. Antigravity's endpoint is on `127.0.0.1`, which is your own Mac.

NotchHub never refreshes, copies or stores Claude Code's sign-in token. It reads it from the keychain when it needs one, keeps it in memory only, and reads it again once it expires.

## Files NotchHub writes

| Location | Contents |
|---|---|
| `~/Library/Application Support/NotchHub/usage-history.json` | Usage percentages for the 7-day sparklines, one point every ten minutes. |
| `~/Library/Application Support/NotchHub/clipboard-pins.json` | Pinned clipboard text and file references. |
| `~/Library/Application Support/NotchHub/site-icons/` | Pinned sites' icons. |
| `~/Library/Application Support/NotchHub/diagnostics/` | Crash and hang reports from macOS (the latest 30). |
| `~/Library/Application Support/NotchHub/agent.sock` | The socket the hooks use, while NotchHub runs. |
| `~/Library/Preferences/dev.notchhub.NotchHub.plist` | Settings, pinned apps and sites, the shelf, saved layouts and a running timer. |
| `~/.claude/settings.json` | NotchHub's four hooks, only if you install Claude Code alerts. Backup: `settings.json.notchhub-backup`. |
| `~/.codex/config.toml` | NotchHub's `notify` command, only if you install Codex alerts. A backup is saved beside it. |

## Uninstall

### From the app

Settings → General → **Uninstall NotchHub…**, then confirm. It:

1. removes the Claude Code hooks, and the Codex `notify` command, putting back any command that was there before;
2. removes the login item;
3. deletes `~/Library/Application Support/NotchHub`;
4. deletes NotchHub's settings;
5. resets its privacy permissions (`tccutil reset All dev.notchhub.NotchHub`);
6. moves the app to the Trash and quits. Hidden menu bar items come back.

Builds from before 10 December 2026 read the keychain item directly, so its access list may still name NotchHub. That entry stays after uninstalling: remove it in Keychain Access (the item's **Access Control** tab) if you want to.

### By hand

If you already deleted the app, its hooks do nothing, so Claude Code keeps working. To remove everything else:

```sh
defaults delete dev.notchhub.NotchHub
rm -rf ~/Library/Application\ Support/NotchHub
tccutil reset All dev.notchhub.NotchHub
```

Then remove NotchHub's entries from the `hooks` section of `~/.claude/settings.json` (they run `NotchHub --agent-hook`) and its `notify` line from `~/.codex/config.toml`, and turn off its login item in System Settings → General → Login Items.

## Troubleshooting

**The notch doesn't appear.** Check that NotchHub is running: `pgrep -x NotchHub`. If it is, check Settings → Notch → Show on. With an external display and the lid open, the notch is on the built-in display unless you choose **All displays**.

**The Menu Bar page is empty or asks for access.** Allow Accessibility in System Settings → Privacy & Security → Accessibility. If NotchHub is already on there, turn it off and on again, then restart NotchHub. A rebuild with a different signature can leave a stale entry.

**Menu bar items don't hide, or the dividers vanish.** Quit Ice, Hidden Bar or Bartender. Only one app can manage the hidden items.

**Tiles show app icons instead of pictures.** Allow Screen Recording, then restart NotchHub.

**macOS keeps asking for keychain access.** Builds from 10 December 2026 on read Claude Code's sign-in through `/usr/bin/security` and shouldn't ask at all. If a prompt names **security**, Claude Code's item doesn't allow that tool yet: click **Always Allow** once. A prompt naming **NotchHub** means an older build is running: update it. A prompt naming **swiftpm-testing-helper** came from running the tests with older code, which no longer reads the keychain.

**The AI page shows estimates instead of real limits.** Settings → Claude Code → Status says why. Common causes: keychain access was denied (turn the setting off and on to be asked again), Claude Code is signed out, or its sign-in has expired (run Claude Code once to renew it).

**Now Playing stays empty.** Make sure something is playing in an app that shows in Control Center's Now Playing. If it's Music or Spotify and still nothing shows, allow Music and Spotify in the Setup Checklist, so the fallback works.

**Google Calendar events are missing.** Check System Settings → Internet Accounts → your Google account: **Calendars** must be on. In the Calendar app, make sure those calendars are ticked in the sidebar.

**No calendar events.** Allow Calendar access, from the Setup Checklist or **Show Calendar** on the Calendar page. NotchHub shows the next seven days, without cancelled events or ones you declined. In the Calendar app, check that the calendar is ticked in the sidebar.

**⌃⌥Space does nothing.** Check that the shortcut is on in Settings → General, and that no other app uses the same shortcut.

**Claude Code alerts don't appear.** Check that Settings → Alerts shows **Remove**, meaning the hooks are installed. Sessions that were already open before you installed them may not pick them up: start a new session.

**Something crashed or froze.** Settings → General → Diagnostics → **Show in Finder**. macOS may take up to a day to deliver a report.

**NotchHub uses more CPU than expected.** A short burst for about 15 seconds after launch is normal while it scans the menu bar. See [Resource budget](#resource-budget) for how to measure over a few minutes.

## Building and development

### Project layout

```
Package.swift                  SwiftPM manifest (Swift 6 language mode, macOS 14+)
Sources/NotchHub/
  App/                         app delegate, settings, setup checklist, global shortcut, diagnostics
  Core/NotchWindow/            the notch panel: geometry, hover and click handling, swipes, page model
  Modules/AIUsage/             Claude, Codex and Antigravity usage, limit alerts, Claude Code and Codex hooks
  Modules/MenuBarManager/      menu bar scanning, hiding, moving items, layouts, the Menu Bar page
  Modules/AppShelf/            pinned and running apps, pinned sites, the file shelf, the Apps page
  Modules/MediaSystem/         Now Playing, clipboard, calendar, timer, volume, system and device readings
  Modules/MediaSystem/Live/    the Live page, one file per card
  Modules/MediaSystem/Calendar/ the Calendar page
  UI/                          the notch view and shared components
Sources/NowPlayingBridge/      the Objective-C helper library loaded into /usr/bin/perl
Tests/NotchHubTests/           Swift Testing tests and the snapshot renderer
Resources/                     Info.plist, entitlements, app icon
scripts/                       build, test, release and signing scripts
docs/IMPROVEMENTS.md           the improvements backlog, by round
```

### Scripts

| Command | What it does |
|---|---|
| `scripts/bundle.sh` | Builds a release, signs it and installs `~/Applications/NotchHub.app`. |
| `scripts/test.sh` | Runs the unit tests. Works with only the Command Line Tools installed. Pass `--filter <name>` to run some of them. |
| `scripts/release.sh` | Builds `dist/NotchHub-<version>.dmg`. |
| `scripts/make-local-cert.sh` | Creates the "NotchHub Local Signing" certificate. |
| `scripts/signing-identity.sh` | Prints the identity `bundle.sh` will sign with. |

`bundle.sh` takes these environment variables:

| Variable | Default | Meaning |
|---|---|---|
| `CONFIG` | `release` | `debug` includes the debug hooks below. |
| `VERSION` | from `Resources/Info.plist` | The marketing version, such as `1.2.0`. |
| `SIGN_IDENTITY` | the first match (see [Signing](#signing-and-why-make-local-certsh-helps)) | A codesign identity name. |
| `INSTALL` | `1` | `0` builds without copying to `~/Applications`. |

The build number is the build time (`YYYYMMDDHHMM`). Every build uses the hardened runtime with two entitlements (`Resources/NotchHub.entitlements`): Apple Events, for Music and Spotify, and Calendars.

### Running the tests

```sh
scripts/test.sh                                   # all tests
scripts/test.sh --filter NotchTimer               # one suite
NOTCHHUB_SNAPSHOT_DIR=/tmp/snaps scripts/test.sh --filter SnapshotRender
```

The last command renders a PNG of each notch state (closed, alerts, playing, timer, volume, low battery, Join, each page, a sample week on the Calendar page, Settings, the Setup Checklist and the menu bar grid) into the folder you name, so you can check a layout change by eye. It only runs when `NOTCHHUB_SNAPSHOT_DIR` is set.

### Debug hooks

Debug builds (`CONFIG=debug scripts/bundle.sh`) listen for the `dev.notchhub.debug.menubar` distributed notification, so the tray and menu bar moves can be driven from a script. The notification's object is a string:

| Object | What it does |
|---|---|
| `"<bundle id>\|press"` | Opens that app's menu bar item. |
| `"<bundle id>\|left"`, `"\|right"`, `"\|always"` | Moves the item to In the notch, In the menu bar or Always hidden. Add `\|tray` to open the tray first. |
| `"x\|open"`, `"x\|hotkey"`, `"esc"` | Opens the tray on the Menu Bar page, acts as ⌃⌥Space, or closes it. |
| `"x\|key\|<key code>"` | Sends a key to the open tray. |
| `"x\|setup"`, `"x\|settings"` | Opens the Setup Checklist or Settings. |
| `"x\|divider"`, `"x\|show"`, `"x\|hide"` | Clicks the `│` divider, or shows or hides the hidden items. |
| `"x\|dump"`, `"x\|state"` | Writes every menu bar item, or the tray's state, to the system log (subsystem `dev.notchhub.NotchHub`, category `debug`). |
| `"x\|tuckall"` | Runs Tuck *N* into notch. |
| `"x\|dragdivider\|<x>"`, `"x\|dragdivider\|<x>\|slow"` | ⌘-drags NotchHub's divider to *x* (arrow expanded), to recreate another Mac's layout. |
| `"x\|ax\|<path>"`, `"x\|axpress\|<pid>\|<index>"` | Writes what Accessibility exposes about the menu bar (every app's status items and MenuBarAgent's children) to a file, or presses one of an app's items. For working out how a new macOS hosts status items. |

Post it from any small Swift or Objective-C script with `DistributedNotificationCenter`. Read the output with `log show --last 1m --predicate 'subsystem == "dev.notchhub.NotchHub"'`.

Release builds don't include this.

### Continuous integration

- **Test** (`.github/workflows/test.yml`) runs on pushes to `main` and on pull requests that change code, tests, scripts or resources. It runs the unit tests and a release build, and uploads the snapshot renders as the `notch-snapshots` artifact on the run's page. Docs-only changes skip it, since macOS runners use private-repository minutes 10 times faster.
- `main` can't be force-pushed or deleted.

### Releases

Push a tag such as `v0.3.0`. The **Release** workflow (`.github/workflows/release.yml`) builds `NotchHub-0.3.0.dmg` and publishes a GitHub Release with it.

It signs and notarizes when the repository has these secrets: `DEVELOPER_ID_P12` (the exported certificate, base64), `DEVELOPER_ID_P12_PASSWORD`, `NOTARY_KEY` (an App Store Connect API key's `.p8`), `NOTARY_KEY_ID` and `NOTARY_ISSUER`. Without them the DMG is ad-hoc signed, and people who download it have to use **Open Anyway** (see [Install](#option-b-download-a-release)).

To build and notarize a DMG on your own Mac instead:

```sh
xcrun notarytool store-credentials notchhub --apple-id <your Apple ID> --team-id <team ID>
NOTARY_PROFILE=notchhub scripts/release.sh
```

### Resource budget

The budget is under 1% CPU while the notch is closed. Measured on an M-series MacBook:

| State | CPU | Memory | Measured |
|---|---|---|---|
| Closed, an agent working (pulsing dot) | 0.4% | about 38 MB | 3 December 2026, over 30 seconds |
| Closed, nothing showing | 0.33% | | 7 December 2026, over 3 minutes |
| Closed, a timer running | 0.25% | | 7 December 2026, over 3 minutes |
| Now Playing helper (`perl`) | 0.0% | about 7 MB | 3 December 2026 |

Looping animations (the pulsing dot, the alert bell and the waveform) run in Core Animation (`LayerAnimations.swift`). Before that change, a single pulsing dot cost 6.6% CPU, because SwiftUI re-laid out the whole notch on every frame. Expect a short burst of work for about 15 seconds after launch, while the menu bar is scanned, and brief spikes when usage refreshes, once a minute. Measure over a few minutes, not seconds:

```sh
p=$(pgrep -x NotchHub); ps -o time= -p $p; sleep 180; ps -o time= -p $p
```

Subtract the first CPU time from the second and divide by 180 seconds: that's the average CPU use.

## Known limits

- **One menu bar manager at a time.** Ice, Hidden Bar and Bartender must be quit.
- **macOS 27's menu bar is undocumented.** NotchHub's support for it is based on how macOS 27.2 behaves and could change with an update.
- **Now Playing depends on a workaround.** It uses a helper inside `/usr/bin/perl`, because macOS 15.4 and later restrict Now Playing to Apple's processes. A future macOS could close this; NotchHub would then fall back to Music and Spotify only.
- **The waveform isn't the audio.** It shows that something plays, not the sound itself.
- **No brightness indicator.** macOS has no public way to read brightness changes.
- **Antigravity's numbers** come from an undocumented local endpoint that may change.
- **Claude's estimate is approximate.** Anthropic doesn't publish limits in tokens, so the estimate compares against your own history or your own budgets.
- **Not yet available:** a Focus mode indicator and weather. Both need an Apple Developer certificate. `docs/IMPROVEMENTS.md` lists what's planned.

## License

NotchHub is source-available, not open source. You may use it, study it and change it for yourself, free of charge, including at work. You may not sell it or distribute it, original or modified, in any form, including as a DMG, binary or package-manager cask: get it from this repository or its [Homebrew tap](https://github.com/ReVax-2007/homebrew-notchhub). Contributions are welcome as pull requests. See [`LICENSE`](LICENSE) for the full terms.

Copyright © 2026 Xavier Voet.
