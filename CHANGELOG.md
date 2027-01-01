# Changelog

## Unreleased

- `scripts/build.sh` no longer signs with a certificate that Apple has revoked; macOS reported such a build as malware
  and moved it to the Trash. A "Developer ID Application" certificate is now preferred over "Apple Development", which
  means allowing calmtile under Accessibility once more.
- The `menuBarStatus` block no longer stays on top of a game that fills the screen with a window without borders instead
  of macOS's own full screen.
- New `"stackWhenFull"` (default `false`): a window that would push a tile below `minTileWidth` × `minTileHeight`, or
  whose minimum size fits in no arrangement, shares the focused window's tile instead of making the others smaller,
  floating or going to another workspace. Tabs above the tile name every window in it (app icon and name, no
  titles); a click or `⌃⌥N` (`stack-next`) brings one to the front. When a neighbour closes, stacked windows get tiles
  of their own again. Stacks survive a restart of calmtile.
- New `"menuBarStatusQuiet"` (default `false`): the status block shows only the workspaces as dots, day and time. The
  battery and the `systemStatus` figures appear when one of them runs short.
- `systemStatus` takes `"gpu"`: how busy the graphics processor is, next to the processor and in "This Mac".
- macOS 27: the `menuBarStatus` block covers every status item again. The window list no longer has them, so the block
  was only as wide as its own text and the leftmost items showed beside it; their places now come from Accessibility.
- Desktops mode: with `menuBarStatus` and `menuBarBackground`, macOS's status items no longer pass by in the menu bar
  while `⌘1…9` switches; the part left of the block is covered until the slide is over.
- The `menuBarStatus` block keeps room for the item macOS adds while the screen is recorded or shared; it pushed the
  leftmost status item out from under the block for up to 5 seconds.
- macOS 27: the fixed layer that keeps the block in place was taken for unavailable, so the block was put in front
  again on every update.
- Desktops mode: a calmer top edge when switching with `⌘1…9`. The number in the `menuBarStatus` block changes with the
  key press and fades over; before, it jumped once the slide was over. Digits all take the same width and the block's
  left edge stays put, so the figures next to the number no longer twitch, and the block no
  longer stretches over half the menu bar for a moment during the slide. The `menuBarBackground` strip stays in place
  instead of sliding with the desktops, and the block fades out over an app in full screen.
- Desktops mode: a new window no longer cuts the focused tile into slivers. When halving it would leave less than
  `minTileWidth` × `minTileHeight`, it is split the other way, or the largest other tile is split; when no tile has
  room, the largest one shrinks. Four windows on 1440 x 900 make a two by two grid (before: two of them 360 pt wide).
- Closing a window turns the splits that get its space along their longer side again, as Hyprland does: two
  stacked windows go side by side instead of staying as two flat strips. Splits flipped by hand stay, and nothing
  turns when the learned minimum sizes would not fit.
- calmtile remembers the smallest size each app accepts (`~/.config/calmtile/min-sizes.json`): its next window gets a
  tile it fits at once, and the others make room before it is drawn. Before, every new window was measured in a tile
  that was too small and then moved.
- Desktops mode: a window that floats for lack of room tiles again as soon as the others leave enough, not only when
  two windows are left.
- Resizing by key stops where a neighbour cannot get smaller, and the first press the other way moves the divider.
  Before, presses against that limit were counted and had to be undone one by one.
- Pull a tiled window by its edge or corner and it keeps the new size; the neighbours take the rest. It used to snap back.
- Drop a tiled window near an edge of another tile and it goes beside, above or below it; in the middle the two swap
  as before.
- The arrangement survives a restart of calmtile (`~/.config/calmtile/layout.json`): tiles, divider positions, windows
  floated by hand and free workspaces, in parked mode also which workspace a window is on.
- New `⌃⌥B` (`balance`): every divider of the workspace back to the middle.
- Desktops mode: when flipping splits cannot hold every minimum size, calmtile regroups the windows before it lets
  one float.
- New `"systemStatus": ["cpu", "memory", "disk"]` (default: empty): the status block also shows how busy the Mac is,
  with processor load, memory used and free disk space, orange or red when one of them runs short. calmtile's menu
  then has a "This Mac" section with the details (load, memory pressure, swap, temperature), and a click on the
  figures opens the same.
- The `menuBarStatus` block is on every desktop: it could end up on a single one and stay behind on a switch.
  It now sits in the same fixed layer as the bar, and a click on the workspace opens calmtile's menu.
- Desktops mode: a workspace left while it showed an app in macOS's own full screen (a video in a browser) comes
  back to that full-screen Space with its key, instead of the desktop beneath where the window no longer is. The
  workspace's own key goes back and forth between the two.
- New `"hideMenuBarInFullscreen"` (default `true`): macOS's "show menu bar in full screen" is off while calmtile
  runs and put back on quit, so a video in full screen has no black menu bar at the top. Before, this was only
  done while mirrored.
- New `"hideMenuBarWhenMirrored"` (default `true`): macOS's menu bar is set to hide while the screen is mirrored,
  also over apps in full screen, and put back afterwards, so nothing but the windows shows on a projector.
- New `"hideBarWhenMirrored"` (default `true`): the bar, the `menuBarBackground` strip and the `menuBarStatus`
  block go away while the screen is mirrored, for example to a projector, and the tiles use the full height. It comes back when mirroring stops or the projector is unplugged.
- The status no longer shows `🔒` while an app holds secure keyboard entry: it flickered in and out with every
  password field. calmtile's menu and the log still say when hotkeys are blocked and by which app.
- New `"cornerMasks": <radius>`: corners in the backdrop's colour laid over every tile's corners, for apps that
  paint their own corner (a GTK 4 window kept a light patch next to its rounded corner that the backdrop beneath
  cannot reach). Corners under another window are left alone.
- Without a `backdropColor` of its own, the backdrop under the windows (the filled corners) now takes the
  `menuBarBackground` colour, so it always matches the strip behind the menu bar.
- Every hotkey except the launcher key stopped working (`⌘1`, `⌘Return` did nothing) after a launcher that
  macOS never let take the keyboard, seen right after an app's secure keyboard entry ended: it never lost the
  key window either, so it counted as open. Such a launcher now closes itself, and any hotkey closes it too.
- New `toggle-workspace-float` (`⌃⌘L`), Omarchy's floating workspace: every window of the current workspace floats
  where it is and calmtile leaves it alone, while the other workspaces stay arranged. Pressed again, the layout
  comes back. The status shows `□` instead of `▦` meanwhile.
- New `"menuBarStatus": true`: calmtile's own status block over the menu bar's status items (workspace, battery,
  date and time), so the Control Center icon, which macOS 26 does not let you remove, is gone without leaving a gap.
  The app menus on the left stay reachable.
- New `"menuBarBackground": "#rrggbb"`: a solid colour behind the menu bar instead of the wallpaper showing
  through it (macOS 26 dropped the menu bar's own background). For use with `bar` off, which leaves the app menus
  reachable.
- The launcher's placeholder ("Applications…") is drawn in the theme's text colour, dimmed, instead of the
  system's placeholder grey, which in light mode was near black on the dark panel.
- `⌘Space` no longer opens Spotlight now and then instead of the launcher (Spotlight's panel then covered the bar
  together with the black-on-blue system menu bar): that happened whenever an app held secure keyboard entry, which
  Chrome, Word and Finder switch on for a few seconds at a time and which keeps every key from the tap. The launcher
  keys are now also system hotkeys, which still arrive then, and Spotlight's own `⌘Space` is off in the window server
  while calmtile owns the key (back on when calmtile quits or is paused).
- The bar no longer slides out with the desktop being left (the strip was black for the length of the switch): it
  lives in a layer of the window server that desktop switches do not move, as SketchyBar's does, and is taken away
  while a full-screen app's Space is shown.
- After a desktop switch, windows are no longer placed again when only the window server's snapshot, taken while the
  windows still slide, disagrees: Accessibility decides. A Terminal jumped by a row twice on every switch.
- Desktops mode: the backdrop goes away at the start of a desktop switch and comes back after it, instead of showing
  as a flash (white with `"backdropColor": "#ffffff"`) over a desktop without windows.
- A Terminal in a tile whose height is no whole number of rows (874 pt below the bar) no longer jumps up and down
  by a row on every tick and after each desktop switch: a window up to one large cell (32 pt) smaller than its tile
  counts as snapped, as the layout already assumed.
- New `"bar": true`: a fixed bar along the top of the main display as in Omarchy, black with white text
  (`barBackground`, `barForeground`, `barHeight`): workspaces 1–5 on the left (click to switch), day and time in the
  middle, battery on the right. The tiles start below it. It covers the menu bar that macOS slides in at the top edge
  when the menu bar is set to hide, and the menu bar itself when it is set to always show; with the latter the desktop
  icons start below the bar. The launcher has "Quit calmtile" for that reason.
  It stays put during a desktop switch and goes away while Mission Control or App Exposé is open.
- Desktops mode has five workspaces by default (`"desktops": 5`, 1 to 9): `⌘6`…`⌘9` and `⌘⌥6`…`⌘⌥9` no longer create
  a desktop and reach the app instead (a browser's sixth tab), and the launcher lists only 1–5.
- A new window that replaces one just closed (Terminal) no longer shows up for a moment as a third tile, half as high,
  beside the other window: windows of the same app that are already closed are dropped first.
- New `"backdropColor": "#rrggbb"` for the backdrop (default: the theme's background).
- New `"disableFourFingerGestures": true`: the trackpad's four-finger gestures are off while calmtile runs and come back
  on quit or pause (backup in `~/.config/calmtile/gestures-backup.plist`). Off by default.
- New `"backdrop": true`: a theme-coloured layer under the tiled windows (only the area they cover, only while the
  desktop has some), so the rounded window corners macOS draws show a dark seam instead of the wallpaper. Off by default.
- A video in fullscreen stays in fullscreen: browsers and video players are now in `fullscreenApps` by default.
  calmtile took them out of it like any other window, so YouTube left fullscreen right after entering it.
- The focus border flashes only when a focus key (`⌘←` and so on) moves the focus, not on every focus change;
  `"borderFlash": 0` keeps it on all the time.
- New windows reach their tile right away: Terminal 33 ms after its first frame instead of 600 ms, Chrome before it
  is visible, a starting app about 150 ms after its first frame instead of about 800 ms.
- New action `new-window <App>`, the default on `⇧⌘Return`: a new window on this workspace on every press.
- `open` and `new-window` no longer switch to the desktop of an app's other windows.
- An app too busy to answer no longer makes a new window float for good.
- Two windows whose minimum sizes fit neither side by side nor stacked no longer jump between the two for good: a
  minimum learned on one axis is kept when the other is learned. They stay side by side without overlapping, the
  one asking for the largest share of the desktop on the left, the other past the right screen edge. With three or
  more the largest floats, not whichever was measured last, and tiles again as soon as two windows are left.
- A window that does not grow to its tile is no longer written to on every tick.
- The launcher shows applications in the system language ("Kalender" on a German Mac, not "Calendar"), read from
  each app's own bundle. The file name still finds them, launch counts carry over, and a system helper with the
  same translated name as the real app ("Kontakte" for `PeopleViewService`) is no longer listed. `open` and
  `new-window` bindings and `scratchpadApp` keep the names they use today.

## 0.1.0 – 2026-11-06

The first version. Built and tested on macOS 26 with one display; see [docs/development.md](docs/development.md)
for what has been verified live and what has not (`⌘⌥N` only through the action, not the key combination).

**Layout**
- Hyprland's dwindle layout on whole-point tiles, gaps, a focused-window border that flashes on focus changes,
  eight themes.
- Minimum sizes an app insists on are learned and given room (in desktops mode splits are flipped to make them
  fit before a window floats; self-test only so far); windows that cannot be resized tile at their own
  size for the apps in `tileFixedApps` (the iOS Simulator) and float otherwise.
- A window that snaps to its own grid (Terminal) leaves no strip of desktop beside its neighbours: they take
  what it does not use of its tile.
- Floating, calmtile's own fullscreen, a scratchpad with a drop-down terminal.
- A new window beside a fixed-size one opens where there is room; a window that has to float after all goes
  back to the frame its app gave it.

**Workspaces**
- Nine workspaces on `⌘1…9`, `⌘⌥1…9` to send a window there, back-and-forth, a second display for 6–9.
- Parked mode (default): inactive workspaces are parked in a corner, spread out while Mission Control is open.
- Desktops mode (`useSpaces`): workspaces are real macOS desktops with stable numbers, switched through the
  Dock's shortcut, created on demand and optionally removed when left empty (`removeEmptyDesktops`).

**Keys, mouse, launcher**
- Omarchy-style `⌃⌥`/`⌘` keys and the AeroSpace `⌥` keys; every binding configurable on physical key positions.
- Modifier drag to move, swap and resize; title-bar drag swaps tiles.
- A launcher for windows, apps, actions and themes, and an applications-only launcher on `⌘Space`, ranked by
  word starts and how often an app is started. An opt-in switch restricts the system Spotlight to applications.

**Window rules**
- A window that enters macOS's own fullscreen is taken out of it and tiled (`exitFullscreen`, exceptions in
  `fullscreenApps`). Measured once on a test desktop; `exitFullscreen: false` and `fullscreenApps` not yet.
- Only standard windows are managed; dialogs, sheets, popovers, panels without window buttons and system
  prompts float or are left alone. Per-app `floatApps`, `floatTitles`, `ignoreApps`, `passthroughApps`
  (a password manager by default).

**Robustness**
- The key tap runs on its own thread and the windows are listed on another, every Accessibility call gives up
  after 150 ms, an app that does not answer is backed off, late keys are dropped instead of running late.
- A closed window's room goes to its neighbour within about 0.1 s; a hidden app's windows give up their tiles
  in desktops mode.
- Config problems (unknown keys, wrong types, unknown key combinations or actions) are reported at launch and
  on reload, in an alert and the log.
- Idle tick p95 under 20 ms, under 50 ms while windows open, close and desktops switch (profile line in the
  debug log).

**Tooling**
- A logo and app icon, drawn from one list of tiles by `scripts/make-icon.swift`.
- `scripts/build.sh` (self-test, build, sign), CI on macOS 15, test aids (`--post-key`, `--post-drag`,
  `--dump-windows`, the command file, `scripts/matrix.sh`), `scripts/check-docs.sh` (links, anchors, config keys and switches against the docs),
  `scripts/screenshots.sh` (stops rather than capture a window it did not stage), a manual, first steps and the desktops notes.
