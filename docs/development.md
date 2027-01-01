# Development

## Build

```bash
scripts/build.sh           # self-test, then build/calmtile.app
scripts/build.sh install   # additionally copy to ~/Applications
CALMTILE_STRICT=1 scripts/build.sh   # warnings are errors, as in CI
```

Plain `swiftc` from the Xcode Command Line Tools; no Xcode project, no dependencies. The build targets macOS
14 whatever the build machine runs. The two SwiftPM
targets in `Package.swift` are compiled as one module. The app is signed with the first "Developer ID
Application" or else "Apple Development" identity that Apple has not revoked (`CALMTILE_SIGN_ID` overrides), because
macOS keeps the Accessibility grant across rebuilds only for a stable signature; without one it falls back to an ad-hoc signature and the grant has to be given
again after each build.

## Structure

- `Sources/CalmCore` – dwindle tree (`DwindleTree.swift`), workspaces, focus and layout decisions
  (`Engine.swift`), the arrangement as it is written to a file and the minimum sizes per app (`SavedLayout.swift`), fuzzy
  matching and the result order for the launcher (`Fuzzy.swift`), application names
  in the user's language read from the app's bundle (`AppNames.swift`), themes, the Spotlight category list,
  whether the bar and the menu bar show while mirrored (`BarVisibility.swift`), which menu bar preferences to
  write and what the backup holds (`MenuBarSettings.swift`), which workspace a full-screen app's Space belongs
  to (`FullscreenSpaces.swift`), processor and memory figures from the kernel's counters and when they warn
  (`SystemLoad.swift`). No AppKit.
- `Sources/calmcore-selftest` – the checks `scripts/build.sh` runs before every build (layout, workspaces,
  focus, scratchpad, minimum sizes, monitors, launcher matching, translated application names, the bar while mirrored, the menu bar preferences step by step, full-screen Spaces, the system figures).
- `assets` – the logo and the app icon, both written by `swift scripts/make-icon.swift` from one list of
  tiles; run it from the top of the repository after changing them. `scripts/build.sh` copies the icon into
  the app.
- `Sources/calmtile` – the app: `Windows.swift` (Accessibility: the listing with its per-app memory of
  the last answers, timeouts and back-off, window frames from the window server), `Hotkeys.swift` (event tap on its own
  thread), `Controller.swift` (the loop that reconciles windows, applies the plan, handles actions, menu bar,
  mouse; the window listing of each tick runs on a serial queue of its own and the rest on the main thread), `Spaces.swift` (real desktops: window server calls, Mission Control through the Dock's
  accessibility tree, system shortcut state), `Launcher.swift`, `Config.swift`, `Border.swift`,
  `Spotlight.swift`, `MenuBarHiding.swift` (macOS's menu bar while mirrored and over apps in full screen, with its backup), `StatusBlock.swift` (the block over the status items), `MenuExtras.swift` (where those items are, from Accessibility), `StackTabs.swift` (the tabs above stacked windows), `FixedLayer.swift` (the window server layer that keeps the bar and the block on every desktop, and the watch for Mission Control), `SystemStats.swift` (reads processor, graphics, memory and disk for it), `LoginItem.swift`, `Memory.swift` (reads and writes the saved arrangement and the minimum sizes), `Log.swift` (the log file), `Profile.swift` (the profile line),
  `main.swift` (one-shot commands and test aids).

## Log and debugging

`~/Library/Logs/calmtile.log` holds window counts, actions, permission state and desktop re-homings; window
titles are never written. `CALMTILE_DEBUG=1` in the environment (for example
`launchctl setenv CALMTILE_DEBUG 1` before `open -a calmtile`, and `launchctl unsetenv` afterwards) adds every
placement with frames, what a window that snaps to a grid took of its tile (`fit`), what the Accessibility
list shows after a desktop switch, and the "created" path of new windows.

With `CALMTILE_DEBUG=1` (or `CALMTILE_PROFILE=1` for the profile alone) every 20 full ticks write one
`profile:` line: the workspace shown, how long the 20 ticks took (5 s at the active rate of 250 ms, 20 s
once the loop has slowed to 1 s for lack of anything happening), main-thread time per tick (p50, p95, max),
time per phase (`observe` registers notifications, `list(thread)` is how long the listing thread took to
ask the apps for their windows, which no longer counts as main-thread time, `reconcile` matches them against
the window server, `focus`, `float`, `place`, `border`), Accessibility and window
server calls per tick, the apps that took longest to list, notifications by kind and app, and how long
hotkeys waited for the main thread (`late` when the key tap had to decide without it). Numbers and bundle
ids only.

`calmtile --print-config` prints the effective config; `--restore-spotlight`, `--install-login` and
`--uninstall-login` are the one-shot commands described in the README.

## Test aids

All of these must run through `open`, so macOS applies the app's Accessibility grant; the bare binary is
not trusted and gets nothing.

- `open -g -n -a ~/Applications/calmtile.app --args --post-key cmd-space` synthesizes a key press for the
  running instance. `-g` keeps the helper from taking the foreground, which would close the launcher it
  just opened. Bare keys are allowed (`--post-key escape`).
- `open -g -n -a ~/Applications/calmtile.app --stdout out.txt --args --dump-windows` prints one line per
  window of every regular app: role, subrole, resizable, buttons, size and position, never the title.
  One-shot helpers see a placeholder instead of windows for Electron apps, whose accessibility tree is
  only built after `AXManualAccessibility` is switched on; the running instance has done that long before.
- `--dump-menu-extras`, run the same way, prints the bundle id and frame of every status item. macOS 27 has no window per
  item any more, so this is the way to see what the status block has to cover.
- Real desktops: `--remove-desktop N` removes desktop N through Mission Control (undo for a desktop created
  by `⌘N`); `--dump-dock [depth]` prints the Dock's accessibility tree while Mission Control is open
  (identifiers, no window titles); `--probe-switch N` switches to desktop N with the direct window server
  call and back, printing every 50 ms which desktop is active and which windows Accessibility lists;
  `--probe-hotkey-switch N [--delay s] [--restore-after s]` does it through the Dock shortcut and prints the
  shown Spaces.
- `open -g -n -a ~/Applications/calmtile.app --args --post-drag x0 y0 x1 y1` drags with the left button from one
  point to another (global coordinates), for the title-bar drag. Mouse events posted by a tool started from a
  shell are dropped by macOS, because the shell's app has no Accessibility grant.
  On real desktops start the binary from a one-shot launchd job (`launchctl bootstrap gui/$(id -u) job.plist`, `RunAtLoad`)
  instead of `open`: nothing is re-activated then, and the drag stays on the test desktop.
- `scripts/matrix.sh` runs every action once through the command file on the workspace shown and reports the
  log lines that point at a problem (numbers and bundle ids only). Use a test desktop.
- **Do not judge desktop switching through helper launches.** Launching any helper app from a shell
  (`open -n -a …`, a scratch app) makes macOS re-activate the app that owns that shell about a second
  later, and with real desktops that switches back to its desktop: every switch then looks undone. With
  `CALMTILE_DEBUG=1` the running instance executes an action written to `~/.config/calmtile/command`
  (`echo "workspace 2" > ~/.config/calmtile/command`) on its next tick, with no helper involved; watch the
  window server from a plain command-line tool.
- Mission Control cannot be driven and apps expose no Accessibility windows while the screen is locked.

## Screenshots

`scripts/screenshots.sh` stages three windows on the current workspace (Word with a sample document, Chrome
with the public project page, Terminal with the project's log), captures `docs/screenshots/tiling.png`, opens
the `⌘Space` launcher with a query and captures `docs/screenshots/launcher.png`, then closes what it opened.
Run it from Terminal on an empty workspace, with calmtile running and Word closed. It needs the network for
the page. macOS asks for Screen Recording for the app that runs it the first time and once for permission to
control Terminal.

The capture is the whole screen, so the script keeps everything else out of it. It hides every other app
(`NSRunningApplication.hide`, no extra permission), your own Chrome included, minimises the open Terminal
windows, restores both on exit, and stops without staging anything if Word is running, because Word's start
window lists recent files. The staged Chrome runs in a throwaway profile in a temporary folder, so it has no
account, bookmarks or history; the staged Terminal window is titled `calmtile` and closed by its id. The script
asks the window server before each staged window and each capture, and stops if a window it did not stage is
still on screen, since a prompt shows the user and machine name and a leftover window takes a tile, or if a
window's title contains your user name. Word can still show the account it is signed in to, and the launcher
lists the apps you have installed. Look at both pictures before committing them, title bars included: no chat,
mail, account, user name, private app or file name belongs in them.

## What has been verified live

On macOS 26.5, one 1440 × 900 display, menu bar and Dock hidden:

- Start and quit, `⌘Space` and `⌘1…9` interception (by synthesized keys and window dumps).
- Parked mode: Mission Control spreading and re-parking.
- Real desktops: `⌘1→2→3→1` through the Dock shortcut switches desktops; after each switch the window
  server shows exactly one Space and keeps it; every window stays on its own desktop at its size, no window
  is re-homed, no focus pulls macOS back. Creating a missing desktop with `⌘4`/`⌘5`. Terminal's 724 px
  snapped width is trimmed to 716 px.
- Window inspection of Calendar, VLC, Terminal, Dashlane, Notes, Mail, Finder, Safari, Preview, Teams, Zoom
  and VS Code.
- Spotlight preference write and restore (checked with `defaults`).
- The `⌘Space` launcher appears with Spotlight staying closed; the app activates itself from the event tap,
  which macOS 14+ may grant late, so it asks twice.

On macOS 26.5.2 (same display, desktops mode, a heavily loaded machine: load average 30-110, swap nearly
full), from the debug log and the profile line, with actions sent through the command file:

- A Terminal opened beside another window and closed again, 13 times in a row: each Terminal window is
  placed once (716 px in its 720 px tile, then left alone), and the neighbour grows back to the full width
  after the close: 0.105-0.113 s after it on 4 Nov 2026 (0.5 s before a closing window was recognised by its
  element).
- Desktop switches 2→1→2 with that in between: window counts as expected, no window re-homed.
- An app stopped with `kill -STOP` for 10 s (TextEdit, two windows): ticks stay under 160 ms, the windows
  keep their tiles, nothing is logged as slow; it resumes normally after `kill -CONT`.
- The tick in numbers (see the profile line): idle p95 under 20 ms at one tick per second, under 50 ms
  while windows open, close and desktops switch; no `slow:` or `main thread busy` line.
- `⌘Space` panel (from the command file): built and ordered front in under 20 ms after the first time.

On 4 Nov 2026 (same setup, a test desktop, actions through the command file):

- `tileFixedApps`: an iOS Simulator window (410 × 880, not resizable) beside a Terminal sits in a tile of its
  own size at the right edge, the Terminal takes the rest; window server and Accessibility agree on both
  frames, and nothing is placed again afterwards.
- A hidden app (`NSRunningApplication.hide`, as `⌘H`): its window loses its tile and the neighbour takes the
  full width within a tick; shown again, both tiles come back.
- A new window beside a focused fixed-size one (the Simulator) opens next to it at full height; TextEdit's
  open panel at launch floats.
- A desktop switch away and back 300 ms apart (`workspace 2`, `workspace 1`): 0.2 s later the window server
  shows exactly one Space, no `late` or `dropped` key, nothing placed during the animation.
- TextEdit stopped with `kill -STOP` for 10 s, two windows: main-thread ticks at most 20 ms, tiles unchanged.
- `removeEmptyDesktops`: leaving an empty desktop removes exactly that one, also with a full-screen app's Space
  in the Spaces bar (it used to remove the desktop left of it); a desktop holding only a minimized window
  stays. Creating a desktop clicks the right button of the bar.
- Title-bar drag (`--post-drag`): the window follows the pointer and swaps with the tile it is dropped on.
- The `⌘Space` panel opened from the command file is the key window after 17-62 ms; picking an app writes only
  its name to `launcher-usage.json`.
- The listing thread: no `slow:` or `main thread busy` line all day with the current builds; `list(thread)` in
  the profile line, not part of the tick time.
- A config with a misspelt key or a wrong type: reported at launch in the log (`config: …`). The alert uses the
  same call as on reload; nobody looked at it on screen in this run.
- `scripts/matrix.sh` with 0, 1, 2 and 5 windows: no problem line.
- A new window is drawn at its own size before it is placed. Measured from the window server every 3 ms on
  6 Nov 2026: a new Terminal stood at its own frame for about 600 ms before the change (`open Terminal`, Terminal
  active), and reaches the tile's position 33 ms after its first frame now, during macOS's opening animation, with
  the neighbour placed in the same moment. A new Chrome window (`new-window`, 1440 x 900 by itself) is at its tile
  before it turns visible (alpha 0). A cold launch took 820 ms from the first frame to the tile (Font Book, before),
  now 150 ms (Dictionary; not the same app, since Font Book by then restored its tile from its own saved frame).
- `new-window Google Chrome` and `open Terminal` from a desktop where the app has no window: the new window opens on
  that desktop and it stays the active one; two presses give two windows; the scratchpad still catches its window;
  a misspelt app name is logged.
- The border: a `focus` action shows it for 0.6 s; another one within that time moves it without a gap. It did not
  show for a new window, for closing one or for a desktop switch. A real click and `"borderFlash": 0` were not run on
  this build. With the border on, it shrinks with the desktop in Mission Control (1 x 1 while open) and comes back.

On 10 Nov 2026 (one display, desktops mode, menu bar hidden), measured from the window server:

- `"bar": true`: the bar is a window on layer 26 (menu bar 24, status items 25) at 0, 0, 1440 x 26; the tiled
  window below it starts at y = 26. With Mission Control open (`open -a "Mission Control"`, its windows on layers
  18 and 20) the bar is gone, closed again it is back at the same frame.
- `"desktops": 5`: 63 bindings instead of 71 (`⌘6…9` and `⌘⌥6…9` not taken).
- Terminal below the bar (tile 874 pt high, rows of 19 pt): before the fix the debug log shows each of two
  Terminal windows placed again on every tick, 881 then trimmed to 862 pt, six times after the start. The fix
  is not yet checked live: at the next start the Terminals were on another desktop. Switching back to them
  then showed both placed twice again (881, 862): the window server's snapshot during the slide read
  (3, 28, 1430, 858) for a window Accessibility had at (0, 26, 1436, 862). Fixed by asking Accessibility when the
  two disagree; not yet checked live either (the screen was locked).
- The bar during a desktop switch, from the window server every 3 ms: as a window on every desktop
  (`canJoinAllSpaces`, also with `.stationary`) it slid out with the desktop being left (x from 0 to -1504 in
  0.4 s) and was back at 0 afterwards, the strip black meanwhile. Moved into a window-server layer of its own
  (`SLSSpaceCreate`, `SLSSpaceAddWindowsAndRemoveFromSpaces`) it stays: confirmed by eye by the owner. The bar
  over a full-screen app's Space (hidden by calmtile) was not checked.
- Not checked: a click on a workspace number, the battery
  text, the menu bar staying behind the bar when the pointer touches the top edge.

On 5 Nov 2026 (test desktop, TextEdit, native fullscreen entered with `⌃⌘F`): with `exitFullscreen` on, the window's fullscreen Space appeared and was gone again about a second later, the log says `fullscreen left: com.apple.TextEdit`, and the view was back on the test desktop. The exception list (`fullscreenApps`) and `exitFullscreen: false` were not exercised.

On 6 Nov 2026 (the owner by hand, installed build, de-AT): a YouTube video in Chrome goes into fullscreen and calmtile leaves it there, which is the `fullscreenApps` exception, and the launcher shows application names in German. Only Chrome was tried from the list.

On 5 Nov 2026 (second run, test desktop, config `{}` so parked mode, actions through the command file):

- first-steps steps 3 and 4: two `open Terminal` give two tiles with gaps; an empty workspace hides the others (parked at the bottom-right corner), a Terminal opened there fills it; back-and-forth and `move-to-workspace` do what the text says; a third window splits the focused one.
- Mission Control spreads the windows of all workspaces while it is open; after it closes the workspace shows its tiles again. Closing it re-activates the last window, so the workspace of that window is shown (parked mode follows activation). Re-parking of a window on another workspace was not looked at.
- Four windows (two Terminals, TextEdit, Dictionary) on one desktop with `useSpaces`: all tiled, none overlapping. Their minimum sizes were small, so the flipped-splits path was not exercised live.

On 5 Nov 2026 (third run, test desktop 5, `move-to-workspace 4` from the command file, staged TextEdit window): the window went to desktop 4 in about half a second (`moved window to desktop 4`), was tiled beside the window already there, and the test desktop and TextEdit were removed again afterwards (the Spaces list shows four). Only the action was sent, not the key combination.

On 6 Nov 2026 (desktops mode, no gaps, `scripts/screenshots.sh` on an empty desktop, edges read from the pixels of `tiling.png`): Terminal takes 716 × 444 of a 720 × 450 tile and sits at x 724-1440, y 456-900; Word reaches x 724 and Chrome y 456. The three windows meet with no strip and no overlap, and Terminal reaches both screen edges. The launcher picture was only looked at. Neither picture shows a user name.

On 11 Dec 2026 (MacBook Pro M1, Epson EH-TW7000 mirrored at 1920 × 1080, config with `"bar": false`,
`menuBarBackground` and `menuBarStatus`, the owner at the projector):

- Mirroring is seen (`CGDisplayIsInMirrorSet` on both displays, the projector the master). With calmtile
  started while mirrored, its only window on screen was the backdrop: no strip, no status block.
- `hideMenuBarWhenMirrored`: `_HIHideMenuBar` 1 and `AppleMenuBarVisibleInFullscreen` 0 were set and the
  backup held the originals (0 and 1); a tiled window then covered 0-1080. Without the full-height override in
  `Screens.monitors` it stayed at y 30: a running app's `visibleFrame` keeps the menu bar's strip when the menu
  bar starts hiding (it does update when the menu bar shows again).
- Chrome in macOS's full screen and a YouTube video in full screen showed no menu bar, without restarting
  Chrome, once the second notification (`AppleInterfaceFullScreenMenuBarVisibilityChangedNotification`) was
  posted; before that a running Chrome kept a black menu bar until it was restarted.
- Projector unplugged and plugged again: everything came back and went again (owner, by eye).
- A quit restores the settings while still mirrored (seen in the log at 09:04).

Not verified: a second, extended (not mirrored) display with the projector, AirPlay mirroring, Keynote.

On 12 Dec 2026 (same MacBook, no projector, installed build): started with `hideMenuBarInFullscreen` on,
`AppleMenuBarVisibleInFullscreen` went from 1 to 0, the backup holds the 1 and names only that key, and the log
says `menu bar: off in full screen`; `_HIHideMenuBar` stayed 0. Symbolic hot keys 79 and 81 ("Move left/right
a space") are stored as Control+Fn with key codes 123 and 124 on this Mac.
The owner then put a YouTube video in Chrome into full screen on workspace 2, pressed `⌘1` and `⌘2`: the log
says `full-screen Space of workspace 2` and `to its full-screen Space, 6 to cross`, and the video was back, with
no menu bar over it. Six slides in a row did not look good, so the way back now focuses the window in full
screen first (one slide) and keeps the arrow presses for when that leads nowhere. A full-screen Space that
already exists when calmtile starts is taken to belong to the workspace calmtile starts on (seen: workspace 1
for a video entered on 2).

On 27 Dec 2026 (desktops mode, six desktops, the owner switching): the `menuBarStatus` block of the installed build
was on one Space only and off screen after a switch, while a test panel in the fixed layer stayed on top on both.
The block moved into that layer afterwards; run on its own, its click panel covers the figures and the workspace
and leaves battery, date and time free. Installed the same day: a posted click on the figures opens
"This Mac", one on the workspace the whole menu; over an app in full screen the block is gone within 0.2 s and comes
back on the desktop.

On 28 Dec 2026 (installed build, desktops mode, no gaps, an empty desktop, three Terminals, frames from the window server):

- `resize` and `balance`; an edge pulled by 117 pt and a corner by 192 x 129 pt with `--post-drag`: the window keeps
  the size and the neighbours close up; the right screen edge pulled in snaps back.
- A window dropped near the lower edge of a tile goes below it; in the middle the two swap.
- Dictionary pushed against its minimum width (400): four presses against it, the first one back moves the divider.
- Font Book opened three times: measured and moved the first time (width) and the second (height, as it was stacked
  then), at its place without a second write the third time.
- A restart with one Terminal floated by hand: all windows of both desktops where they were, 4 pt off at a Terminal's
  character grid.

Also on 28 Dec 2026, run on their own and not in the installed build: a window on the `menuBarBackground` strip's
level, held in the fixed layer, lies under the menu bar and over the wallpaper and Finder's desktop; the status block
keeps its frame through workspaces 1 to 9, fades out in 0.15 s and is back at full opacity when shown during the fade.
In the installed build, the window server read every few ms: during a switch the status block stretched from 462 to as
much as 1177 pt for 40 to 190 ms, because it measured the menu bar's status items while they slid along. It now measures
only with the desktops at rest; over `⌘2` and `⌘1` two seconds apart neither the block nor the strip moved at all.

Not verified yet:

- Stacks with real windows of many apps, across desktops and after a restart: the arrangement is covered by the self-test.
- The number fading over on a switch (nobody has looked at it yet), and the `menuBarBackground` strip in the fixed
  layer under an app in full screen and in Mission Control.
- Choosing a roomier tile for a new window, turning splits after a close and regrouping for minimum sizes with real
  windows: covered by the self-test only.
- A window that floated for lack of room coming back, dropping a window above, left or right of a tile, free
  workspaces after a restart, and parked mode with any of the changes of 28 Dec 2026: covered by the self-test only.
- The status block going away in Mission Control (`OverviewWatch`, now shared with the bar), and its menus on a
  short click by hand (`--post-drag` holds the button for a second, and the menu closed after the release).
- The way back to a full-screen app's Space by focusing its window (`fullscreenWindows` in `Controller.goTo`): written after the owner's test above, not seen yet. Also not seen: the arrow presses across a single Space, and the fallback from the one to the other.
- A window that snaps in parked mode, on a second display, after a resize by hand or beside a second Terminal (self-tests only, the second display and the resize not even there). Terminal beside two apps in desktops mode was measured, see above.
- The app icon as Finder and System Settings show it: the bundle holds it and names it, nobody has looked at it there.
- `⌘⌥N` pressed as a real key combination (the action through the command file works, see above), `exitFullscreen: false`.
- docs/first-steps.md steps 5 to 9 (focus keys, launcher, config edit, desktops, undo) on a fresh config; steps 1 to 4 were followed (see above).
- `⌘Space` pressed on the real keyboard (the panel was only opened through the command file).
- Chrome with several windows, two profiles, Picture-in-Picture and DevTools; Zoom meetings and screen
  sharing; Xcode's secondary windows (Organizer, Devices, inspectors); Claude Desktop's popups; Finder's
  info, copy and connect dialogs and Quick Look; window dumps of Mail, Safari, Notes, Calendar, Preview, VLC,
  Dashlane, Teams and VS Code since October.
- A trackpad swipe between desktops: whether windows are written their frame while the swipe animates (one
  case in the log, not reproducible without a real gesture).
- A second display (self-tests only).
- Whether Spotlight visibly honours the category list of `spotlightAppsOnly`.

## Privacy notes

Window titles are read for the launcher and the title rules only and are never logged. The key tap only
compares key codes and modifiers against the bindings; nothing is stored. While a password manager or any
app in `passthroughApps` is frontmost, no key is intercepted. Secure keyboard entry blocks the tap entirely.
