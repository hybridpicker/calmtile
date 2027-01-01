import CoreGraphics
import Foundation
import CalmCore

var failures = 0
var checks = 0

func check(_ ok: Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !ok {
        failures += 1
        print("FAIL (line \(line)): \(what)")
    }
}

func frame(_ p: Placement?) -> CGRect? {
    if case .frame(let r)? = p { return r }
    return nil
}

func isHidden(_ p: Placement?) -> Bool {
    if case .hidden? = p { return true }
    return false
}

let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
func makeEngine() -> Engine {
    let e = Engine(monitors: [Monitor(id: 0, frame: screen)])
    e.gap = 8
    e.outerGap = 8
    return e
}

// 1. one window fills the screen minus the outer gap
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    check(frame(e.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "single window fills area")
}

// 2. dwindle: second window goes right, third splits the focused (right) one top/bottom
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.windowAppeared(3, floating: false)
    let p = e.plan()
    guard let f1 = frame(p[1]), let f2 = frame(p[2]), let f3 = frame(p[3]) else {
        check(false, "three frames exist")
        exit(1)
    }
    check(f1.minX == 8 && f2.minX > f1.maxX, "window 2 sits right of 1")
    check(f1.height == 1064, "window 1 keeps full height")
    check(f2.minY < f3.minY && f2.width == f3.width, "window 3 stacks under 2 (longer side of 2 is height)")
    check(!f1.intersects(f2) && !f2.intersects(f3) && !f1.intersects(f3), "no overlap")
    check(f2.minY - 8 >= 0 && f3.maxY <= 1072, "stays inside outer gap")
}

// 3. new window splits the FOCUSED one, not the last
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.setFocused(1)
    e.windowAppeared(3, floating: false)
    let p = e.plan()
    let f1 = frame(p[1])!, f3 = frame(p[3])!, f2 = frame(p[2])!
    check(f1.width == f3.width && f1.minY < f3.minY, "3 stacked below 1 after focusing 1")
    check(f2.minX > f1.maxX, "2 untouched on the right")
}

// 4. closing gives the space to the sibling
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.windowGone(2)
    check(frame(e.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "sibling takes over")
    check(e.focused == 1, "focus falls back to 1")
}

// 5. directional focus and swap
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.windowAppeared(3, floating: false)   // 1 | (2 over 3), focus on 3
    check(e.focus(.up) && e.focused == 2, "focus up from 3 -> 2")
    check(e.focus(.left) && e.focused == 1, "focus left from 2 -> 1")
    check(!e.focus(.left), "nothing left of 1")
    check(e.focus(.right), "focus right again")
    e.setFocused(1)
    let before = frame(e.plan()[1])!
    e.swap(.right)
    check(frame(e.plan()[1])! != before, "swap moved window 1")
    check(frame(e.plan()[2])! == before || frame(e.plan()[3])! == before, "neighbour took its place")
}

// 6. workspaces: switching hides, restoring shows again
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.switchWorkspace(2)
    check(isHidden(e.plan()[1]) && isHidden(e.plan()[2]), "ws1 windows hidden on ws2")
    e.windowAppeared(3, floating: false)
    check(frame(e.plan()[3]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "new window on ws2 fills screen")
    check(e.workspaceOf(3) == 2, "window 3 belongs to ws2")
    e.switchWorkspace(1)
    check(frame(e.plan()[1]) != nil && isHidden(e.plan()[3]), "back on ws1")
    check(e.focused == 2, "focus restored to last focused window of ws1")
    e.backAndForth()
    check(e.currentWorkspace == 2 && e.focused == 3, "back-and-forth returns to ws2")
}

// 7. move focused window to another workspace
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.moveFocused(toWorkspace: 3)
    check(e.workspaceOf(2) == 3, "2 moved to ws3")
    check(isHidden(e.plan()[2]), "2 hidden (ws3 not visible)")
    check(frame(e.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "1 grows back")
    check(e.focused == 1, "focus follows to remaining window")
}

// 8. fullscreen covers the monitor, toggling restores
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.toggleFullscreen()
    check(frame(e.plan()[2]) == screen, "fullscreen = whole monitor")
    e.toggleFullscreen()
    check(frame(e.plan()[2]) != screen, "fullscreen off")
}

// 9. floating windows leave the tree and return
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.toggleFloating()
    check(e.isFloating(2), "2 floating")
    check(frame(e.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "1 takes the whole area")
    check(frame(e.plan()[2]) != nil, "floating keeps a frame")
    e.toggleFloating()
    check(!e.isFloating(2) && frame(e.plan()[2])!.width < 1904, "2 tiled again")
}

// 9b. a free workspace: windows float where they are, new ones are left alone, the layout comes back
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    let tiled = e.plan()
    e.toggleWorkspaceFree()
    check(e.isFree(1) && e.isFloating(1) && e.isFloating(2), "free workspace: every window floats")
    check(frame(e.plan()[1]) == frame(tiled[1]) && frame(e.plan()[2]) == frame(tiled[2]), "free: windows stay where they were")
    check(e.tiledFrames().isEmpty && e.nextTile() == nil, "free: nothing tiled")
    let moved = CGRect(x: 300, y: 200, width: 700, height: 500)
    e.noteFloatFrame(1, moved)
    check(frame(e.plan()[1]) == moved, "free: a moved window keeps its place")
    e.windowAppeared(3, floating: false)
    check(e.plan()[3] == nil, "free: a new window is left where the app put it")
    e.switchWorkspace(2)
    check(!e.isFree(2), "the free mode belongs to one workspace")
    e.switchWorkspace(1)
    check(frame(e.plan()[1]) == moved, "free: the place survives a workspace switch")
    e.toggleWorkspaceFree()
    let back = e.plan()
    check(!e.isFree(1) && !e.isFloating(1), "arranged again")
    check(frame(back[1]) != moved && frame(back[3]) != nil, "arranged: the old window and the new one tile")
    check(e.tiledFrames().count == 3, "arranged: three tiles")
}

// 10. two monitors: workspaces 6-9 live on the second one, both visible at once
do {
    let second = CGRect(x: 1920, y: 0, width: 1440, height: 900)
    let e = Engine(monitors: [Monitor(id: 0, frame: screen), Monitor(id: 1, frame: second)])
    e.windowAppeared(1, floating: false)
    e.switchWorkspace(6)
    e.windowAppeared(2, floating: false)
    let p = e.plan()
    check(frame(p[1]) != nil, "ws1 still visible on monitor 0")
    check(frame(p[2])!.minX >= 1920, "ws6 window on monitor 1")
    e.setMonitors([Monitor(id: 0, frame: screen)])
    check(frame(e.plan()[2])!.maxX <= 1920, "unplugging moves ws6 onto the remaining monitor")
}

// 11. resize moves the divider
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.setFocused(1)
    let w = frame(e.plan()[1])!.width
    e.resize(.right)
    check(frame(e.plan()[1])!.width > w, "divider moved right")
}

// 12. mouse: dragging a divider and dropping a window on another
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.setFocused(1)
    let w = frame(e.plan()[1])!.width
    e.resizeBy(dx: 100, dy: 0)
    check(abs(frame(e.plan()[1])!.width - (w + 100)) <= 2, "dx of 100 px moves the divider by 100 px")
    e.resizeBy(dx: 0, dy: 50)
    check(frame(e.plan()[1])!.height == 1064, "dy without a vertical split changes nothing")
    let a = frame(e.plan()[1])!
    let b = frame(e.plan()[2])!
    e.swapWindows(1, 2)
    check(frame(e.plan()[1])! == b && frame(e.plan()[2])! == a, "swapWindows exchanges the tiles")
}

// 13. activate switches to the workspace of the window
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.moveFocused(toWorkspace: 2)           // window 2 -> ws2
    check(e.windows(in: 1) == [1] && e.windows(in: 2) == [2], "windows listed per workspace")
    e.activate(2)
    check(e.currentWorkspace == 2 && e.focused == 2, "activate switches workspace and focuses")
    check(frame(e.plan()[2]) != nil && isHidden(e.plan()[1]), "activated window visible, other hidden")
    e.activate(1)
    check(e.currentWorkspace == 1 && e.focused == 1, "activate back")
}

// 14. launcher matching and themes
do {
    check(fuzzyScore("", "Safari") == 0, "empty query matches")
    check(fuzzyScore("sfr", "Safari") != nil, "subsequence matches")
    check(fuzzyScore("xyz", "Safari") == nil, "missing letters do not match")
    check(fuzzyScore("saf", "Safari")! > fuzzyScore("saf", "Microsoft Access Forms")!, "prefix beats scattered match")
    check(fuzzyScore("ff", "Final Fantasy")! > fuzzyScore("ff", "Offline")!, "word starts score higher")
    // Ranking over real application names: the best placement counts, and so do CamelCase word starts.
    let apps = ["TextEdit", "Microsoft Edge", "Google Chrome", "LibreMetronome", "Calculator", "Calendar",
                "Activity Monitor", "App Store", "Terminal", "Mail", "Maps", "Messages", "Music", "Safari",
                "System Settings", "Xcode", "Visual Studio Code", "Preview", "Photos", "Firefox Developer Edition",
                "Image Capture", "Logic Pro"]
    func top(_ q: String) -> String? {
        return apps.compactMap { a in fuzzyScore(q, a).map { (a, $0) } }.max { $0.1 < $1.1 }?.0
    }
    check(fuzzyScore("ed", "TextEdit")! > fuzzyScore("ed", "Microsoft Edge")!, "'ed' finds the Ed of TextEdit")
    check(top("ed") == "TextEdit", "'ed' ranks TextEdit first")
    check(top("lm") == "LibreMetronome", "'lm' takes the CamelCase start of Metronome")
    check(top("gc") == "Google Chrome", "acronym 'gc' keeps Google Chrome first")
    check(top("ss") == "System Settings", "acronym 'ss' beats the double s of Messages")
    check(top("vsc") == "Visual Studio Code", "three-word acronym")
    check(top("am") == "Activity Monitor", "'am' is Activity Monitor")
    check(top("term") == "Terminal", "prefix")
    check(top("xc") == "Xcode", "short prefix")
    check(top("safari") == "Safari", "whole name")
    check(fuzzyScore("cal", "Calendar")! > fuzzyScore("cal", "Image Capture") ?? Int.min, "prefix beats a scattered match")
    check(fuzzyScore("mail", "Mail")! > fuzzyScore("mail", "Mailchimp")!, "shorter text wins an equal match")
    check(fuzzyScore("tdx", "TextEdit") == nil, "order matters")
    // Usage only breaks ties: it never lifts a worse match.
    let often = LauncherRank(score: 40, uses: 9, kind: 2, title: "Microsoft Edge")
    let rare = LauncherRank(score: 47, uses: 0, kind: 2, title: "TextEdit")
    check(ranksBefore(rare, often), "a better match beats a more used app")
    check(ranksBefore(LauncherRank(score: 40, uses: 3, kind: 2, title: "Maps"), LauncherRank(score: 40, uses: 1, kind: 2, title: "Mail")),
          "between equal matches the more used app comes first")
    check(ranksBefore(LauncherRank(score: 0, uses: 0, kind: 2, title: "calendar"), LauncherRank(score: 0, uses: 0, kind: 2, title: "Maps")),
          "without usage the title decides, ignoring case")
    check(ranksBefore(LauncherRank(score: 0, uses: 0, kind: 0, title: "z"), LauncherRank(score: 0, uses: 0, kind: 2, title: "a")),
          "windows before applications at equal score")
    check(Set(Theme.all.map { $0.name }).count == Theme.all.count, "theme names are unique")
    check(Theme.all.allSatisfy { [$0.background, $0.foreground, $0.accent].allSatisfy { $0.count == 7 && $0.hasPrefix("#") } }, "theme colours are #rrggbb")
    check(Theme.after(Theme.all.last!.name) == Theme.all[0], "theme-next wraps")
    check(Theme.named("Nord")?.name == "nord", "theme lookup ignores case")
}

// 15. scratchpad
do {
    let e = makeEngine()
    check(!e.toggleScratchpad(), "empty scratchpad toggles nothing")
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.setFocused(2)
    e.moveFocusedToScratchpad()
    check(isHidden(e.plan()[2]) && e.workspaceOf(2) == 0, "scratchpad window is hidden")
    check(frame(e.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "the other window takes the space")
    check(e.focused == 1, "focus returns to the remaining window")
    check(e.toggleScratchpad() && frame(e.plan()[2]) != nil && e.focused == 2, "toggle shows and focuses it")
    check(frame(e.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "tiles are not disturbed while shown")
    check(e.toggleScratchpad() && isHidden(e.plan()[2]) && e.focused == 1, "toggle hides it again")
    e.toggleScratchpad()
    e.moveFocusedToScratchpad()
    check(e.workspaceOf(2) == 1 && e.isFloating(2) && frame(e.plan()[2]) != nil, "a shown scratchpad window returns to the workspace")
    e.moveToScratchpad(1)
    e.windowGone(1)
    check(!e.toggleScratchpad(), "a closed scratchpad window is forgotten")
}

// minimum tile size: windows that would not fit float instead of being squeezed
do {
    let e = makeEngine()   // 1920x1080
    for id in 1...8 { e.windowAppeared(WindowID(id), floating: false) }
    let tiled = e.tiledFrames()
    check(tiled.values.allSatisfy { $0.width >= 420 && $0.height >= 280 }, "no tile below the minimum size")
    check(tiled.count == 4 && e.workspaceOf(8) == 2 && e.currentWorkspace == 2, "the overflow window opens on the next workspace")
    let f = makeEngine()
    f.windowAppeared(1, floating: false)
    f.windowAppeared(2, floating: false)
    f.floatTooBig(2, actual: CGSize(width: 900, height: 700))
    check(f.isFloating(2) && frame(f.plan()[2])?.size == CGSize(width: 900, height: 700), "a too-big window floats at its own size")
    check(frame(f.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "the other window gets the whole area back")
    let g = makeEngine()
    g.windowAppeared(1, floating: false)
    g.windowAppeared(2, floating: false)
    g.noteMinSize(1, want: CGSize(width: 944, height: 1064), got: CGSize(width: 1200, height: 1064))
    let g1 = frame(g.plan()[1])!, g2 = frame(g.plan()[2])!
    check(g1.width >= 1200 && g1.maxX <= g2.minX, "a window with a minimum width gets it and the neighbour shrinks")
    g.noteMinSize(2, want: g2.size, got: CGSize(width: 1200, height: g2.height))
    check(g.workspaceOf(2) == 2 && g.currentWorkspace == 2 && isHidden(g.plan()[1]) && frame(g.plan()[2]) != nil, "minimums that cannot both fit send one window to the next workspace")
}

// relocate: a window moved to another desktop by macOS changes workspace without switching
do {
    let e = makeEngine()
    e.allowOverflow = false
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.relocate(2, to: 3)
    check(e.workspaceOf(2) == 3 && e.currentWorkspace == 1, "relocate re-homes without switching")
    check(frame(e.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "the remaining window takes the area")
    let f = makeEngine()
    f.allowOverflow = false
    for id in 1...8 { f.windowAppeared(WindowID(id), floating: false) }
    check(f.currentWorkspace == 1 && f.windows(in: 1).count == 8, "no overflow to another workspace when disabled")
    let tiles = Array(f.tiledFrames().values)
    check(tiles.count == 8, "without overflow every window tiles, however small (Hyprland)")
    check(tiles.allSatisfy { $0.width > 0 && $0.height > 0 }, "tiles keep a size")
    check(!tiles.enumerated().contains { i, a in tiles.dropFirst(i + 1).contains { a.intersects($0) } }, "tiles never overlap")
    // A window that opened on another desktop (window server says so) joins that workspace without becoming focused.
    let g = makeEngine()
    g.allowOverflow = false
    g.windowAppeared(1, floating: false)
    g.windowAppeared(2, floating: false, workspace: 3)
    check(g.workspaceOf(2) == 3 && g.currentWorkspace == 1 && g.focused == 1, "a window of another desktop is homed there, focus stays")
    check(frame(g.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "the current workspace is not disturbed")
    g.switchWorkspace(3)
    check(g.focused == 2 && frame(g.plan()[2]) != nil, "switching there focuses it")
}

// resize smart grows/shrinks the focused window along its split
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.setFocused(1)
    let w0 = frame(e.plan()[1])!.width
    e.resizeSmart(grow: true)
    check(frame(e.plan()[1])!.width > w0, "smart grow widens the first window")
    e.setFocused(2)
    let w1 = frame(e.plan()[2])!.width
    e.resizeSmart(grow: false)
    check(frame(e.plan()[2])!.width < w1, "smart shrink narrows the second window")
}

// monitors: workspaces 6-9 fall back to the main display, hot-plug moves them, workspace can move by hand
do {
    let m0 = Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
    let m1 = Monitor(id: 1, frame: CGRect(x: 1000, y: 0, width: 1000, height: 800))
    let e = Engine(monitors: [m0])
    e.switchWorkspace(7)
    e.windowAppeared(1, floating: false)
    check(frame(e.plan()[1])!.maxX <= 1000, "workspace 7 falls back to the main display")
    e.setMonitors([m0, m1])
    check(frame(e.plan()[1])!.minX >= 1000, "workspace 7 moves to the second display when it appears")
    e.setMonitors([m0])
    check(frame(e.plan()[1])!.maxX <= 1000, "unplugging returns it to the main display")
    e.setMonitors([m0, m1])
    e.moveWorkspaceToNextMonitor()
    check(frame(e.plan()[1])!.minX < 1000, "move-workspace-to-monitor wraps to the first display")
    e.setMonitors([m0])
    e.setMonitors([m0, m1])
    check(frame(e.plan()[1])!.minX < 1000, "the manual monitor choice survives hot-plug")
    let f = Engine(monitors: [m0, m1])
    f.switchWorkspace(6)
    f.windowAppeared(9, floating: true, frame: CGRect(x: 1200, y: 100, width: 400, height: 300))
    f.setMonitors([m0])
    check(frame(f.plan()[9])!.intersects(m0.frame), "a floating window of an unplugged display is brought back")
}

// Spotlight categories
do {
    let fresh = SpotlightCategories.appsOnly(from: nil)
    check(fresh.filter { $0.enabled }.map { $0.name } == ["APPLICATIONS"], "apps-only enables only applications")
    check(fresh.count == SpotlightCategories.defaults.count, "apps-only from absent key lists all defaults")
    let custom = [SpotlightCategory(name: "DOCUMENTS", enabled: true), SpotlightCategory(name: "APPLICATIONS", enabled: false)]
    let r = SpotlightCategories.appsOnly(from: custom)
    check(r.map { $0.name } == ["DOCUMENTS", "APPLICATIONS"] && r[1].enabled && !r[0].enabled, "order kept, applications forced on")
    check(SpotlightCategories.appsOnly(from: [SpotlightCategory(name: "PDF", enabled: true)]).first?.name == "APPLICATIONS", "applications added when missing")
    check(SpotlightCategories.parse(SpotlightCategories.plist(custom)) == custom, "plist round trip")
}

// pixel-exact tiles: random insert/remove/resize/flip sequences on several monitors, fractional ones too
do {
    var seed: UInt64 = 0x5eed
    func rnd(_ n: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int((seed >> 33) % UInt64(n))
    }
    func integral(_ r: CGRect) -> Bool {
        return [r.minX, r.minY, r.width, r.height].allSatisfy { $0 == $0.rounded() }
    }
    func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let w = min(a.maxX, b.maxX) - max(a.minX, b.minX), h = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return w > 0 && h > 0 ? w * h : 0
    }
    let areas = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 64.5, y: 24, width: 1375.5, height: 875.25),
                 CGRect(x: 1440, y: -200, width: 2560, height: 1415), CGRect(x: 0, y: 0, width: 1001, height: 777)]
    for area in areas {
        for (gap, outer, minTile) in [(CGFloat(0), CGFloat(0), CGSize.zero), (8, 8, .zero), (7.5, 3.25, .zero),
                                      (0, 0, CGSize(width: 420, height: 280)), (8, 8, CGSize(width: 420, height: 280))] {
            let e = Engine(monitors: [Monitor(id: 0, frame: area)])
            e.gap = gap
            e.outerGap = outer
            e.allowOverflow = false
            e.minTile = minTile
            let inner = Monitor.aligned(area.insetBy(dx: outer, dy: outer))
            var ids = [WindowID](), next: WindowID = 1
            var notIntegral = 0, overlapping = 0, outside = 0, unfilled = 0, noNeighbour = 0
            for _ in 0..<300 {
                let r = rnd(10)
                if r < 4 || ids.isEmpty {
                    if ids.count < 12 { e.windowAppeared(next, floating: false); ids.append(next); next += 1 }
                } else if r < 6 {
                    let i = rnd(ids.count)
                    e.windowGone(ids[i])
                    ids.remove(at: i)
                } else if r < 8 {
                    e.setFocused(ids[rnd(ids.count)])
                    e.resize([Direction.left, .right, .up, .down][rnd(4)])
                } else {
                    e.setFocused(ids[rnd(ids.count)])
                    e.toggleSplit()
                }
                let tiles = e.tiledFrames()
                let list = Array(tiles.values)
                notIntegral += list.filter { !integral($0) }.count
                outside += list.filter { !inner.contains($0) }.count
                for i in 0..<list.count { for j in (i + 1)..<list.count where overlap(list[i], list[j]) > 0 { overlapping += 1 } }
                guard gap == 0, !list.isEmpty else { continue }
                if list.reduce(0, { $0 + $1.width * $1.height }) != inner.width * inner.height { unfilled += 1 }
                for (id, f) in tiles {
                    for (d, inside) in [(Direction.left, f.minX > inner.minX), (.right, f.maxX < inner.maxX),
                                        (.up, f.minY > inner.minY), (.down, f.maxY < inner.maxY)] where inside {
                        if Engine.neighbor(of: id, in: tiles, direction: d) == nil { noNeighbour += 1 }
                    }
                }
            }
            let what = "\(Int(area.width))x\(Int(area.height)) gap \(gap)/\(outer) min \(Int(minTile.width))"
            check(notIntegral == 0, "\(what): every tile is on whole points (\(notIntegral) not)")
            check(overlapping == 0, "\(what): tiles never overlap (\(overlapping) pairs)")
            check(outside == 0, "\(what): tiles stay inside the area (\(outside) outside)")
            check(unfilled == 0, "\(what): with no gap the tiles fill the area (\(unfilled) steps not)")
            check(noNeighbour == 0, "\(what): with no gap every inner edge has a neighbour (\(noNeighbour) missing)")
        }
    }
    check(Monitor.aligned(CGRect(x: 64.5, y: 24.25, width: 1375.5, height: 875.5)) == CGRect(x: 65, y: 25, width: 1375, height: 874),
          "a fractional area shrinks to whole points")
}

// fixed-size windows (tileFixedApps): a tile of their own size, the neighbours get the rest
do {
    let e = makeEngine()   // area 1904 x 1064 at (8, 8), gap 8
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false, fixedSize: CGSize(width: 410, height: 880))
    let f1 = frame(e.plan()[1]), f2 = frame(e.plan()[2])
    check(f2?.size == CGSize(width: 410, height: 880), "a fixed-size window's tile is its own size")
    check(f2?.minY == 8 && f2?.maxX == 1912, "it sits at the top-left corner of the space it was given")
    check(f1?.width == 1904 - 8 - 410 && f1?.height == 1064, "the neighbour takes all the width it cannot use")
    e.setFocused(1)
    e.windowAppeared(3, floating: false)   // splits window 1
    let p = e.plan()
    check(frame(p[2])?.size == CGSize(width: 410, height: 880), "it keeps its size when its neighbour splits")
    let tiles = [1, 3, 2].compactMap { frame(p[WindowID($0)]) }
    check(tiles.count == 3 && !tiles[0].intersects(tiles[1]) && !tiles[0].intersects(tiles[2]) && !tiles[1].intersects(tiles[2]),
          "no overlap with a fixed-size window")
    e.setFixedSize(2, CGSize(width: 880, height: 410))   // the device rotated
    check(frame(e.plan()[2])?.size == CGSize(width: 880, height: 410), "the tile follows a new size")
    e.windowGone(2)
    check(max(frame(e.plan()[1])?.maxX ?? 0, frame(e.plan()[3])?.maxX ?? 0) == 1912, "after it closes the others share the full width again")
    check(e.fixedSize(of: 2) == nil, "its size is forgotten when it closes")
    e.windowAppeared(4, floating: true, fixedSize: CGSize(width: 300, height: 300))
    check(e.fixedSize(of: 4) == nil, "a floating window keeps no fixed tile size")
}

// a new window next to a focused fixed-size one goes where the free space is, not into the strip under it
do {
    let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))])
    e.gap = 0
    e.outerGap = 0
    e.allowOverflow = false
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false, fixedSize: CGSize(width: 410, height: 880))   // focused now
    e.windowAppeared(3, floating: false)
    let p = e.plan()
    let f2 = frame(p[2]), f3 = frame(p[3])
    check(f2?.size == CGSize(width: 410, height: 880), "the fixed-size window keeps its size")
    check((f3?.height ?? 0) == 900 && (f3?.width ?? 0) >= 300, "the new window gets the width beside it, full height")
    // a minimum that cannot fit: the window floats where the app had put it, not at the size it was squeezed to
    e.noteMinSize(3, want: f3?.size ?? .zero, got: CGSize(width: 2000, height: 900), natural: { _ in CGRect(x: 100, y: 50, width: 656, height: 422) })
    check(e.isFloating(3) && frame(e.plan()[3]) == CGRect(x: 100, y: 50, width: 656, height: 422),
          "a window that has to float goes back to its own frame")
}

// minimum sizes that do not fit the first arrangement: flip splits instead of floating a window
do {
    let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))])
    e.gap = 0
    e.outerGap = 0
    e.allowOverflow = false
    for id in 1...4 { e.windowAppeared(UInt32(id), floating: false) }   // 1 | (2 over (3 | 4))
    let small = CGSize(width: 100, height: 100)
    e.noteMinSize(3, want: small, got: CGSize(width: 515, height: 100))
    e.noteMinSize(4, want: small, got: CGSize(width: 500, height: 100))
    e.noteMinSize(1, want: small, got: CGSize(width: 600, height: 100))
    let p = e.plan()
    let fs = (1...4).compactMap { frame(p[UInt32($0)]) }
    check(fs.count == 4 && (1...4).allSatisfy { !e.isFloating(UInt32($0)) }, "four windows with large minimums all stay tiled")
    check(fs.count == 4 && (fs[0].width >= 600 && fs[2].width >= 515 && fs[3].width >= 500), "every tile gets its minimum width")
    var overlap = false
    for i in 0..<fs.count { for j in (i + 1)..<fs.count where fs[i].intersection(fs[j]).width > 0.5 && fs[i].intersection(fs[j]).height > 0.5 { overlap = true } }
    check(!overlap, "the rearranged tiles do not overlap")
    // really too much: three windows of 600 do not fit side by side in 1440 and cannot be stacked high enough either
    e.noteMinSize(2, want: small, got: CGSize(width: 1500, height: 100))
    check(e.isFloating(2), "a minimum that no arrangement holds still floats")
}

// where a new window goes when the focused tile is too small to split, and what closing does to the rest
do {
    func desktop() -> Engine {
        let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))])
        e.gap = 0
        e.outerGap = 0
        e.allowOverflow = false
        return e
    }
    let e = desktop()
    for id in 1...3 { e.windowAppeared(WindowID(id), floating: false) }   // 1 | (2 over 3), focus on 3
    let three = e.plan(), next = e.nextTile()
    check(e.plan() == three, "asking for the next tile changes nothing when it goes elsewhere")
    e.windowAppeared(4, floating: false)
    check(frame(e.plan()[4]) == next, "nextTile names the other tile too")
    check(e.tiledFrames().values.allSatisfy { $0.size == CGSize(width: 720, height: 450) }, "four windows make a two by two grid")
    check(frame(e.plan()[3]) == frame(three[3]), "the focused window keeps its tile when another one is split")
    for id in 5...8 { e.windowAppeared(WindowID(id), floating: false) }
    check(e.tiledFrames().values.allSatisfy { $0.size == CGSize(width: 360, height: 450) }, "eight windows share the desktop evenly")

    let classic = desktop()
    classic.minTile = .zero
    for id in 1...4 { classic.windowAppeared(WindowID(id), floating: false) }
    check(frame(classic.plan()[4])?.size == CGSize(width: 360, height: 450), "minTile 0 always splits the focused window")

    // a learned minimum counts as well: 1 needs 1100 of 1440, so 340 beside it is too little, but not below it
    let wide = desktop()
    wide.windowAppeared(1, floating: false)
    wide.noteMinSize(1, want: CGSize(width: 720, height: 900), got: CGSize(width: 1100, height: 900))
    wide.windowAppeared(2, floating: false)
    check(frame(wide.plan()[2]) == CGRect(x: 0, y: 450, width: 1440, height: 450), "below a window that leaves too little beside it")

    // closing: the splits that get the space follow its shape again
    let c = desktop()
    for id in 1...3 { c.windowAppeared(WindowID(id), floating: false) }
    c.windowGone(1)
    check(frame(c.plan()[2]) == CGRect(x: 0, y: 0, width: 720, height: 900) && frame(c.plan()[3]) == CGRect(x: 720, y: 0, width: 720, height: 900),
          "stacked windows go side by side when they get the whole width")
    let pinned = desktop()
    for id in 1...3 { pinned.windowAppeared(WindowID(id), floating: false) }
    pinned.toggleSplit()   // 2 | 3
    pinned.toggleSplit()   // 2 over 3, by hand
    pinned.windowGone(1)
    check(frame(pinned.plan()[2]) == CGRect(x: 0, y: 0, width: 1440, height: 450), "a split flipped by hand keeps its direction")
    let tight = desktop()
    for id in 1...3 { tight.windowAppeared(WindowID(id), floating: false) }
    tight.noteMinSize(2, want: CGSize(width: 720, height: 450), got: CGSize(width: 800, height: 450))
    tight.noteMinSize(3, want: CGSize(width: 720, height: 450), got: CGSize(width: 800, height: 450))
    tight.windowGone(1)
    check(frame(tight.plan()[2]) == CGRect(x: 0, y: 0, width: 1440, height: 450), "they stay stacked when their minimums need the width")

    // minimums that no flip can hold, but another grouping can: (1 | 2) over 3
    let g = desktop()
    for id in 1...3 { g.windowAppeared(WindowID(id), floating: false) }
    let small = CGSize(width: 100, height: 100)
    g.noteMinSize(1, want: small, got: CGSize(width: 700, height: 400))
    g.noteMinSize(2, want: small, got: CGSize(width: 700, height: 400))
    g.noteMinSize(3, want: small, got: CGSize(width: 800, height: 400))
    let tiles = g.tiledFrames()
    check(tiles.count == 3, "three windows regroup instead of one floating")
    check((tiles[3]?.width ?? 0) >= 800 && [1, 2].allSatisfy { (tiles[$0]?.width ?? 0) >= 700 } && tiles.values.allSatisfy { $0.height >= 400 },
          "and every one of them gets its minimum")
}

// 1440 x 900 without gaps in desktops mode, as on a MacBook
func desktopEngine() -> Engine {
    let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))])
    e.gap = 0
    e.outerGap = 0
    e.allowOverflow = false
    return e
}

/// What the controller does: place, measure, report, until nobody is larger than its tile. The number of new layouts.
func settle(_ e: Engine, _ mins: [WindowID: CGSize]) -> Int {
    var rounds = 0
    while rounds < 40, e.tiledFrames().count > 1 {
        let changed = e.tiledFrames().sorted { $0.key < $1.key }.contains { id, f in
            guard let m = mins[id], f.width + 8 < m.width || f.height + 8 < m.height else { return false }
            return e.noteMinSize(id, want: f.size, got: CGSize(width: max(f.width, m.width), height: max(f.height, m.height)))
        }
        if !changed { break }
        rounds += 1
    }
    return rounds
}

// minimum sizes known from other windows of the app: the tile is right the first time
do {
    var known = AppMinimums()
    let area = CGSize(width: 1440, height: 900), small = CGSize(width: 360, height: 900)
    check(known.guess("a") == nil, "nothing is known about an app at first")
    check(known.note("a", want: small, got: CGSize(width: 900, height: 900), area: area), "a minimum width is news")
    check(!known.note("a", want: small, got: CGSize(width: 900, height: 900), area: area), "the same one again is not")
    check(!known.note("a", want: small, got: CGSize(width: 1000, height: 900), area: area), "a larger window of the app does not raise it")
    check(known.note("a", want: small, got: CGSize(width: 800, height: 900), area: area) && known.guess("a") == CGSize(width: 800, height: 0),
          "a smaller one lowers it, the height stays unknown")
    check(!known.note("b", want: small, got: CGSize(width: 1440, height: 900), area: area), "a window that did not shrink at all says nothing")
    check(known.guess("a", opened: CGSize(width: 500, height: 400)) == CGSize(width: 500, height: 0), "a window that opens smaller needs no more")
    check((try? JSONDecoder().decode(AppMinimums.self, from: JSONEncoder().encode(known))) == known, "minimums survive the file")

    let e = desktopEngine()
    e.windowAppeared(1, floating: false)
    let next = e.nextTile(minSize: CGSize(width: 900, height: 0))
    e.windowAppeared(2, floating: false, minSize: CGSize(width: 900, height: 0))
    check(frame(e.plan()[2]) == CGRect(x: 540, y: 0, width: 900, height: 900), "a window of a known app gets its minimum at once")
    check(next == frame(e.plan()[2]), "nextTile knows it too")
    check(settle(e, [2: CGSize(width: 900, height: 600)]) == 0, "nothing moves after measuring it")

    // the others make room before the window is drawn: 1 over (2 | 3) instead of 1 | (2 over 3)
    let r = desktopEngine()
    let mins: [WindowID: CGSize] = [1: CGSize(width: 1000, height: 400), 2: CGSize(width: 600, height: 400), 3: CGSize(width: 600, height: 400)]
    for id in 1...3 { r.windowAppeared(WindowID(id), floating: false, minSize: mins[WindowID(id)]) }
    check(settle(r, mins) == 0 && r.tiledFrames().count == 3, "known minimums that need another arrangement get it at once")
    check(r.tiledFrames().allSatisfy { $0.value.width >= mins[$0.key]!.width && $0.value.height >= 400 }, "and all of them fit")

    // a guess that is too large neither floats a window nor sends it away
    let g = desktopEngine()
    g.windowAppeared(1, floating: false, minSize: CGSize(width: 1300, height: 800))
    g.windowAppeared(2, floating: false, minSize: CGSize(width: 1300, height: 800))
    let before = g.plan()
    _ = g.nextTile(minSize: CGSize(width: 1300, height: 800))
    check(g.plan() == before, "asking for the next tile keeps what is known")
    check(!g.isFloating(1) && !g.isFloating(2) && g.tiledFrames().values.allSatisfy { $0.size == CGSize(width: 720, height: 900) },
          "guesses that do not fit are dropped, the windows share the desktop")
    let parked = makeEngine()
    parked.windowAppeared(1, floating: false, minSize: CGSize(width: 1300, height: 0))
    parked.windowAppeared(2, floating: false, minSize: CGSize(width: 1300, height: 0))
    check(parked.workspaceOf(2) == 1, "parked mode: a guess does not send a window to another workspace")
}

// a window floating for lack of room comes back as soon as there is room, not only when one other is left
do {
    let mins: [WindowID: CGSize] = [1: CGSize(width: 1000, height: 500), 2: CGSize(width: 700, height: 390),
                                    3: CGSize(width: 700, height: 390), 4: CGSize(width: 700, height: 390)]
    let e = desktopEngine()
    for id in 1...4 { e.windowAppeared(WindowID(id), floating: false); _ = settle(e, mins) }
    check(e.isFloating(1) && e.tiledFrames().count == 3, "four windows that do not fit: the largest floats")
    e.windowGone(2)
    check(!e.isFloating(1) && settle(e, mins) == 0, "with one closed the other three share the desktop")
    check(e.tiledFrames().allSatisfy { $0.value.width >= mins[$0.key]!.width && $0.value.height >= mins[$0.key]!.height }, "each at its minimum or more")
    let f = desktopEngine()
    for id in 1...4 { f.windowAppeared(WindowID(id), floating: false); _ = settle(f, mins) }
    f.setFocused(3)
    f.toggleFloating()
    check(f.isFloating(3) && !f.isFloating(1), "floating another one by hand makes room as well")
}

// resizing stops at a minimum and comes back at once
do {
    let e = desktopEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.noteMinSize(2, want: CGSize(width: 300, height: 900), got: CGSize(width: 700, height: 900))
    e.setFocused(1)
    for _ in 0..<8 { e.resize(.right) }
    check(e.tiledFrames()[1]?.width == 740, "the divider stops at the neighbour's minimum")
    e.resize(.left)
    check(e.tiledFrames()[1]?.width == 668, "the first press back moves it")
    for _ in 0..<8 { e.resizeSmart(grow: true) }
    e.resizeSmart(grow: false)
    check(e.tiledFrames()[1]?.width == 668, "grow and shrink as well")
    // by mouse the divider waits for the pointer, and after the release it is where it is shown
    e.resizeBy(dx: 300, dy: 0)
    check(e.tiledFrames()[1]?.width == 740, "dragged past the minimum it stops there")
    e.resizeBy(dx: -100, dy: 0)
    check(e.tiledFrames()[1]?.width == 740, "the pointer is still past it")
    e.endResize()
    e.resizeBy(dx: -40, dy: 0)
    check(e.tiledFrames()[1]?.width == 700, "after the release the next drag starts from what is shown")

    // a window resized by its own edges: the divider at that edge follows, whichever side the window is on
    let r = desktopEngine()
    for id in 1...3 { r.windowAppeared(WindowID(id), floating: false) }   // 1 | (2 over 3)
    let f3 = r.tiledFrames()[3]!
    check(r.resized(3, from: f3, to: CGRect(x: 620, y: 350, width: 820, height: 550)), "a corner moves two dividers")
    check(r.tiledFrames()[3] == CGRect(x: 620, y: 350, width: 820, height: 550), "and the window keeps the size it was given")
    check(r.tiledFrames()[1]?.width == 620 && r.tiledFrames()[2] == CGRect(x: 620, y: 0, width: 820, height: 350), "its neighbours take the rest")
    let same = r.plan()
    check(!r.resized(3, from: r.tiledFrames()[3]!, to: CGRect(x: 620, y: 350, width: 700, height: 550)) && r.plan() == same,
          "an edge at the end of the screen has no divider")

    r.balance()
    check(r.tiledFrames()[1]?.size == CGSize(width: 720, height: 900) && r.tiledFrames()[3]?.size == CGSize(width: 720, height: 450), "balance puts every divider back to the middle")
}

// dropping a window on another tile: beside it near an edge, in its place in the middle
do {
    func three() -> Engine {
        let e = desktopEngine()
        for id in 1...3 { e.windowAppeared(WindowID(id), floating: false) }   // 1 | (2 over 3)
        return e
    }
    let e = three()
    check(e.drop(3, at: CGPoint(x: 360, y: 850)), "dropped on 1, near its lower edge")
    check(e.tiledFrames()[3] == CGRect(x: 0, y: 450, width: 720, height: 450) && e.tiledFrames()[1] == CGRect(x: 0, y: 0, width: 720, height: 450), "it goes below it")
    check(e.tiledFrames()[2] == CGRect(x: 720, y: 0, width: 720, height: 900), "the tile it left goes to its neighbour")
    e.windowGone(2)
    check(e.tiledFrames()[3] == CGRect(x: 0, y: 450, width: 1440, height: 450), "a side chosen by hand stays when a neighbour closes")
    let m = three()
    m.drop(3, at: CGPoint(x: 360, y: 450))
    check(m.tiledFrames()[3] == CGRect(x: 0, y: 0, width: 720, height: 900) && m.tiledFrames()[1] == CGRect(x: 720, y: 450, width: 720, height: 450), "in the middle the two swap")
    let two = desktopEngine()
    two.windowAppeared(1, floating: false)
    two.windowAppeared(2, floating: false)
    two.drop(1, at: CGPoint(x: 760, y: 450))
    check(two.tiledFrames()[1]?.minX == 720, "dropped on the side it is on already, it swaps")
    two.drop(1, at: CGPoint(x: 20, y: 450))
    check(two.tiledFrames()[1] == CGRect(x: 0, y: 0, width: 720, height: 900), "and goes to the far side of the other one")
    let n = three(), before = n.plan()
    check(!n.drop(3, at: CGPoint(x: 1000, y: 700)) && n.plan() == before, "dropped on its own tile nothing changes")
    let t = desktopEngine()
    t.windowAppeared(1, floating: false, minSize: CGSize(width: 600, height: 600))
    t.windowAppeared(2, floating: false, minSize: CGSize(width: 600, height: 600))
    t.drop(1, at: CGPoint(x: 1080, y: 20))
    check(t.tiledFrames()[1] == CGRect(x: 720, y: 0, width: 720, height: 900), "no room above it: they swap instead")
}

// a restart: every window finds its place again, in whatever order they appear
do {
    let e = desktopEngine()
    for id in 1...5 { e.windowAppeared(WindowID(id), floating: false) }
    e.setFocused(2)
    e.resize(.right)
    e.toggleSplit()
    e.setFocused(4)
    e.toggleFloating()
    e.noteFloatFrame(4, CGRect(x: 50, y: 60, width: 500, height: 400))
    e.windowAppeared(6, floating: false, workspace: 3)
    e.windowAppeared(7, floating: false, workspace: 3)
    let plan = e.plan()
    let data = try! JSONEncoder().encode(e.layout())
    let saved = try! JSONDecoder().decode(SavedLayout.self, from: data)
    check(saved == e.layout(), "the arrangement survives the file")
    for order in [[1, 2, 3, 4, 5], [5, 4, 3, 2, 1], [3, 5, 1, 4, 2]] {
        let n = desktopEngine()
        n.restore(saved)
        for id in order { n.windowAppeared(WindowID(id), floating: false, workspace: 1) }
        check((1...5).allSatisfy { n.plan()[WindowID($0)] == plan[WindowID($0)] }, "windows appearing as \(order) are where they were")
        check(n.isFloating(4), "a window floated by hand floats again")
        check(n.layout().workspaces[3] == saved.workspaces[3], "a desktop not seen yet keeps its arrangement for the next restart")
        n.windowAppeared(7, floating: false, workspace: 3)
        n.windowAppeared(6, floating: false, workspace: 3)
        n.switchWorkspace(3)
        check(n.tiledFrames()[6]?.minX == 0 && n.tiledFrames()[7]?.minX == 720, "and gets it when it is shown")
    }
    // one of them is gone, a new one is there already
    let n = desktopEngine()
    n.restore(saved.keeping { $0 != 3 })
    n.windowAppeared(9, floating: false, workspace: 1)
    for id in [1, 2, 4, 5] { n.windowAppeared(WindowID(id), floating: false, workspace: 1) }
    check(Set(n.windows(in: 1)) == [1, 2, 4, 5, 9] && n.windows(in: 1).count == 5, "nobody is lost or there twice")
    let tiles = Array(n.tiledFrames().values)
    check(tiles.count == 4 && !tiles.enumerated().contains { i, a in tiles.dropFirst(i + 1).contains { a.intersects($0) } }, "and no tiles overlap")
    // closed and opened again (or hidden and shown): an ordinary window from then on
    n.windowGone(5)
    n.setFocused(9)
    let next = n.nextTile()
    n.windowAppeared(5, floating: false, workspace: 1)
    check(frame(n.plan()[5]) == next, "a window is put back once only")
    // the rules may have changed since: they decide about floating
    let ruled = desktopEngine()
    ruled.restore(saved)
    ruled.windowAppeared(1, floating: true, frame: CGRect(x: 10, y: 10, width: 300, height: 300), workspace: 1)
    check(ruled.isFloating(1), "a window that a rule floats now is not tiled again")
    check(ruled.layout().workspaces[1]?.windows.contains(1) == false, "and is left to the rules at the next start as well")
    // moved to another desktop meanwhile
    let moved = desktopEngine()
    moved.restore(saved)
    moved.windowAppeared(1, floating: false, workspace: 2)
    check(moved.workspaceOf(1) == 2, "a window that is on another desktop now stays there")

    let parked = makeEngine()
    parked.windowAppeared(1, floating: false)
    parked.moveFocused(toWorkspace: 4)
    parked.windowAppeared(2, floating: false)
    parked.switchWorkspace(4)
    let again = makeEngine()
    again.restore(parked.layout())
    again.windowAppeared(1, floating: false)
    again.windowAppeared(2, floating: false)
    check(again.workspaceOf(1) == 4 && again.workspaceOf(2) == 1 && again.currentWorkspace == 4, "parked mode: windows and view return to their workspaces")
}

// random minimums while windows open and close: nobody is lost, tiles never overlap and every minimum is honoured
do {
    var seed: UInt64 = 0xca1f
    func rnd(_ n: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int((seed >> 33) % UInt64(n))
    }
    var lost = 0, overlapping = 0, tooSmall = 0
    for _ in 0..<60 {
        let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))])
        e.gap = 0
        e.outerGap = 0
        e.allowOverflow = false
        var mins = [WindowID: CGSize](), next: WindowID = 1
        for _ in 0..<25 {
            if mins.count < 6, rnd(5) < 3 || mins.isEmpty {
                mins[next] = CGSize(width: 200 + rnd(6) * 100, height: 150 + rnd(5) * 80)
                let m = mins[next]!   // what is known about the app: nothing, the truth, or too much
                let guess = [nil, m, CGSize(width: m.width + 300, height: m.height + 200)][rnd(3)]
                e.windowAppeared(next, floating: false, minSize: guess)
                next += 1
            } else {
                let gone = mins.keys.sorted()[rnd(mins.count)]
                e.windowGone(gone)
                mins[gone] = nil
            }
            // What the controller does: place, measure, report, until nobody is larger than its tile.
            var rounds = 0
            while rounds < 40, let (id, f) = e.tiledFrames().sorted(by: { $0.key < $1.key }).first(where: { id, f in
                f.width + 8 < mins[id]!.width || f.height + 8 < mins[id]!.height }) {
                let got = CGSize(width: max(f.width, mins[id]!.width), height: max(f.height, mins[id]!.height))
                if !e.noteMinSize(id, want: f.size, got: got) { break }
                rounds += 1
            }
            if Set(e.windows(in: 1)) != Set(mins.keys) || e.windows(in: 1).count != mins.count { lost += 1 }
            let tiles = Array(e.tiledFrames())
            for i in 0..<tiles.count { for j in (i + 1)..<tiles.count {
                let o = tiles[i].value.intersection(tiles[j].value)
                if o.width > 0.5 && o.height > 0.5 { overlapping += 1 }
            } }
            // Two windows that fit in no arrangement run past the edge on purpose.
            if tiles.count > 2 { tooSmall += tiles.filter { $0.value.width + 8 < mins[$0.key]!.width || $0.value.height + 8 < mins[$0.key]!.height }.count }
        }
    }
    check(lost == 0, "random minimums: every window stays on the workspace once (\(lost) steps not)")
    check(overlapping == 0, "random minimums: tiles never overlap (\(overlapping) pairs)")
    check(tooSmall == 0, "random minimums: every tile holds its window's minimum (\(tooSmall) not)")
}

// a window that snaps to its own grid: the neighbours take what it leaves of its tile
do {
    let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))])
    e.gap = 0
    e.outerGap = 0
    for id in 1...3 { e.windowAppeared(UInt32(id), floating: false) }   // 1 | (2 over 3)
    let tile = CGSize(width: 720, height: 450), snapped = CGSize(width: 716, height: 445)
    check(frame(e.plan()[3])?.size == tile, "a tile before anything is known about the grid")
    check(!e.noteFit(3, tile: tile, got: tile), "a window that fills its tile does not snap")
    check(e.noteFit(3, tile: tile, got: snapped), "a window a few points short of its tile does")
    check(!e.noteFit(3, tile: tile, got: snapped), "the same answer again changes nothing")
    var p = e.plan()
    check(frame(p[3]) == CGRect(x: 724, y: 455, width: 716, height: 445), "it sits in the corner at the size it took")
    check(frame(p[2]) == CGRect(x: 724, y: 0, width: 716, height: 455), "the neighbour above takes the height it leaves")
    check(frame(p[1]) == CGRect(x: 0, y: 0, width: 724, height: 900), "the neighbour beside takes the width it leaves")
    check(!e.noteFit(3, tile: snapped, got: snapped), "at that size it fills its tile, so the layout is stable")
    check(frame(e.plan()[3]) == CGRect(x: 724, y: 455, width: 716, height: 445), "and stays there")
    e.windowGone(2)
    p = e.plan()
    check(frame(p[3]) == CGRect(x: 720, y: 0, width: 720, height: 900), "a tile of another size is measured anew")
    check(!e.noteFit(3, tile: CGSize(width: 720, height: 900), got: CGSize(width: 500, height: 900)), "far too small is no grid")
    e.windowGone(1)
    check(!e.noteFit(3, tile: CGSize(width: 1440, height: 900), got: CGSize(width: 1440, height: 900)) &&
          frame(e.plan()[3]) == CGRect(x: 0, y: 0, width: 1440, height: 900), "alone there is no neighbour to take anything")
    e.windowGone(3)
    check(!e.snapsToGrid(3), "a closed window is forgotten")
    // a window cannot give away what its neighbour cannot take either: two of them keep their tiles, without overlap
    e.windowAppeared(4, floating: false)
    e.windowAppeared(5, floating: false)
    let half = CGSize(width: 720, height: 900)
    _ = e.noteFit(4, tile: half, got: CGSize(width: 716, height: 900))
    _ = e.noteFit(5, tile: half, got: CGSize(width: 716, height: 900))
    p = e.plan()
    check(frame(p[4]) == CGRect(x: 0, y: 0, width: 720, height: 900) && frame(p[5]) == CGRect(x: 720, y: 0, width: 720, height: 900),
          "two snapping neighbours keep their tiles")
}

// title rules, float frames and the Mission Control overview
do {
    let e = makeEngine()
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    let playlist = CGRect(x: 100, y: 100, width: 300, height: 400)
    e.makeFloating(2, frame: playlist)
    check(e.isFloating(2) && frame(e.plan()[2]) == playlist, "a title rule floats a tiled window at the frame given")
    check(frame(e.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "the remaining window takes the workspace")
    let moved = CGRect(x: 500, y: 200, width: 300, height: 400)
    e.noteFloatFrame(2, moved)
    e.switchWorkspace(2)
    e.switchWorkspace(1)
    check(frame(e.plan()[2]) == moved, "a floating window comes back where the user left it")
    e.noteFloatFrame(1, moved)
    check(frame(e.plan()[1]) == CGRect(x: 8, y: 8, width: 1904, height: 1064), "a tiled window ignores a float frame")
    e.windowAppeared(3, floating: false, workspace: 2)
    let o = e.overviewPlan()
    check(o[1] != nil && o[2] == moved && o[3] == CGRect(x: 8, y: 8, width: 1904, height: 1064),
          "the overview lays out every workspace, the hidden one included")
    e.windowAppeared(4, floating: false)
    e.setFocused(4)
    e.toggleFullscreen()
    check(e.currentFullscreen == 4, "fullscreen is reported for the current workspace")
}

// micro-benchmark: 200 windows in and out with a plan every ten, so regressions in the core show up
do {
    var best = Double.infinity
    for _ in 0..<3 {
        let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 2560, height: 1600))])
        e.allowOverflow = false
        e.minTile = .zero
        // CPU time of this thread, not wall-clock time: on a busy machine (another build, a CI runner) the wall
        // clock took up to 89 ms for 18 ms of work and failed the check about one run in four.
        let t0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for id in WindowID(1)...200 {
            e.windowAppeared(id, floating: false)
            if id % 10 == 0 { _ = e.plan() }
        }
        for id in WindowID(1)...200 {
            e.windowGone(id)
            if id % 10 == 0 { _ = e.plan() }
        }
        best = min(best, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t0) / 1e9)
    }
    print(String(format: "benchmark: 200 windows in and out with plans: %.1f ms CPU", best * 1000))
    check(best < 0.05, "200 windows in and out with plans take under 50 ms")
}

// nextTile names the tile the next window gets and leaves the layout as it was
do {
    let e = makeEngine()
    check(e.nextTile() == CGRect(x: 8, y: 8, width: 1904, height: 1064), "next tile on an empty workspace is all of it")
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    let before = e.plan()
    let next = e.nextTile()
    check(e.plan() == before, "asking for the next tile changes nothing")
    e.windowAppeared(3, floating: false)
    check(next == frame(e.plan()[3]), "the next window opens where nextTile said")

    let full = makeEngine()
    full.windowAppeared(1, floating: false)
    full.toggleFullscreen()
    check(full.nextTile() == nil, "no next tile under a window in fullscreen")

    let parked = makeEngine()
    parked.minTile = CGSize(width: 2000, height: 2000)
    parked.windowAppeared(1, floating: false)
    check(parked.nextTile() == nil, "no next tile when the window would overflow to another workspace")
}

// Two windows whose minimum sizes fit neither side by side nor stacked (Quartet beside Chrome on a 1440 x 900 display):
// a minimum learned on one axis must survive learning the other, or every flip of the split looks like it fits and
// the windows jump for good. They settle side by side after a few steps, the one asking for the most on the left and
// the other past the right edge, without overlapping, whichever was measured last.
for first in [UInt32(1), 2] {
    let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))])
    e.gap = 0
    e.outerGap = 0
    e.allowOverflow = false
    e.windowAppeared(first, floating: false)
    e.windowAppeared(3 - first, floating: false)
    let mins: [WindowID: CGSize] = [1: CGSize(width: 1051, height: 816), 2: CGSize(width: 500, height: 375)]
    var steps = 0
    var settled = false
    while steps < 50, !settled {
        settled = true
        for (id, p) in e.plan().sorted(by: { $0.key < $1.key }) {
            guard case .frame(let want) = p, !e.isFloating(id), e.tiledFrames().count > 1, let m = mins[id] else { continue }
            let got = CGSize(width: max(want.width, m.width), height: max(want.height, m.height))
            if got.width > want.width + 8 || got.height > want.height + 8, e.noteMinSize(id, want: want.size, got: got) {
                settled = false
                steps += 1
                break
            }
        }
    }
    check(settled, "minimum sizes that fit in no arrangement settle instead of flipping the split for ever (\(steps) steps)")
    check(!e.isFloating(1) && !e.isFloating(2), "two windows that cannot share the desktop both stay tiled")
    check(frame(e.plan()[1]) == CGRect(x: 0, y: 0, width: 1051, height: 900), "the one asking for the larger share is on the left")
    check(frame(e.plan()[2]) == CGRect(x: 1051, y: 0, width: 389, height: 900), "the other one starts right beside it")
}

// Three windows that fit in no arrangement: the one asking for the largest share floats, whichever was measured last.
do {
    let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))])
    e.gap = 0
    e.outerGap = 0
    e.allowOverflow = false
    for id in 1...3 { e.windowAppeared(UInt32(id), floating: false) }
    let small = CGSize(width: 100, height: 100)
    let natural = CGRect(x: 40, y: 30, width: 1200, height: 800)
    e.noteMinSize(1, want: small, got: CGSize(width: 1200, height: 800))
    e.noteMinSize(2, want: small, got: CGSize(width: 700, height: 500), natural: { $0 == 1 ? natural : nil })
    check(e.isFloating(1) && !e.isFloating(2) && !e.isFloating(3), "the largest of three floats, not the last one measured")
    check(frame(e.plan()[1]) == natural, "it floats where its app had put it")
    // The third window closes (the App Store beside Quartet and Chrome): no reason to float any more, and floating it
    // would stay on top of the neighbour, which now has the whole desktop.
    e.windowGone(3)
    check(!e.isFloating(1), "a window floated for lack of room tiles again when two are left")
    let f1 = frame(e.plan()[1]), f2 = frame(e.plan()[2])
    check(f1?.minX == 0 && f1?.width == 1200, "it is back on the left with its minimum width")
    check(f2?.minX == 1200 && !(f1?.intersects(f2 ?? .zero) ?? true), "its neighbour is beside it, not under it")

    // A window the user floated stays floating.
    let u = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))])
    u.allowOverflow = false
    u.windowAppeared(1, floating: false)
    u.windowAppeared(2, floating: false)
    u.windowAppeared(3, floating: false)
    u.setFocused(3)
    u.toggleFloating()
    u.windowGone(2)
    check(u.isFloating(3), "a window floated by hand does not tile by itself")
}

// Learning a minimum on one axis keeps what was learned on the other.
do {
    let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))])
    e.allowOverflow = false
    e.windowAppeared(1, floating: false)
    e.windowAppeared(2, floating: false)
    e.noteMinSize(1, want: CGSize(width: 720, height: 900), got: CGSize(width: 1000, height: 900))
    e.noteMinSize(1, want: CGSize(width: 1000, height: 300), got: CGSize(width: 1000, height: 500))
    let f1 = frame(e.plan()[1]), f2 = frame(e.plan()[2])
    check((f1?.width ?? 0) >= 1000 && (f1?.height ?? 0) >= 500, "both axes of a minimum are honoured")
    check(!(f1?.intersects(f2 ?? .zero) ?? true), "the neighbour stays beside it")
}

// Application names in the user's language, from made-up bundles in the temporary folder.
do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("calmtile-selftest-\(ProcessInfo.processInfo.processIdentifier)")
    defer { try? FileManager.default.removeItem(at: root) }
    func app(_ name: String, table: [String: Any]? = nil, lproj: [String: [String: String]] = [:]) -> URL {
        let url = root.appendingPathComponent("\(name).app")
        let res = url.appendingPathComponent("Contents/Resources")
        try? FileManager.default.createDirectory(at: res, withIntermediateDirectories: true)
        if let table = table {
            let data = try? PropertyListSerialization.data(fromPropertyList: table, format: .binary, options: 0)
            try? data?.write(to: res.appendingPathComponent("InfoPlist.loctable"))
        }
        for (language, strings) in lproj {
            let dir = res.appendingPathComponent("\(language).lproj")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try? PropertyListSerialization.data(fromPropertyList: strings, format: .xml, options: 0)
            try? data?.write(to: dir.appendingPathComponent("InfoPlist.strings"))
        }
        return url
    }
    let de = ["de-AT"]
    let calendar = app("Calendar", table: ["LocProvenance": ["de": 1],
                                           "de": ["CFBundleDisplayName": "Kalender", "CFBundleName": "Kal."],
                                           "en": ["CFBundleDisplayName": "Calendar"], "fr": ["CFBundleDisplayName": "Calendrier"]])
    check(localizedAppName(at: calendar, preferredLanguages: de) == "Kalender", "a regional language finds its base language, the display name first")
    check(localizedAppName(at: calendar, preferredLanguages: ["fr-FR", "de"]) == "Calendrier", "the first preferred language wins")
    check(localizedAppName(at: calendar, preferredLanguages: ["ja", "de"]) == "Kalender", "then the next one the app has")
    let settings = app("System Settings", table: ["de": ["CFBundleName": "System\u{AD}einstellungen"]])
    check(localizedAppName(at: settings, preferredLanguages: de) == "Systemeinstellungen", "CFBundleName serves too, without soft hyphens")
    check(localizedAppName(at: app("French", table: ["fr": ["CFBundleName": "Fran\u{E7}ais"]]), preferredLanguages: de) == nil, "a language nobody asked for is not used")
    check(localizedAppName(at: app("NoName", table: ["de": ["NSCameraUsageDescription": "Kamera"]]), preferredLanguages: de) == nil, "a table without a name gives none")
    let strings = app("Third Party", lproj: ["Base": ["CFBundleName": "Base"], "en": ["CFBundleName": "Third Party"], "de": ["CFBundleDisplayName": "Drittanbieter"]])
    check(localizedAppName(at: strings, preferredLanguages: de) == "Drittanbieter", "InfoPlist.strings in an .lproj folder")
    check(localizedAppName(at: app("Plain"), preferredLanguages: de) == nil, "an app without translations has no name of its own")
    check(localizedAppName(at: root.appendingPathComponent("Missing.app"), preferredLanguages: de) == nil, "a missing app gives none")
}

// The bar while the screen is mirrored (a projector)
do {
    check(BarVisibility.shown(enabled: true, hideWhenMirrored: true, mirrored: false), "the bar shows without mirroring")
    check(!BarVisibility.shown(enabled: true, hideWhenMirrored: true, mirrored: true), "the bar goes while mirrored")
    check(BarVisibility.shown(enabled: true, hideWhenMirrored: false, mirrored: true), "hideBarWhenMirrored false keeps it")
    check(!BarVisibility.shown(enabled: false, hideWhenMirrored: true, mirrored: false), "bar off stays off")
    check(!BarVisibility.shown(enabled: false, hideWhenMirrored: false, mirrored: true), "bar off stays off while mirrored")
    check(!BarVisibility.menuBarExtrasShown(hideWhenMirrored: true, mirrored: true), "menu bar strip and status go while mirrored")
    check(BarVisibility.menuBarExtrasShown(hideWhenMirrored: true, mirrored: false), "and come back after")
    check(BarVisibility.menuBarExtrasShown(hideWhenMirrored: false, mirrored: true), "unless hideBarWhenMirrored is false")
    check(BarVisibility.hidesMenuBar(enabled: true, mirrored: true), "the macOS menu bar hides while mirrored")
    check(!BarVisibility.hidesMenuBar(enabled: true, mirrored: false), "and is given back after")
    check(!BarVisibility.hidesMenuBar(enabled: false, mirrored: true), "unless hideMenuBarWhenMirrored is false")
    // A game in a window without borders, as measured: level 25 over the whole display, the menu bar is on 24.
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    func covered(_ r: CGRect, _ level: Int) -> Bool { return BarVisibility.menuBarCovered(by: r, level: level, screen: screen, menuBarLevel: 24) }
    check(covered(screen, 25), "a game's window over the whole screen covers the menu bar")
    check(!covered(screen, 0), "a window of that size under the menu bar does not")
    check(!covered(CGRect(x: 406, y: 256, width: 628, height: 385), 25), "nor a small one above it, as while the game loads")
    check(!covered(CGRect(x: 1440, y: 0, width: 2560, height: 1440), 25), "nor one on another display")
}

// The menu bar preferences: what is written and what the backup holds, step by step.
do {
    let hide = MenuBarSettings.hideKey, full = MenuBarSettings.fullscreenKey
    typealias Saved = [String: Bool?]
    let fullOnly = MenuBarSettings.wanted(hideBar: false, hideInFullscreen: true)
    let both = MenuBarSettings.wanted(hideBar: true, hideInFullscreen: true)
    check(fullOnly == [full: false], "hideMenuBarInFullscreen wants only the full-screen menu bar off")
    check(MenuBarSettings.wanted(hideBar: true, hideInFullscreen: false) == [hide: true, full: false], "mirrored wants both")
    check(MenuBarSettings.wanted(hideBar: false, hideInFullscreen: false).isEmpty, "nothing wanted, nothing set")

    // The owner's Mac: menu bar always shown, also in full screen.
    let own = [hide: false, full: true]
    let s1 = MenuBarSettings.step(wanted: fullOnly, current: own, saved: [:])
    check(s1.write == [full: false] && s1.saved == [full: true], "start: the full-screen menu bar goes, its value is saved")
    let s2 = MenuBarSettings.step(wanted: fullOnly, current: [hide: false, full: false], saved: s1.saved)
    check(s2.write.isEmpty && s2.saved == s1.saved, "a second look changes nothing")
    let s3 = MenuBarSettings.step(wanted: both, current: [hide: false, full: false], saved: s1.saved)
    check(s3.write == [hide: true] && s3.saved == [hide: false, full: true], "mirrored: the menu bar hides too")
    let s4 = MenuBarSettings.step(wanted: fullOnly, current: [hide: true, full: false], saved: s3.saved)
    check(s4.write == [hide: false] && s4.saved == [full: true], "unplugged: only the menu bar comes back")
    let s5 = MenuBarSettings.step(wanted: [:], current: [hide: false, full: false], saved: s4.saved)
    check(s5.write == [full: true] && s5.saved.isEmpty, "quit: the full-screen menu bar is the user's again")

    let s6 = MenuBarSettings.step(wanted: both, current: [hide: true, full: false], saved: [:])
    check(s6.write.isEmpty && s6.saved.isEmpty, "settings that are already so are left alone")
    let unset = MenuBarSettings.step(wanted: fullOnly, current: [:], saved: [:])
    check(unset.write == [full: false] && unset.saved == ([full: nil] as Saved), "a key that was not set is remembered as such")
    let back = MenuBarSettings.step(wanted: [:], current: [full: false], saved: unset.saved)
    check(back.write == ([full: nil] as Saved) && back.saved.isEmpty, "and removed again on restore")
    // A backup of the version before (both keys, written while mirrored) after a crash, started without mirroring.
    let old = MenuBarSettings.step(wanted: fullOnly, current: [hide: true, full: false], saved: [hide: false, full: true])
    check(old.write == [hide: false] && old.saved == [full: true], "an older backup is restored key by key")
}

// Full-screen app Spaces belong to the workspace they were entered from.
do {
    var fs = FullscreenSpaces()
    let video: UInt64 = 77, slides: UInt64 = 88
    check(fs.target(workspace: 2, fullscreen: nil, desktop: 1) == nil, "no full-screen Space: the key leads to the desktop")
    // A video goes to full screen on workspace 2.
    check(fs.observe(fullscreen: video, desktop: nil, workspace: 2, living: [video]) == 2, "a new full-screen Space belongs to the workspace it was entered from")
    check(fs.observe(fullscreen: video, desktop: nil, workspace: 2, living: [video]) == nil, "and is new only once")
    // On to workspace 1 and back: the video again, not the desktop it left.
    check(fs.target(workspace: 1, fullscreen: video, desktop: nil) == nil, "another workspace's key leaves the full-screen Space")
    fs.showsDesktop(1)
    fs.observe(fullscreen: nil, desktop: 1, workspace: 1, living: [video])
    check(fs.target(workspace: 2, fullscreen: nil, desktop: 1) == video, "the workspace comes back to its full-screen Space")
    fs.observe(fullscreen: video, desktop: nil, workspace: 2, living: [video])
    // Its own key on the full-screen Space: the desktop beneath, and from elsewhere the desktop from then on.
    check(fs.target(workspace: 2, fullscreen: video, desktop: nil) == nil, "its own key there leads to the desktop")
    fs.showsDesktop(2)
    check(fs.target(workspace: 2, fullscreen: nil, desktop: 1) == nil, "which is what the workspace shows from then on")
    check(fs.target(workspace: 2, fullscreen: nil, desktop: 2) == video, "its own key on the desktop leads back to the full-screen Space")
    // Reached by app switching: the workspace shows it again; settled on the desktop: the desktop again.
    fs.observe(fullscreen: video, desktop: nil, workspace: 1, living: [video])
    check(fs.target(workspace: 2, fullscreen: nil, desktop: 3) == video, "seen again, it is what the workspace shows")
    check(fs.target(workspace: 1, fullscreen: video, desktop: nil) == nil, "and it keeps its first workspace")
    fs.observe(fullscreen: nil, desktop: 2, workspace: 2, living: [video])
    check(fs.target(workspace: 2, fullscreen: nil, desktop: 3) == nil, "seen on its desktop, the workspace shows the desktop")
    // A second one on the same workspace: the one shown last counts.
    fs.observe(fullscreen: slides, desktop: nil, workspace: 2, living: [video, slides])
    check(fs.target(workspace: 2, fullscreen: nil, desktop: 1) == slides, "of two, the one shown last")
    // The video ends: its Space is gone.
    fs.observe(fullscreen: nil, desktop: 1, workspace: 1, living: [video])
    check(fs.target(workspace: 2, fullscreen: nil, desktop: 1) == nil, "a full-screen Space that is gone is forgotten")
    check(fs.target(workspace: 2, fullscreen: nil, desktop: 2) == video, "the workspace's other one is still a key press away")
    fs.observe(fullscreen: nil, desktop: 1, workspace: 1, living: [])
    check(fs.target(workspace: 2, fullscreen: nil, desktop: 2) == nil, "with none left the key is the desktop's alone")
}

// How busy the Mac is (`systemStatus`).
do {
    typealias Ticks = SystemLoad.Ticks
    let a = Ticks(user: 100, system: 50, idle: 850, nice: 0)
    check(SystemLoad.cpuUsage(from: a, to: Ticks(user: 120, system: 60, idle: 920, nice: 0)) == 0.3, "30 of 100 ticks busy")
    check(SystemLoad.cpuUsage(from: a, to: a) == nil, "no time passed: no figure instead of a division by zero")
    let late = Ticks(user: UInt32.max - 9, system: 0, idle: UInt32.max - 9, nice: 0)
    check(SystemLoad.cpuUsage(from: late, to: Ticks(user: 10, system: 0, idle: 10, nice: 0)) == 0.5, "counters that wrapped around")
    check(SystemLoad.memoryUsed(internalPages: 100, purgeablePages: 20, wiredPages: 10, compressorPages: 5, pageSize: 16384) == 95 * 16384,
          "memory used is apps, wired and compressed, without purgeable")
    check(SystemLoad.memoryUsed(internalPages: 1, purgeablePages: 2, wiredPages: 3, compressorPages: 0, pageSize: 1) == 3,
          "more purgeable than internal pages does not underflow")
    check(SystemLoad.cpuLevel(0.89) == .normal && SystemLoad.cpuLevel(0.9) == .warning, "the processor warns from 90 %")
    check(SystemLoad.gpuUsage(percentages: [25, 40]) == 0.4 && SystemLoad.gpuUsage(percentages: [120]) == 1
          && SystemLoad.gpuUsage(percentages: []) == nil, "the busiest graphics processor counts; none reporting gives no figure")
    check(SystemLoad.gpuLevel(0.89) == .normal && SystemLoad.gpuLevel(0.9) == .warning, "the graphics processor warns from 90 %")
    check([1, 2, 4].map { SystemLoad.memoryLevel(pressure: $0) } == [.normal, .warning, .critical], "memory follows the kernel's pressure")
    check([21, 20, 10].map { SystemLoad.batteryLevel(percent: $0, charging: false) } == [.normal, .warning, .critical]
          && SystemLoad.batteryLevel(percent: 5, charging: true) == .normal, "the battery warns from 20 %, not while it charges")
    check(SystemLoad.diskLevel(free: 10, total: 100) == .normal && SystemLoad.diskLevel(free: 9, total: 100) == .warning
          && SystemLoad.diskLevel(free: 4, total: 100) == .critical && SystemLoad.diskLevel(free: 0, total: 0) == .normal, "disk space warns below 10 % and 5 %")
}

// stacks (`stackWhenFull`): a window without room shares a tile instead of shrinking the others
do {
    let area = CGRect(x: 0, y: 33, width: 1512, height: 949)
    func desktop(_ count: Int = 0) -> Engine {
        let e = Engine(monitors: [Monitor(id: 0, frame: area)])
        (e.gap, e.outerGap, e.allowOverflow, e.stackWhenFull) = (0, 0, false, true)
        e.minTile = CGSize(width: 700, height: 440)
        for id in 0..<count { e.windowAppeared(WindowID(id + 1), floating: false) }
        return e
    }
    let e = desktop(4)
    check(e.stacks().isEmpty && e.tiledFrames().count == 4, "four windows have a tile each")
    let four = e.plan(), next = e.nextTile()
    check(e.plan() == four && e.stacks().isEmpty, "asking for the next tile stacks nothing")
    e.windowAppeared(5, floating: false)
    check(frame(e.plan()[5]) == next, "nextTile names the place on the stack")
    let st = e.stacks()
    check(st.count == 1 && st.first?.windows == [4, 5] && st.first?.front == 5, "the fifth goes on top of the focused one")
    check(e.tiledFrames().count == 4 && e.tiledFrames()[4] == nil, "the covered window is no neighbour of its own")
    let old = frame(four[4])!, now = frame(e.plan()[5])!
    check(now == CGRect(x: old.minX, y: old.minY + 26, width: old.width, height: old.height - 26), "the tabs take the top of the tile")
    check(st.first?.bar == CGRect(x: old.minX, y: old.minY, width: old.width, height: 26), "and nothing of the neighbours")
    check(e.plan()[4] == e.plan()[5], "the covered window has the same frame")
    check((1...3).allSatisfy { e.plan()[WindowID($0)] == four[WindowID($0)] }, "the other tiles stay as they are")
    check(!e.isFloating(4) && Set(e.windows(in: 1)) == [1, 2, 3, 4, 5] && e.windows(in: 1).count == 5, "nobody is lost")
    check(e.nextInStack() && e.focused == 4 && e.stacks().first?.front == 4 && e.stacks().first?.windows == [4, 5], "the key brings the next one up, the tabs keep their order")
    check(e.nextInStack() && e.focused == 5, "and goes round")
    e.setFocused(4)
    check(e.stacks().first?.front == 4, "focusing a covered window (Cmd+Tab) brings it up")
    e.setFocused(1)
    check(!e.nextInStack() && e.focused == 1, "no stack, no change")
    e.windowGone(2)
    check(e.stacks().isEmpty && e.tiledFrames().count == 4, "a closed neighbour gives the stacked window a tile again")

    let c = desktop(6)
    check(c.stacks().first?.windows == [4, 5, 6], "a stack grows")
    c.windowGone(6)
    check(c.focused == 5 && c.stacks().first?.front == 5, "closing the front one shows and focuses the one beside it")
    c.setFocused(4)
    c.windowGone(5)
    check(c.stacks().isEmpty && c.focused == 4 && frame(c.plan()[4]) == old, "a stack of one is an ordinary tile")

    let m = desktop(5)
    m.moveFocused(toWorkspace: 2)
    check(m.stacks().isEmpty && m.windows(in: 2) == [5] && m.focused == 4, "a stacked window can move to another workspace")
    let f = desktop(5)
    f.toggleFloating()
    check(f.isFloating(5) && f.stacks().isEmpty && f.tiledFrames().count == 4, "and float")
    f.toggleFloating()
    check(!f.isFloating(5) && f.stacks().count == 1, "and come back")
    let full = desktop(5)
    full.toggleFullscreen()
    check(full.stacks().isEmpty && frame(full.plan()[5]) == area, "no tabs over a fullscreen window")
    full.nextInStack()
    check(full.currentFullscreen == nil && full.focused == 4, "the next one is not hidden behind it")
    let s = desktop(5)
    s.setFocused(5)
    let before = s.tiledFrames()
    s.swap(before[5]?.minX == 0 ? .right : .left)
    check(s.stacks().first?.windows == [4, 5] && s.tiledFrames()[5]?.minX == 756 - (before[5]?.minX ?? 0), "a stack swaps as a whole")

    // minimums: a pair that fits in no arrangement stacks instead of running past the edge
    let p = desktop(2)
    check(p.noteMinSize(2, want: CGSize(width: 756, height: 949), got: CGSize(width: 1120, height: 949)), "a minimum beside a neighbour is news")
    check(p.noteMinSize(1, want: CGSize(width: 392, height: 949), got: CGSize(width: 1000, height: 949)), "so is the neighbour's")
    _ = p.noteMinSize(2, want: CGSize(width: 1512, height: 475), got: CGSize(width: 1512, height: 772))
    _ = p.noteMinSize(1, want: CGSize(width: 1512, height: 177), got: CGSize(width: 1512, height: 600))
    check(p.stacks().first.map { Set($0.windows) } == [1, 2] && p.tiledFrames().values.first?.width == 1512, "two that fit nowhere share the whole desktop")
    check(p.stacks().first?.front == 2, "with the one in use on top")

    let top = desktop(5)
    top.setFocused(1)
    top.noteOnTop(4)
    check(top.stacks().first?.front == 4 && top.focused == 1, "the tabs follow the window that is really on top")
    top.setFocused(5)
    top.noteOnTop(4)
    check(top.stacks().first?.front == 5, "but not against the focus")

    // off by default, and never beside a rule that is off
    let zero = desktop()
    zero.minTile = .zero
    for id in 1...8 { zero.windowAppeared(WindowID(id), floating: false) }
    check(zero.stacks().isEmpty && zero.tiledFrames().count == 8, "without a minTile nothing stacks")

    // a restart, the windows appearing in any order
    let kept = try! JSONDecoder().decode(SavedLayout.self, from: JSONEncoder().encode(desktop(6).layout()))
    for order in [[1, 2, 3, 4, 5, 6], [6, 5, 4, 3, 2, 1], [5, 1, 6, 2, 4, 3]] as [[WindowID]] {
        let r = desktop()
        r.restore(kept)
        for id in order { r.windowAppeared(id, floating: false) }
        check(r.stacks().first?.windows == [4, 5, 6] && r.tiledFrames().count == 4, "the stack survives a restart (\(order))")
        check((1...3).allSatisfy { r.plan()[WindowID($0)] == four[WindowID($0)] }, "and so do the tiles around it (\(order))")
    }
    let fewer = kept.keeping { $0 != 6 }
    let q = desktop()
    q.restore(fewer)
    for id in [1, 2, 3, 4, 5] as [WindowID] { q.windowAppeared(id, floating: false) }
    check(q.stacks().first?.windows == [4, 5] && (1...3).allSatisfy { q.plan()[WindowID($0)] == four[WindowID($0)] }, "a front window that is gone leaves its tile to the others")
    let oldFile = #"{"workspaces":{"1":{"tiles":{"window":{"_0":7}},"floating":[],"free":false}}}"#
    check((try? JSONDecoder().decode(SavedLayout.self, from: Data(oldFile.utf8)))?.windows == [7], "a file from before there were stacks still loads")
}

// random windows with stacks: nobody is lost, tiles never overlap, none is below the smallest size
do {
    var seed: UInt64 = 0x57ac
    func rnd(_ n: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int((seed >> 33) % UInt64(n))
    }
    var lost = 0, overlapping = 0, small = 0, unfocused = 0, unsettled = 0, broken = 0
    for run in 0..<80 {
        let e = Engine(monitors: [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1512, height: 949))])
        (e.gap, e.outerGap, e.allowOverflow, e.stackWhenFull) = (CGFloat(run % 2 * 8), CGFloat(run % 2 * 8), run % 3 == 0, true)
        e.minTile = CGSize(width: 700, height: 440)
        var mins = [WindowID: CGSize](), next: WindowID = 1
        for _ in 0..<40 {
            let ids = mins.keys.sorted()
            switch rnd(8) {
            case 0...3 where mins.count < 9, 0...7 where mins.isEmpty:
                // Half of the runs with apps that insist on a size.
                mins[next] = run % 4 < 2 ? .zero : CGSize(width: 200 + rnd(8) * 100, height: 150 + rnd(6) * 80)
                e.windowAppeared(next, floating: false, minSize: rnd(2) == 0 ? mins[next] : nil)
                next += 1
            case 4: e.setFocused(ids[rnd(ids.count)])
            case 5: e.nextInStack()
            case 6: e.swap([.left, .right, .up, .down][rnd(4)])
            default:
                let gone = ids[rnd(ids.count)]
                e.windowGone(gone)
                mins[gone] = nil
            }
            func frames() -> [(WindowID, CGRect)] {
                let plan = e.plan()
                return mins.keys.sorted().compactMap { id in e.isFloating(id) ? nil : frame(plan[id]).map { (id, $0) } }
            }
            var rounds = 0
            while e.tiledFrames().count > 1, let (id, f) = frames().first(where: { $0.1.width + 8 < mins[$0.0]!.width || $0.1.height + 8 < mins[$0.0]!.height }) {
                if !e.noteMinSize(id, want: f.size, got: CGSize(width: max(f.width, mins[id]!.width), height: max(f.height, mins[id]!.height))) { break }
                rounds += 1
                if rounds > 60 { unsettled += 1; break }
            }
            if Set(e.windows(in: 1)) != Set(mins.keys) || e.windows(in: 1).count != mins.count { lost += 1 }
            let tiles = Array(e.tiledFrames().values)
            for i in 0..<tiles.count { for j in (i + 1)..<max(tiles.count, i + 1) {
                let o = tiles[i].intersection(tiles[j])
                if o.width > 0.5 && o.height > 0.5 { overlapping += 1 }
            } }
            if run % 4 < 2 { small += tiles.filter { $0.width < 700 || $0.height < 440 - 26 }.count }
            if let f = e.focused, !e.isFloating(f), e.tiledFrames()[f] == nil { unfocused += 1 }
            if e.stacks().contains(where: { $0.windows.count < 2 || !$0.windows.contains($0.front) }) { broken += 1 }
        }
    }
    check(lost == 0, "random stacks: every window stays once (\(lost) steps not)")
    check(overlapping == 0, "random stacks: tiles never overlap (\(overlapping) pairs)")
    check(small == 0, "random stacks: no tile below minTile (\(small))")
    check(unfocused == 0, "random stacks: the focused window is never a covered one (\(unfocused) steps)")
    check(unsettled == 0, "random stacks: minimums settle (\(unsettled) steps not)")
    check(broken == 0, "random stacks: no stack of one (\(broken) steps)")
}

if failures == 0 {
    print("OK - \(checks) checks passed")
} else {
    print("\(failures) of \(checks) checks failed")
    exit(1)
}
