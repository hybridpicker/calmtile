# calmtile manual

Everything calmtile does, in one place. Nothing here is aspirational: each statement comes from the code
in `Sources/`. For the first ten minutes with the app read [first-steps.md](first-steps.md) instead.

## 1. The idea

calmtile keeps your screen tidy so you do not have to. Every window of a workspace gets a tile, tiles never
overlap, and the keyboard moves you between windows and workspaces. You stop arranging windows and keep
your attention on the work in them.

- **Dwindle layout.** The first window fills the workspace. Each new window splits the focused window along
  its longer side: side by side when it is wider than tall, stacked when it is taller than wide. Closing a
  window hands its space to the sibling it was split from, and the splits in there turn to suit the new shape:
  two stacked windows that get the whole width go side by side. A split you flipped yourself (`⌃⌥S`) stays as it
  is. That is Hyprland's default layout, except that a tile too small to split is spared (section 4).
- **Workspaces.** Nine of them, `⌘1…9`; five in desktops mode (`desktops`), where `⌘6…9` are left to the app.
  A window belongs to exactly one workspace (or to the scratchpad).
- **A bar at the top** (`"bar": true`), as in Omarchy: workspaces, day and time, battery, black with white text.
  The tiles start below it (section 4).
- **On a projector** the top is left free: while the screen is mirrored the bar, the menu bar strip and
  macOS's menu bar go away and come back afterwards (section 10, "Presenting on a projector").
- **Two ways to run workspaces.** By default all workspaces share one macOS desktop and the windows of
  inactive workspaces are parked just off the bottom-right corner (one pixel stays visible). With
  `"useSpaces": true` every workspace is a real macOS desktop instead; see [desktops.md](desktops.md).
- **Floating windows** sit on top of the tiles wherever you put them. Some windows float on their own
  (section 7); `⌃⌥T` floats or tiles the focused window by hand.
- **Fullscreen** (`⌃⌥F`) is calmtile's own: the window covers the workspace and the other tiles stay
  behind it. macOS native fullscreen (the green button) moves a window to its own Space: calmtile
  takes the window out of it again and tiles it (`exitFullscreen`, section 8), except for the apps in
  `fullscreenApps`. Browsers and video players are on that list, because a video's fullscreen is native
  fullscreen too; their green button therefore also keeps its own Space. With real desktops that Space
  belongs to the workspace it was entered from: leave it with another workspace's key and the workspace's
  own key brings you back to it; pressed there, the key shows the desktop beneath, and once more the
  full-screen app again. macOS's "show menu bar in full screen" is off meanwhile (`hideMenuBarInFullscreen`,
  section 8), so nothing but the app shows.

## 2. Install and permissions

```bash
scripts/build.sh install      # self-test, build, copy to ~/Applications
open ~/Applications/calmtile.app
```

calmtile needs two permissions, both under System Settings → Privacy & Security:

- **Accessibility**: to see and move windows. Without it calmtile shows an alert on start and does nothing.
- **Input Monitoring**: macOS may ask for it when the key tap is installed.

Grant them, then start calmtile again. The menu bar shows `▦ 1`: the current workspace. `▦ ⏸` means
tiling is paused.

Start at login is off by default. The menu item **Start at login** (or `calmtile --install-login`) writes
`~/Library/LaunchAgents/local.calmtile.plist`; the same item removes it.

## 3. Keys

Default bindings. Every one of them can be changed or removed in the config (section 8).

### Workspaces

| Keys | Action | Example |
|---|---|---|
| `⌘1…9` | go to workspace N | `⌘2` shows workspace 2; in desktops mode a missing desktop is created, up to `desktops` (5) |
| `⌘⌥1…9` | send the focused window to workspace N | `⌘⌥3` moves the window away; you stay where you are |
| `⌥Tab`, `⌃⌥Tab` | back to the previous workspace | press twice to return |
| `⌥⇧Tab` | move the current workspace to the next display | parked mode only |

### Focus, swap, resize

| Keys | Action | Example |
|---|---|---|
| `⌘←↑↓→`, `⌃⌥←↑↓→`, `⌃⌥H/J/K/L`, `⌥←↑↓→`, `⌥H/K` | focus the neighbour in that direction | with two windows side by side, `⌘→` focuses the right one |
| `⌃⌥⇧←↑↓→`, `⌥⇧←↑↓→` | swap with the neighbour | the two windows change places, sizes stay |
| `⌃⌥⌘←↑↓→` | move the nearest divider in that direction by 5 % | `⌃⌥⌘→` moves the divider right: the left window grows |
| `⌥-` / `⌥=` | shrink / grow the focused window along its split | |
| `⌃⌥S`, `⌥J` | flip the split that holds the focused window | side by side becomes stacked and back |
| `⌃⌥B` | balance: every divider of this workspace back to the middle | after resizing, both halves are equal again |
| `⌃⌥N` | next window in the stack | with three windows on one tile, press it twice to see the third; outside a stack the key goes to the app |

A divider stops where a neighbour cannot get any smaller, and the first press the other way moves it back.

`⌘`-arrows and `⌥`-arrows are handed back to the app when there is no neighbour in that direction, so
`⌘←` still jumps to the start of the line in a text field at the left edge.

### Windows

| Keys | Action |
|---|---|
| `⌃⌥T`, `⌥V` | float the focused window, or tile it again |
| `⌃⌥F`, `⌥F` | fullscreen on this workspace, and back |
| `⌃⌥W`, `⌥W` | close the focused window (its close button is pressed) |
| `⌃⌥Q` | show or hide the scratchpad (section 6) |
| `⌃⌥⇧Q` | send the focused window to the scratchpad, or bring a shown scratchpad window back |

### Apps, launcher, themes

| Keys | Action |
|---|---|
| `⌘Return`, `⌃⌥Return` | a new Terminal window on this workspace |
| `⇧⌘Return` | a new Google Chrome window on this workspace, every time |
| `⌘Space` | the launcher restricted to applications (section 5) |
| `⌃⌥Space` | the full launcher: windows, apps, actions, themes |
| `⌃⌥⇧Space` | next theme |
| `⌃⌥R` | reload the config |
| `⌃⌥P` | pause tiling (windows are left alone) and resume |
| `⌃⌘L` | free this workspace and arrange it again, as Omarchy's floating workspace (`Super+L`): every window floats where it is, new ones open where the app puts them, the other workspaces stay arranged and every key keeps working. Arranged again, the old layout comes back and windows opened meanwhile join it. The status shows `□ 1` instead of `▦ 1` |

### Mouse

Hold `⌘⌥` (`"mouseModifier"`):

- **left drag** moves a window. A tiled window follows the pointer. Dropped on the middle of another tile, the
  two swap places; dropped near an edge of it (the outer quarter), it goes beside, above or below that tile,
  each with half of the space. A side chosen this way stays when a neighbour closes. Where it cannot go there (it is
  on that side already, or the apps' minimum sizes do not fit), the two swap. A floating window stays where you
  drop it.
- **right drag** resizes: the dividers around a tiled window follow the pointer, a floating window grows
  from its top-left corner.

Without the modifier, a tiled window dragged by its title bar goes where it is dropped in the same way, or snaps
back when that is no other tile. Pull a tiled window by its edge or corner and it keeps the new size: on release the
dividers there follow and the neighbours take the rest. An edge at the end of the screen snaps back, and so does a pull
that is over within a quarter of a second.

### Why these keys

The `⌃⌥` and `⌘` keys follow Omarchy (Hyprland with `Super`); the `⌥` keys are the AeroSpace defaults, so a
switch from AeroSpace needs no relearning. Option-letter combos beyond that set are avoided because on a
German keyboard `⌥L` types `@`.

## 4. Workspaces in detail

**Parked mode (default).** Switching is instant: the windows of the workspace you leave are moved to the
bottom-right corner, those of the target come back to their tiles. Workspaces 1…`mainWorkspaces` (5) live on
the main display, the rest on the second display; without a second display everything is on the main one.
`⌥⇧Tab` moves the current workspace to the next display. When Mission Control opens, every window is moved
to its layout position so the overview is readable, and parked again afterwards.

**Desktops mode (`"useSpaces": true`).** Workspace N is a macOS desktop; `⌘N` switches desktops through the
Dock, a missing desktop is created on the spot, numbers stay with their desktops even when macOS reorders
them, and windows always tile where they are; there are five (`desktops`), so `⌘6`…`⌘9` reach the app; with `removeEmptyDesktops` a desktop you leave empty goes
away. [desktops.md](desktops.md) has the mechanics and the limits
(no second display for workspaces 6–9, `⌘⌥N` drags the window with the system shortcut).

**The bar (`"bar": true`).** A strip along the top of the main display, `barHeight` (26) points high, in
`barBackground` and `barForeground` (black and white, whatever the theme). Left: workspaces 1–5 in desktops
mode, 1–9 otherwise; the current one is bold and underlined, those with windows are bright, empty ones dim. A
click on a number goes there and leaves the focus on the window below. Middle: day and time in the language of
the system ("Montag 19:23"). Right: the battery in percent, `+` while it charges; nothing on a Mac without one.
It shows no window titles.

- The tiles start below the bar; a second display is not affected.
- It stays put during a desktop switch, on every desktop, but not over an app in macOS's own fullscreen. It sits in
  a layer of the window server that desktop switches do not move (a private call, as SketchyBar uses); where that
  call is missing it slides with the desktops and the log says so.
- It goes away while Mission Control or App Exposé is open (the Dock announces both) and comes back after.
- It goes away while the screen is mirrored, for example to a projector showing the same picture
  (`hideBarWhenMirrored`, on by default), and the tiles reach up to the top of the usable area. Stop mirroring or
  unplug the projector and it comes back. With the menu bar set to always show, the menu bar is then visible
  at the top unless `hideMenuBarWhenMirrored` (on by default) hides it meanwhile.
- It lies above the menu bar. With the menu bar set to hide, the menu bar macOS slides in when the pointer
  touches the top edge stays behind the bar, and clicks up there reach the bar. The Apple menu, the status
  items and calmtile's own menu are then out of reach by mouse: the launcher (`⌘Space`) has calmtile's
  actions, **Quit calmtile** among them. With the menu bar always shown the bar covers it as well, at least as
  high as the menu bar. That is the recommended setting (System Settings > Control Centre > "Automatically hide
  and show the menu bar": Never): nothing flickers up there when the pointer reaches the top edge.
- Desktop icons: Finder starts its first row of icons at the top of the area macOS leaves free, and
  nothing can tell it to leave room for the bar. With the menu bar set to hide, that row lies partly under
  the bar. Set System Settings → Menu Bar → "Automatically hide and show the menu bar" to **Never**: the bar
  then covers the menu bar and the icons start below it. Nothing else changes, the menu bar was out of reach
  under the bar already.

**Where a new window goes.** On the current workspace, split from the focused window. In parked mode a
window that would push a tile below `minTileWidth` × `minTileHeight` (420 × 280 px) opens on the next
workspace with room instead and calmtile switches there. In desktops mode it stays here and calmtile looks for a
better place: the focused window split the other way, else the largest other tile with room for two. Four windows
on a 1440 pt wide display so make a two by two grid instead of two 360 pt slivers. When no tile has room, the
largest one is split, so the tiles shrink evenly. With both keys at 0 the focused window is always split.

**Stacks (`stackWhenFull`).** With this key on, a window without room for a tile of its own goes on top of the focused
one, and the other tiles keep their size. The same happens when a minimum size (section 7) fits in no arrangement. Tabs
above the tile show every window in it, with app icon and app name; two windows of one app are numbered. A click on a
tab, `⌃⌥N`, `⌘Tab` or the launcher brings a window to the front. Focus keys, swapping and dropping treat the stack as
one tile. When a neighbour closes and there is room, stacked windows get tiles of their own again, the first tab
first. The tabs go away over a fullscreen window, on a free workspace, while paused, while the tile is dragged and where
a floating window lies over them.

**After a restart of calmtile.** Tiles, divider positions, windows you floated yourself and free workspaces come
back as they were, for every window that is still open; in parked mode windows also return to their workspaces.
calmtile keeps this in `~/.config/calmtile/layout.json` (window and process numbers and sizes, no titles or app names).
Windows that a rule floats (section 7) are left to the rules. After a restart of the Mac or a new login the windows
are new ones, so they are arranged afresh. Delete the file while calmtile is not running to start afresh.

**Focus after a switch.** The window you used last on that workspace is focused. When the focused window
closes, focus returns to the last used window of the workspace, not to whatever macOS raises.

## 5. Launcher and themes

`⌃⌥Space` opens a search field. Typing filters by fuzzy match (letters in order; word starts, including
the capitals inside a name such as the E of TextEdit, and prefixes score higher). Between equally good
matches, applications you start more often from the launcher come first (counted by name only in
`~/.config/calmtile/launcher-usage.json`). Candidates: every open window (listed as "App – title", jumping there switches workspace),
every installed application (`/Applications`, `/System/Applications`, their `Utilities`,
`/System/Library/CoreServices`, `~/Applications`; a running app is activated, its windows stay where they
are, so pick the window entry to jump there), and calmtile actions: workspaces, move to workspace, float, fullscreen, flip split, balance tiles, close, scratchpad,
reload, pause, themes, quit. `↑↓` or `Tab` select, `Return` runs, `Esc` or a click elsewhere closes.

Applications appear in the language of your system settings, as far as the app has a translation of its name
("Kalender" on a German Mac); otherwise under their file name. The file name finds them too, so `cal` still
leads to Kalender. If a system helper has the same translated name as an app, only the app is listed.
`open` and `new-window` bindings and `scratchpadApp` are not translated and keep the names they use today, such
as `Calendar`.

`⌘Space` opens the same launcher with applications only. calmtile sees the key before Spotlight, so
Spotlight does not open while calmtile runs. While an app holds secure keyboard entry (Chrome, Word and
Finder do for a few seconds at a time) no key reaches calmtile's key tap, so calmtile also registers the
launcher keys as system hotkeys, which still arrive then, and switches Spotlight's own `⌘Space` off in
the window server while it runs (nothing is written to the preferences; quitting or pausing calmtile, or
`calmtile --restore-spotlight` after a crash, turns it back on, and so does logging out). To keep
Spotlight, remove the binding: `"bindings": {"cmd-space": ""}`.

Themes colour the border and the launcher: catppuccin (default), tokyo-night, gruvbox, nord, rose-pine,
everforest, kanagawa, catppuccin-latte. Pick one in the launcher (`Theme: …`) or cycle with `⌃⌥⇧Space`;
the choice is written to `~/.config/calmtile/theme` and wins over `"theme"` in the config.

**The border** flashes for `borderFlash` seconds (0.6) around the window a focus key (`⌘←` and so on) moves to.
Nothing else shows it: not a click, a new window or a desktop switch. `"borderFlash": 0` keeps it on the focused
window all the time, `"borderWidth": 0` turns it off. With gaps smaller than the border it is drawn inside the
window edge.

## 6. Scratchpad

The scratchpad holds windows that belong to no workspace. `⌃⌥⇧Q` sends the focused window there: it
disappears. `⌃⌥Q` shows the most recent scratchpad window as a floating window in the middle of the
screen (70 % × 60 % of it) and hides it again on the next press. `⌃⌥⇧Q` on a shown scratchpad window
puts it back on the current workspace as a floating window; `⌃⌥T` tiles it. With an empty scratchpad `⌃⌥Q`
opens `"scratchpadApp"` (Terminal) and captures its first window: a drop-down terminal. The menu bar menu
lists scratchpad windows; clicking one shows it.

## 7. Which windows are managed

- Only windows whose Accessibility subrole is `AXStandardWindow`. Dialogs, sheets, floating panels,
  popovers, Picture-in-Picture, the Finder desktop and system prompts are never tiled, parked or moved.
- Standard windows that cannot be resized float at their own size, unless their app is in `tileFixedApps` (the
  iOS Simulator by default): those get a tile of exactly their size, at the top-left corner of the space the
  layout gives them, and the neighbours get the rest. When such a window changes its size (a rotated device),
  its tile follows.
- Standard windows without resize and without close or minimize buttons (transient popups) and every
  window of the apps in `ignoreApps` are not touched at all.
- Standard windows that can be resized but have neither a close nor a minimize button float: they are panels
  shown as a window of their own, such as the open panel TextEdit shows at launch.
- The apps in `floatApps` float. `floatTitles` floats a window whose title contains one of the words given
  for its bundle id; the check runs until it matches, once per window, so `⌃⌥T` back to tiled sticks.
  Titles are compared in memory and never logged.
- Minimized windows are left alone. A window that enters native fullscreen is taken out of it, unless its app is in `fullscreenApps` or `exitFullscreen` is off; then it is left alone.
- **Minimum sizes.** When an app refuses to shrink to its tile, calmtile remembers the size it insists on
  and gives it that room; the neighbours shrink. In parked mode a window whose minimum cannot sit beside its
  neighbours moves to the next workspace with room. In desktops mode calmtile first flips splits (side by side
  to stacked and back, fewest first) to find an arrangement in which every learned minimum fits, then tries to
  put one window beside another tile or group of tiles; only when nothing fits, two windows stay side by side without overlapping: the one asking for the largest share of the
  desktop on the left, the other past the right screen edge. With three or more, the one asking for the largest
  share floats where its app had put it. When no workspace has room in parked mode, the window itself floats. A window
  that floated for lack of room tiles again as soon as the others leave enough, at the latest when two windows are
  left; one floated by hand stays floating until `⌃⌥T`.
  The smallest size each app insisted on is kept in `~/.config/calmtile/min-sizes.json` (bundle ids and sizes), so its
  next window gets a tile it fits at once instead of being moved after it was measured. It is only a guess for the
  new window: it never makes one float or leave the workspace. Delete the file while calmtile is not running to forget it.
- **Windows that snap to a grid.** Terminal takes whole character cells, so it comes out a few points off its
  tile. calmtile trims it back into the tile and remembers what it took for that tile size; the neighbours
  take the rest, and the window moves up to the screen edge, so no strip of desktop shows. When a tile changes
  size, the neighbour can move by a few points once more while calmtile measures the new size.
- `passthroughApps`: while one of these is frontmost, calmtile intercepts no key at all. The default is a
  password manager, so nothing calmtile does can get between you and a password field. calmtile's keys
  win over an app's own: in Chrome and Safari `⌘1…9` switch workspaces, not tabs, and in Terminal `⌘1…9` no
  longer pick a window. Put such an app in `passthroughApps` (then none of calmtile's keys work while it is
  frontmost) or rebind the workspace keys. The same goes for `⌘Return` in every app.

**Finding a bundle id:** `osascript -e 'id of app "Calendar"'`.

## 8. Config

`~/.config/calmtile/config.json`, optional. Missing keys fall back to the defaults below. `⌃⌥R` or the
menu item **Reload config** applies changes; `calmtile --print-config` (the binary inside the .app) prints
the effective config. An unknown key or a value of the wrong type is ignored and reported, at launch and on
reload, in an alert and in the log (`config: …`); `--print-config` writes the same lines to stderr.

| Key | Default | Meaning |
|---|---|---|
| `gap` | 4 | pixels between tiles |
| `outerGap` | 6 | pixels between the layout and the screen edge |
| `mainWorkspaces` | 5 | workspaces 1…N on the main display, the rest on a second one (parked mode) |
| `useSpaces` | false | workspaces are real macOS desktops |
| `desktops` | 5 | desktops mode: only workspaces 1…N (1–9); `⌘6`…`⌘9` and `⌘⌥6`…`⌘⌥9` above it are left to the app, and no desktop beyond N is created |
| `removeEmptyDesktops` | false | desktops mode: a desktop left without windows is removed (Mission Control shows for a second) |
| `minTileWidth`, `minTileHeight` | 420, 280 | smallest tile a new window may leave: otherwise it opens on the next workspace (parked mode) or splits another tile (desktops mode); 0 turns the rule off |
| `theme` | `"catppuccin"` | default theme |
| `borderColor` | theme accent | `"#rrggbb"` |
| `borderWidth`, `borderRadius` | 3, 12 | border width and corner radius in points; width 0 = no border |
| `borderFlash` | 0.6 | seconds the border shows after a focus key; 0 = always on |
| `backdrop` | false | a layer in the theme's background colour under the tiled windows, only while the desktop has some: macOS's rounded window corners then show a dark seam, not the wallpaper (the radius itself cannot be changed) |
| `disableFourFingerGestures` | false | the trackpad's four-finger gestures (swipe between desktops, Mission Control, App Exposé, pinch) are off while calmtile runs; three-finger gestures stay. A system setting: the original values are saved in `~/.config/calmtile/gestures-backup.plist` and put back on quit or pause (`calmtile --restore-gestures` does it by hand) |
| `bar` | false | a fixed bar along the top of the main display, as in Omarchy: workspaces on the left (current one bold and underlined, ones with windows bright, empty ones dim; a click goes there), day and time in the middle, battery on the right. The tiles start below it. Not over native fullscreen apps, hidden in Mission Control. With the menu bar set to hide, the bar covers the menu bar macOS slides in at the top edge, so the Apple menu and the status items (calmtile's too) are no longer reachable there: use the launcher (`⌘Space`) for calmtile's actions, "Quit calmtile" among them |
| `stackWhenFull` | false | a window that would push a tile below `minTileWidth` × `minTileHeight` shares the focused one's tile, with tabs above ([stacks](#4-workspaces-in-detail)) |
| `hideBarWhenMirrored` | true | while a display is mirrored (a projector showing the same picture) the bar, the `menuBarBackground` strip and the `menuBarStatus` block go away and the tiles take the bar's room; they come back when mirroring stops. `false` keeps the bar while mirrored |
| `hideMenuBarWhenMirrored` | true | while a display is mirrored, macOS's own menu bar is set to hide (System Settings: "Automatically hide and show the menu bar": Always, and "Show menu bar in full screen" off, which otherwise keeps a black menu bar over an app in full screen), so the tiles and full-screen apps reach the top edge; the setting is put back when mirroring stops or calmtile quits. Your original value is kept in `~/.config/calmtile/menubar-backup.plist` meanwhile and restored at the next start after a crash. Settings that are already so are left alone |
| `hideMenuBarInFullscreen` | true | macOS's "Show menu bar in full screen" is off while calmtile runs, so an app in macOS's own full screen (a video in a browser) has no black menu bar at the top; the pointer at the top edge still slides it in. Put back on quit; your original value is kept in the same `menubar-backup.plist`. `false` leaves the setting to you (and to `hideMenuBarWhenMirrored` while mirrored) |
| `barBackground`, `barForeground` | `"#000000"`, `"#ffffff"` | the bar's colours (Omarchy's black with white text, whatever the theme) |
| `barHeight` | 26 | the bar's height in points (16–60); the text scales with it |
| `backdropColor` | `menuBarBackground`, else theme background | `"#rrggbb"` for the backdrop (unset, it matches the menu bar strip); the colour of your windows' title bars (e.g. `"#ffffff"`) makes the rounded corners hard to see |
| `cornerMasks` | 0 | radius in points (up to 40) of small corners in the backdrop's colour laid over each tile's corners, with `backdrop` on; 0 = off. For apps that paint their own corner instead of leaving it see-through (GTK 4 apps show a light patch there). A corner another window lies over is left alone; hidden while a window is dragged, over a fullscreen window, while paused and in Mission Control. A radius larger than an app's own corner cuts a sliver off it, so start small (about 10) |
| `menuBarBackground` | off | `"#rrggbb"`: a solid colour behind the menu bar of the main display. Since macOS 26 the menu bar has no background and the wallpaper shows through it; with `"#000000"` it sits on calm black. Only while the menu bar is shown and `bar` is off (the bar covers that strip itself) |
| `menuBarStatus` | false | calmtile draws its own status block over the right end of the menu bar: workspace (`▦ 1`), battery, date and time, evenly spaced, on the `menuBarBackground` colour (black without one). It covers every status item, the Control Center icon among them, which macOS 26 does not let you remove. On every desktop. A click on the workspace opens calmtile's menu; on battery, date and time it goes through to the status item underneath. Not with `bar` on, over a fullscreen app, over a game whose window covers the menu bar, or in Mission Control |
| `menuBarStatusQuiet` | false | the status block shows only the workspaces as dots (the bar is the one shown, faint dots have no windows, an outlined bar is a free workspace), date and time. The battery appears from 20 %, unless it charges, and a `systemStatus` figure when it turns orange or red. A click on the dots opens calmtile's menu |
| `systemStatus` | `[]` | how busy the Mac is, any of `"cpu"`, `"gpu"`, `"memory"`, `"disk"`: drawn at the left end of the `menuBarStatus` block, read every 5 seconds (disk space every minute). `cpu` is the share of all cores in use, orange from 90 %; `gpu` is how busy the graphics processor is as its driver reports it (the busiest one if there are several), orange from 90 %; `memory` is Activity Monitor's "Memory Used" as a share of the installed memory, orange or red by macOS's memory pressure and not by the share, which is high on any Mac in use; `disk` is the free space as Finder counts it, orange below 10 % and red below 5 %. A click on the figures opens "This Mac", which is also a section of calmtile's menu: load, memory pressure, swap, disk, temperature and a way to Activity Monitor. The menu section works without `menuBarStatus`, the figures in the menu bar do not |
| `mouseModifier` | `"cmd-alt"` | modifier for mouse move and resize, `""` = off |
| `scratchpadApp` | `"Terminal"` | app opened by `⌃⌥Q` on an empty scratchpad |
| `exitFullscreen` | true | a window that enters macOS's own fullscreen (the green button) leaves it again and is tiled |
| `fullscreenApps` | Claude Desktop, the common browsers, VLC, IINA, QuickTime Player, TV | bundle ids whose native fullscreen is kept; your own list replaces this one |
| `spotlightAppsOnly` | false | restrict the system Spotlight to applications while running (section 9) |
| `floatApps` | System Settings, Calculator, Activity Monitor, Archive Utility, preference pane previews | bundle ids that float |
| `tileFixedApps` | iOS Simulator | bundle ids whose fixed-size windows tile instead of floating |
| `floatTitles` | VLC playlist/inspector/controller/equalizer/effects/messages windows, Chrome DevTools | `{"bundle id": ["word", …]}` |
| `ignoreApps` | system alert and authentication helpers | bundle ids never touched |
| `passthroughApps` | `["com.dashlane.dashlanephonefinal"]` | bundle ids with all keys left alone |
| `bindings` | the keys of section 3 | `{"combo": "action"}`; `""` removes a default |

Combos are written as modifiers and a key joined by `-`: `cmd`/`super`, `alt`/`opt`/`option`, `ctrl`,
`shift`, then one of `a`–`z`, `0`–`9`, `left right up down`, `return tab space escape delete`, `minus
equal comma period slash semicolon quote backslash backtick leftbracket rightbracket`. Keys are physical
ANSI positions, so a binding means the same key on every layout. A bare key without modifier is never bound.

Actions: `workspace N`, `move-to-workspace N`, `focus <left|right|up|down>`, `swap <dir>`, `resize <dir>`,
`resize-grow`, `resize-shrink`, `toggle-float`, `toggle-workspace-float`, `toggle-fullscreen`, `toggle-split`, `balance`, `stack-next`,
`close`, `back-and-forth`, `move-workspace-to-monitor`, `scratchpad`, `move-to-scratchpad`, `launcher`,
`app-launcher`, `theme <name>`, `theme-next`, `reload`, `pause`, `open <App name>`, `new-window <App name>`.

`new-window` opens a new window of the app on the current workspace on every press and never switches to
another desktop. A running app is not activated for it: calmtile presses the app's menu item on `⌘N`, which
in some apps is not a window at all (a new message, a new playlist). `open` goes to a window the app already
has on this workspace and only asks for a new one when it has none here. Terminal always gets a new window.

A list given in the config, and `floatTitles`, replaces its default instead of adding to it, so repeat the
default entries you want to keep (above all the password manager in `passthroughApps`). `bindings` is merged
with the defaults.

Example:

```json
{
  "gap": 0,
  "outerGap": 0,
  "useSpaces": true,
  "theme": "nord",
  "passthroughApps": ["com.dashlane.dashlanephonefinal", "com.apple.Terminal"],
  "bindings": { "cmd-alt-return": "open Safari", "cmd-space": "" }
}
```

## 9. Spotlight: applications only (system setting)

`"spotlightAppsOnly": true` (or the menu item **Spotlight: applications only**) makes the system Spotlight
list only applications while calmtile runs. This changes `orderedItems` in `com.apple.Spotlight`, the same
list as System Settings → Spotlight → Search Results, so: the current list is saved once to
`~/.config/calmtile/spotlight-backup.plist` and never overwritten; every category except applications is
switched off and the Spotlight process is restarted; the original is restored on quit (menu, `SIGTERM`,
`SIGINT`, `SIGHUP`), on pause and when the option is switched off. After a crash the next start, or
`calmtile --restore-spotlight`, restores it from the backup. Off by default, because the `⌘Space` launcher
does the job without touching the system.

## 10. Troubleshooting

**A hotkey does nothing.**

- An app holds secure keyboard entry (a password field, a password manager, Terminal's "Secure Keyboard
  Entry"). macOS delivers keys to no hotkey tool at all; calmtile's menu then says so and names the app.
  Hotkeys return when it ends.
- A `passthroughApps` app is frontmost: by design.
- Another hotkey tool (AeroSpace, yabai, Karabiner, Raycast) started after calmtile and sees the key first.
  Run one.
- Tiling is paused (`▦ ⏸`): `⌃⌥P` resumes.
- In desktops mode a desktop is being created: the switch follows within a second.
- `⌘6…9` in desktops mode: above `desktops` (5) the keys are left to the app on purpose.

**The Apple menu or calmtile's menu cannot be reached.** The bar covers the hidden menu bar (section 4).
Use the launcher for calmtile's actions, or set `"bar": false` and press `⌃⌥R`. The `▦ ⏸` sign above
is in that menu bar too.

**A window stays smaller or larger than its tile.** Larger: the app's minimum size, see section 7; the
neighbours should have made room, and in parked mode the window moves to a workspace with room. A few
pixels smaller: the app snaps to its own grid (Terminal to character cells) and the neighbours take the rest.
A strip narrower than one cell stays only where nothing can take it: the window is alone in that direction, or
its neighbour snaps as well. More than that, or elsewhere: calmtile places it again until it matches; if it never does, the app refuses
Accessibility moves (look for `set ->` codes other than 0 in the debug log).

**A binding does nothing.** Look in the log: `config: …` names keys and values that were ignored, and an
`open` binding whose app name matches no application logs `open …: no application of that name`.

**A window floats that should tile.** It is not a standard window, cannot be resized, matches a
`floatTitles` word, or its app is in `floatApps`. `⌃⌥T` tiles it for this session; the config rule decides
the next time.

**Windows flash at their own size before they are tiled.** Expected to a small degree: the app draws its
first frame before calmtile can move it, and there is no way to keep it from being drawn. A window opened
with a calmtile key is sent to its tile as soon as it exists, so you see at most the start of macOS's
opening animation; a window opened any other way takes a little longer.

**The focus border is drawn around nothing.** It follows the focused window; if that window is on another
desktop (desktops mode) it hides. Report it if it stays.

**A hotkey came late or not at all.** A call into an app gives up after 150 ms, and a key waits at most
0.25 s for the main thread before the key tap decides on its own; an app whose calls keep timing out is left
alone for a few seconds (`app … did not answer … left alone` in the log) and its windows keep their last
known state. A key that could not be handled for more than a second is dropped instead of running late
(`hotkey … dropped`), and of several waiting workspace keys only the last one runs.

**Presenting on a projector.** With the defaults nothing needs to be done:

1. Start calmtile first, then plug in the projector and set System Settings → Displays to mirror. About a
   second later calmtile's bar, the `menuBarBackground` strip and the `menuBarStatus` block are gone, macOS's
   menu bar hides (also over apps in full screen), and the tiles reach the top edge. The log says
   `displays mirrored` and `menu bar: hidden while mirrored`.
2. Full screen as you like: `⌥F` keeps the window on its workspace, so `⌘1…9` and back work, but the app's
   own toolbar stays (Chrome's tabs). macOS's full screen (`⌃⌘F`, a YouTube video) shows only the page, in a
   Space of its own: `⌘1…9` leaves it, and the key of the workspace it was entered from goes back (with
   real desktops; otherwise `⌘Tab` to the app). Four-finger swipes are off while calmtile runs.
3. Unplug the projector or stop mirroring: everything comes back by itself (`displays no longer mirrored`,
   `menu bar: restored`).

If something still shows at the top:

- The menu bar slides in while the pointer touches the top edge: macOS does that with any hidden menu bar.
  Move the pointer away.
- Quitting calmtile restores your own menu bar settings at once, also while mirrored: keep it running
  during the talk (`▦` in the menu bar, or `pgrep -l calmtile`).
- The log has no `menu bar: hidden while mirrored`: `"hideMenuBarWhenMirrored": false` in the config, or the
  menu bar already hid (then it is left alone).
- A thick black band at the top and bottom of the Mac's own screen only: the Mac's screen has another shape
  than the projector's 16:9 picture. The projector shows the full picture; nothing to fix.
- After a crash during the talk the menu bar stays hidden until calmtile starts again without mirroring,
  which restores it from `~/.config/calmtile/menubar-backup.plist`.

**Log.** `~/Library/Logs/calmtile.log`: actions, permission state, desktop re-homings, the window count
(at most once a minute), and every step of the loop that took long, with the app it waited on. Window
titles are never written. `CALMTILE_DEBUG=1` in the environment adds placements with frames and a profile
line every 20 ticks (see docs/development.md).

## 11. Undo everything

- **Pause:** `⌃⌥P` or the menu item. Windows stay where they are; nothing is intercepted except `⌃⌥P`.
- **Quit:** the menu item **Quit calmtile** (`⌘Q` in the menu), or the action of that name in the launcher. The Spotlight setting, the
  four-finger gestures and the menu bar settings (`hideMenuBarInFullscreen`, `hideMenuBarWhenMirrored`) are restored. Parked windows stay parked at the corner until you move them; the easiest way is to start
  calmtile again and press `⌘1…9`, or to drag them back.
- **Login item:** the menu item **Start at login** (`calmtile --uninstall-login`).
- **Settings and state:** `~/.config/calmtile/` (config, theme, desktop numbers, launcher usage, Spotlight,
  gesture and menu bar backups) and
  `~/Library/Logs/calmtile.log`. Delete them and calmtile starts from the defaults.
- **Permissions:** remove calmtile under System Settings → Privacy & Security → Accessibility and Input
  Monitoring.
- **The app:** delete `~/Applications/calmtile.app`.

## 12. Command-line switches

Run through the binary inside the bundle (`~/Applications/calmtile.app/Contents/MacOS/calmtile`) or, for
anything that needs the Accessibility grant, through `open -g -n -a ~/Applications/calmtile.app --args …`:

| Switch | Does |
|---|---|
| `--print-config` | print the effective config as JSON |
| `--install-login`, `--uninstall-login` | write or remove the LaunchAgent |
| `--restore-spotlight` | put the Spotlight categories back from the backup |
| `--apply-spotlight` | switch Spotlight to applications only once, as `spotlightAppsOnly` does (test aid; undo with `--restore-spotlight`) |
| `--dump-menu-extras` | the app and place of every status item in the menu bar; never the title |
| `--dump-windows` | one line per window of every app: role, subrole, resizable, buttons, size; never the title |
| `--post-key <combo>` | synthesize a key press for the running instance (test aid) |
| `--post-drag x0 y0 x1 y1` | synthesize a left-button drag (test aid) |
| `--remove-desktop N`, `--dump-dock`, `--probe-switch N`, `--probe-hotkey-switch N [--delay s] [--restore-after s]` | desktops-mode test aids, see [development.md](development.md) |
