import CoreGraphics

public enum Placement: Equatable {
    case frame(CGRect)
    /// Parked off the corner of this monitor (inactive workspace).
    case hidden(monitor: Int)
}

public struct Monitor: Equatable {
    public var id: Int
    public var frame: CGRect
    public init(id: Int, frame: CGRect) {
        self.id = id
        self.frame = frame
    }

    /// `r` shrunk to whole points on every edge. The usable area of a screen (beside a Dock of any size) and an
    /// outer gap from the config need not be integral; apps round a fractional frame each in their own way, which
    /// left tiles a pixel apart or overlapping and frames that never quite matched the plan.
    public static func aligned(_ r: CGRect) -> CGRect {
        let minX = r.minX.rounded(.up), minY = r.minY.rounded(.up)
        let maxX = r.maxX.rounded(.down), maxY = r.maxY.rounded(.down)
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }
}

/// Workspaces, focus and layout decisions. Knows nothing about macOS: windows are opaque ids,
/// frames are plain rectangles in whatever coordinate space the caller uses.
public final class Engine {
    final class Workspace {
        let number: Int
        var monitor: Int
        let tree = DwindleTree()
        var floating = [WindowID]()
        var fullscreen: WindowID?
        var lastFocused: WindowID?
        /// Free (Omarchy's floating workspace): every window floats where it is and calmtile leaves it alone. The
        /// tree is kept, so switching back restores the layout.
        var free = false
        /// Stacked windows: two or more that share one tile, in the order of their tabs. The tree holds the front one.
        var stacks = [[WindowID]]()

        init(number: Int, monitor: Int) {
            self.number = number
            self.monitor = monitor
        }

        /// Every window with a tile, those behind another one in its stack included.
        var tiled: [WindowID] { return stacks.isEmpty ? tree.windows : tree.windows.flatMap { stack(of: $0) ?? [$0] } }
        var all: [WindowID] { return tiled + floating }

        func stack(of id: WindowID) -> [WindowID]? { return stacks.first { $0.contains(id) } }
        /// The window the tree holds for `id`: itself, or the front one of its stack. Nil when it is not tiled.
        func front(of id: WindowID) -> WindowID? {
            if tree.contains(id) { return id }
            return stack(of: id)?.first { tree.contains($0) }
        }
    }

    public var gap: CGFloat = 8
    public var outerGap: CGFloat = 8
    /// Which monitor a workspace lives on (clamped to the monitors that exist).
    public var preferredMonitor: (Int) -> Int = { $0 <= 5 ? 0 : 1 }

    /// A window that does not fit its workspace may move to another one. Off when workspaces are real macOS
    /// Spaces, where calmtile cannot move windows between them; windows then always tile where they are.
    public var allowOverflow = true
    /// A tile is not split below this size (0 turns the rule off). While `allowOverflow` is on the new window goes to
    /// another workspace instead, otherwise to another tile with room, and to the largest one when none has.
    public var minTile = CGSize(width: 420, height: 280)
    /// A new window that would push a tile below `minTile`, or a minimum size that fits in no arrangement, shares the
    /// focused window's tile instead (a stack) of shrinking the others, floating or going to another workspace.
    public var stackWhenFull = false
    /// Height of the tabs above a stack; its windows get the rest of the tile.
    public var stackBar: CGFloat = 26
    /// Windows without room go to another workspace.
    private var spills: Bool { return allowOverflow && !stackWhenFull }

    public private(set) var monitors: [Monitor]
    public private(set) var focused: WindowID?
    public private(set) var currentWorkspace = 1
    public private(set) var previousWorkspace = 1

    private var workspaces = [Int: Workspace]()
    /// Minimum sizes apps turned out to insist on (window -> size, 0 = no limit on that axis).
    private var minSizes = [WindowID: CGSize]()
    /// The part of `minSizes` that was not measured on the window itself but on others of its app (0 = none). It places a
    /// window right the first time; it never makes one float or leave the workspace (`dropGuesses`).
    private var guessed = [WindowID: CGSize]()
    /// Windows floating only because the desktop could not hold their minimum (desktops mode), not by the user's choice.
    private var floatedForRoom = Set<WindowID>()
    /// Windows that cannot be resized but tile anyway (`tileFixedApps`): their tile is exactly this size.
    private var fixedSizes = [WindowID: CGSize]()
    /// What a window that snaps to its own grid really takes of a tile, per tile size.
    private var gridFits = [WindowID: [(tile: CGSize, fit: CGSize)]]()
    /// Workspaces the user moved to another monitor by hand (workspace -> monitor).
    private var monitorOverride = [Int: Int]()
    private var visible = [Int: Int]()          // monitor id -> workspace number
    private var home = [WindowID: Int]()        // window -> workspace number
    private var floatFrames = [WindowID: CGRect]()
    /// The scratchpad: windows that belong to no workspace (home == 0) and pop up on demand.
    private var scratch = [WindowID]()
    public private(set) var scratchShown: WindowID?

    /// The arrangement of an earlier run, and its windows that have not appeared yet.
    private var saved = SavedLayout()
    private var awaited = Set<WindowID>()
    /// Windows that float by a rule of the config or their kind. They are not part of a saved arrangement: the rules
    /// decide again after a restart, as they may have changed.
    private var ruled = Set<WindowID>()

    public init(monitors: [Monitor]) {
        self.monitors = monitors.isEmpty ? [Monitor(id: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))] : monitors
        _ = ensure(1)
        visible[workspaces[1]!.monitor] = 1
    }

    // MARK: - Queries

    public func workspaceOf(_ id: WindowID) -> Int? { return home[id] }
    public func isFloating(_ id: WindowID) -> Bool {
        if home[id] == 0 { return true }
        guard let n = home[id], let ws = workspaces[n] else { return false }
        return ws.free || ws.floating.contains(id)
    }
    /// Workspace `n` is free: its windows float and are not arranged.
    public func isFree(_ n: Int) -> Bool { return workspaces[n]?.free ?? false }
    public var currentFullscreen: WindowID? { return workspaces[currentWorkspace]?.fullscreen }
    public func visibleWorkspace(on monitor: Int) -> Int? { return visible[monitor] }
    public var windowCount: Int { return home.count }
    public var workspaceNumbers: [Int] { return workspaces.keys.sorted() }
    /// Windows of a workspace in tree order, floating ones last.
    public func windows(in n: Int) -> [WindowID] { return workspaces[n]?.all ?? [] }
    public var scratchpadWindows: [WindowID] { return scratch }

    /// Tiled frames of the current workspace (what directional focus navigates).
    public func tiledFrames() -> [WindowID: CGRect] {
        guard let ws = workspaces[currentWorkspace], !ws.free else { return [:] }
        return tileFrames(ws)
    }

    /// The tile of every window the tree holds, below the tabs where it is the front one of a stack.
    private func tileFrames(_ ws: Workspace) -> [WindowID: CGRect] {
        var out = ws.tree.frames(in: rect(of: ws), gap: gap)
        for s in ws.stacks {
            guard let front = s.first(where: { out[$0] != nil }), let f = out[front] else { continue }
            let bar = min(stackBar, f.height)
            out[front] = CGRect(x: f.minX, y: f.minY + bar, width: f.width, height: f.height - bar)
        }
        return out
    }

    public struct Stack: Equatable {
        /// In the order of the tabs.
        public let windows: [WindowID]
        public let front: WindowID
        /// Where the tabs go, right above the front window.
        public let bar: CGRect
    }

    /// The stacks of the current workspace.
    public func stacks() -> [Stack] {
        guard let ws = workspaces[currentWorkspace], !ws.free, ws.fullscreen == nil, !ws.stacks.isEmpty else { return [] }
        let frames = tileFrames(ws)
        return ws.stacks.compactMap { s in
            guard let front = s.first(where: { frames[$0] != nil }), let f = frames[front] else { return nil }
            return Stack(windows: s, front: front, bar: CGRect(x: f.minX, y: f.minY - stackBar, width: f.width, height: stackBar))
        }
    }

    /// Where the next tiled window would go on the current workspace, without adding one; nil when it would not
    /// tile there (no room in parked mode, or a window in fullscreen covers the workspace).
    /// `minSize` as in `windowAppeared`.
    public func nextTile(minSize: CGSize? = nil) -> CGRect? {
        guard let ws = workspaces[currentWorkspace], !ws.free, ws.fullscreen == nil, !spills || fits(into: ws) else { return nil }
        let probe = WindowID.max
        // On a copy: the splits may turn to make room, and guesses may be dropped.
        let before = (ws.tree.root, ws.tree.overflowing, minSizes, guessed, ws.stacks, saved)
        ws.tree.root = ws.tree.root?.copy()
        guess(minSize, for: probe)
        insertTiled(probe, into: ws)
        defer { (ws.tree.root, ws.tree.overflowing, minSizes, guessed, ws.stacks, saved) = before }
        return tileFrames(ws)[probe]
    }

    // MARK: - Events from the platform

    public func setMonitors(_ new: [Monitor]) {
        guard !new.isEmpty, new != monitors else { return }
        monitors = new
        visible = [:]
        for ws in workspaces.values.sorted(by: { $0.number < $1.number }) {
            ws.monitor = clampedMonitor(ws.number)
            if visible[ws.monitor] == nil { visible[ws.monitor] = ws.number }
        }
        if let cur = workspaces[currentWorkspace] { visible[cur.monitor] = cur.number }
    }

    /// A new window. `workspace` names the one it opened on when that is known (real macOS desktops); otherwise
    /// it joins the current workspace.
    /// `fixedSize` tiles a window that cannot be resized at that size; the neighbours get the rest.
    /// `minSize` is what other windows of its app insisted on, a guess for this one.
    /// A window of the restored arrangement goes back to its place there, unless a rule floats it (`floating`).
    public func windowAppeared(_ id: WindowID, floating: Bool, frame: CGRect? = nil, workspace: Int? = nil,
                               fixedSize: CGSize? = nil, minSize: CGSize? = nil) {
        guard home[id] == nil else { return }
        guess(minSize, for: id)
        if floating { ruled.insert(id) }
        if awaited.remove(id) != nil, !floating, reappeared(id, workspace: workspace, fixedSize: fixedSize) { return }
        if !floating, let f = fixedSize { fixedSizes[id] = f }
        let ws = ensure(workspace ?? currentWorkspace)
        home[id] = ws.number
        if floating {
            ws.floating.append(id)
            if let f = frame { floatFrames[id] = f }
        } else if !spills || fits(into: ws) {
            // Without another workspace to overflow to, a window tiles however small its tile gets (Hyprland).
            insertTiled(id, into: ws)
        } else if let other = roomyWorkspace(after: ws) {
            // No room here without overlapping or squeezing: it opens on the next workspace with room.
            let target = ensure(other)
            home[id] = other
            insertTiled(id, into: target)
            target.lastFocused = id
            focused = id
            switchWorkspace(other)
            focused = id
            return
        } else {
            // Nowhere to go: a centred floating window.
            ws.floating.append(id)
            floatFrames[id] = centered(CGSize(width: monitors[ws.monitor].frame.width * 0.6,
                                              height: monitors[ws.monitor].frame.height * 0.7), on: ws.monitor)
        }
        ws.lastFocused = id
        if ws.number == currentWorkspace { focused = id }
    }

    /// Turn a tiled window into a floating one at `frame` (title rules: playlists, inspectors, DevTools).
    public func makeFloating(_ id: WindowID, frame: CGRect) {
        guard let n = home[id], n != 0, let ws = workspaces[n], ws.front(of: id) != nil else { return }
        removeTile(id, from: ws)
        ws.floating.append(id)
        ruled.insert(id)
        if ws.fullscreen == id { ws.fullscreen = nil }
        floatFrames[id] = frame
        useRoom(in: ws)
    }

    public func fixedSize(of id: WindowID) -> CGSize? { return fixedSizes[id] }

    /// A fixed-size window changed its size by itself (the Simulator rotated or zoomed its device): its tile follows.
    public func setFixedSize(_ id: WindowID, _ size: CGSize) {
        guard fixedSizes[id] != nil else { return }
        fixedSizes[id] = size
    }

    /// The app could not get as small as its tile. Remember the size it insists on so the neighbours make
    /// room; when even that cannot fit the workspace, it floats at that size instead.
    /// `natural` says where the app had put a window before it was tiled: a window that ends up floating goes back
    /// there instead of keeping the size it was squeezed to (a 720 x 46 strip, measured).
    /// True when the layout changes because of it, so it has to be placed again.
    @discardableResult
    public func noteMinSize(_ id: WindowID, want: CGSize, got: CGSize, natural: (WindowID) -> CGRect? = { _ in nil }) -> Bool {
        guard let n = home[id], n != 0, let ws = workspaces[n], ws.front(of: id) != nil else { return false }
        let tooWide = got.width > want.width + 8, tooHigh = got.height > want.height + 8
        guard tooWide || tooHigh else { return false }
        // Only the axis measured here changes. Forgetting the other one made each flip of a split look like it fits, so
        // two windows that fit in no arrangement swapped between side by side and stacked for good (Quartet and Chrome).
        let known = minSizes[id] ?? .zero
        let m = CGSize(width: tooWide ? got.width : known.width, height: tooHigh ? got.height : known.height)
        // Past the screen edge on purpose, and nothing new about its size: there is nothing to place again.
        if ws.tree.overflowing, abs(m.width - known.width) <= 8, abs(m.height - known.height) <= 8 { return false }
        minSizes[id] = m
        if let g = guessed[id] { guessed[id] = CGSize(width: tooWide ? 0 : g.width, height: tooHigh ? 0 : g.height) }
        let area = rect(of: ws)
        if !hasRoom(ws) {
            // Without overflow to another workspace (desktops mode) another arrangement of the same windows may hold
            // every minimum: flip splits before giving a window up. With overflow the window moves on instead.
            if !spills, rearrange(ws) { return true }
            // Only what was measured makes a window float or leave.
            if dropGuesses(in: ws) { return true }
            if stackWhenFull, stackToFit(id, in: ws) { return true }
            if !spills, overflowPair(ws) { return true }
            // Cannot sit beside its neighbours without overlapping them: move it to a workspace with room.
            if let other = roomyWorkspace(after: ws, needing: m) {
                removeTile(id, from: ws)
                if ws.lastFocused == id { ws.lastFocused = ws.tree.windows.last ?? ws.floating.last }
                let target = ensure(other)
                home[id] = other
                insertTiled(id, into: target)
                target.lastFocused = id
                switchWorkspace(other)
                focused = id
            } else {
                // Which window floats: the one asking for the largest share of the desktop, not whichever was measured
                // last, so the others have the room.
                let out = ws.tiled.filter { fixedSizes[$0] == nil }.max { share($0, of: area) < share($1, of: area) } ?? id
                let tile = ws.front(of: out).flatMap { tileFrames(ws)[$0] }?.size ?? .zero
                let least = minSizes[out] ?? .zero
                removeTile(out, from: ws)
                if ws.lastFocused == out { ws.lastFocused = ws.tree.windows.last ?? ws.floating.last }
                if spills { minSizes[out] = nil } else { floatedForRoom.insert(out) }
                ws.floating.append(out)
                ws.tree.overflowing = false
                floatFrames[out] = natural(out) ?? centered(CGSize(width: max(tile.width, least.width),
                                                                   height: max(tile.height, least.height)), on: ws.monitor)
            }
        }
        return true
    }

    /// How much of the desktop a window insists on, along the axis where that is most.
    private func share(_ w: WindowID, of area: CGRect) -> CGFloat {
        let s = fixedSizes[w] ?? minSizes[w] ?? .zero
        return max(s.width / area.width, s.height / area.height)
    }

    /// Do the known minimum sizes fit the workspace as it is arranged?
    private func hasRoom(_ ws: Workspace) -> Bool {
        let area = rect(of: ws), need = ws.tree.minimum(gap: gap)
        return need.width <= area.width && need.height <= area.height
    }

    /// Desktops mode, minimums that do not fit the current arrangement: flip splits, else regroup the windows. False
    /// when neither helps, which leaves the tree as it was.
    private func rearrange(_ ws: Workspace) -> Bool {
        let area = rect(of: ws)
        guard ws.tree.rearrangeToFit(in: area, gap: gap) || ws.tree.regroupToFit(in: area, gap: gap) else { return false }
        ws.tree.overflowing = false
        return true
    }

    /// Two windows that fit in no arrangement stay side by side without overlapping: the one asking for the largest
    /// share of the desktop first, the other past the right edge (Quartet of 1051 x 816 and the App Store on
    /// 1440 x 900). False for any other number of windows.
    private func overflowPair(_ ws: Workspace) -> Bool {
        let area = rect(of: ws), two = ws.tree.windows
        guard two.count == 2, let large = two.max(by: { share($0, of: area) < share($1, of: area) }) else { return false }
        return ws.tree.placeSideBySide(first: large)
    }

    private func guess(_ size: CGSize?, for id: WindowID) {
        guard let s = size, s.width > 0 || s.height > 0 else { return }
        minSizes[id] = s
        guessed[id] = s
    }

    /// Forget the minimums on this workspace that were only guessed; the windows are measured instead. True when there
    /// were any.
    private func dropGuesses(in ws: Workspace) -> Bool {
        var any = false
        for id in ws.tiled {
            guard let g = guessed.removeValue(forKey: id), g.width > 0 || g.height > 0, let m = minSizes[id] else { continue }
            minSizes[id] = CGSize(width: g.width > 0 ? 0 : m.width, height: g.height > 0 ? 0 : m.height)
            any = true
        }
        return any
    }

    /// Windows that floated for lack of room tile again as soon as the desktop can hold them, or once two windows can
    /// share it. Left floating one would stay on top of neighbours that have room to spare (Quartet over Chrome after
    /// the App Store closed).
    private func rejoinFloated(in ws: Workspace) {
        guard !spills, !ws.free else { return }
        for back in ws.floating where floatedForRoom.contains(back) {
            if stackWhenFull, !hasSpot(for: back, in: ws) { continue }
            let before = (ws.tree.root, ws.tree.overflowing)
            ws.tree.root = ws.tree.root?.copy()
            place(back, into: ws)
            guard hasRoom(ws) || rearrange(ws) || overflowPair(ws) else {
                (ws.tree.root, ws.tree.overflowing) = before
                continue
            }
            floatedForRoom.remove(back)
            ws.floating.removeAll { $0 == back }
            floatFrames[back] = nil
        }
    }

    /// The app took a little less than its tile because it snaps to its own grid (Terminal: whole character cells).
    /// Remember that for this tile size, so the neighbours take the rest and no strip of desktop shows between
    /// windows. True when the layout changes because of it. A difference above one large cell is not a grid.
    public func noteFit(_ id: WindowID, tile: CGSize, got: CGSize) -> Bool {
        let dw = tile.width - got.width, dh = tile.height - got.height
        let snapW = dw >= 1 && dw <= 32, snapH = dh >= 1 && dh <= 32
        guard snapW || snapH else { return false }
        let fit = CGSize(width: snapW ? tile.width - dw.rounded(.up) : tile.width,
                         height: snapH ? tile.height - dh.rounded(.up) : tile.height)
        var known = gridFits[id] ?? []
        if known.contains(where: { $0.tile == tile && $0.fit == fit }) { return false }
        known.removeAll { $0.tile == tile }
        known.append((tile, fit))
        gridFits[id] = Array(known.suffix(16))   // resizing by hand passes through many sizes
        return true
    }

    public func snapsToGrid(_ id: WindowID) -> Bool { return gridFits[id] != nil }

    /// The next workspace (wrapping, same monitor) that can take one more window without overlap.
    private func roomyWorkspace(after ws: Workspace, needing m: CGSize = .zero) -> Int? {
        guard spills else { return nil }
        for step in 1...9 {
            let n = (ws.number - 1 + step) % 9 + 1
            guard n != ws.number, clampedMonitor(n) == ws.monitor else { continue }
            guard let cand = workspaces[n] else { return n }
            if cand.tree.windows.isEmpty { return n }
            let area = rect(of: cand)
            let need = cand.tree.minimum(gap: gap)
            if fits(into: cand), need.width + m.width + gap <= area.width { return n }
        }
        return nil
    }

    /// The app cannot get as small as its tile (minimum size): let it float at the size it insists on.
    public func floatTooBig(_ id: WindowID, actual: CGSize) {
        guard let n = home[id], n != 0, let ws = workspaces[n], ws.front(of: id) != nil else { return }
        removeTile(id, from: ws)
        ws.floating.append(id)
        if ws.fullscreen == id { ws.fullscreen = nil }
        floatFrames[id] = centered(actual, on: ws.monitor)
    }

    private func centered(_ size: CGSize, on monitor: Int) -> CGRect {
        let m = monitors[monitor].frame
        let w = min(size.width, m.width), h = min(size.height, m.height)
        return CGRect(x: (m.midX - w / 2).rounded(), y: (m.midY - h / 2).rounded(), width: w.rounded(), height: h.rounded())
    }

    /// Would splitting the tile next to the focus keep both halves at least `minTile`?
    private func fits(into ws: Workspace) -> Bool {
        guard minTile.width > 0 || minTile.height > 0, !ws.tree.windows.isEmpty else { return true }
        let frames = ws.tree.frames(in: rect(of: ws), gap: gap)
        let near = ws.lastFocused.flatMap { ws.tree.contains($0) ? $0 : nil } ?? ws.tree.windows.last!
        guard let f = frames[near] else { return true }
        if f.width >= f.height { return (f.width - gap) / 2 >= minTile.width }
        return (f.height - gap) / 2 >= minTile.height
    }

    public func windowGone(_ id: WindowID) {
        guard let n = home.removeValue(forKey: id) else { return }
        minSizes[id] = nil
        guessed[id] = nil
        ruled.remove(id)
        fixedSizes[id] = nil
        gridFits[id] = nil
        if n == 0 {
            scratch.removeAll { $0 == id }
            floatFrames[id] = nil
            if scratchShown == id { scratchShown = nil }
            if focused == id { focused = workspaces[currentWorkspace]?.lastFocused }
            return
        }
        guard let ws = workspaces[n] else { return }
        detach(id, from: ws)
        floatFrames[id] = nil
        if focused == id { focused = (n == currentWorkspace) ? ws.lastFocused : nil }
    }

    /// The OS reports which window has focus (click, app switch).
    public func setFocused(_ id: WindowID) {
        if home[id] == 0 {
            if scratchShown == id { focused = id }   // a hidden scratchpad window cannot take focus
            return
        }
        guard let n = home[id], let ws = workspaces[n], visible[ws.monitor] == n else { return }
        bringToFront(id, in: ws)
        focused = id
        ws.lastFocused = id
        if currentWorkspace != n {
            previousWorkspace = currentWorkspace
            currentWorkspace = n
        }
    }

    /// Remember where a floating window actually is, so it returns there after a workspace switch.
    public func noteFloatFrame(_ id: WindowID, _ frame: CGRect) {
        guard isFloating(id) else { return }
        floatFrames[id] = frame
    }

    // MARK: - An earlier run's arrangement

    /// The arrangement as it is now. Workspaces whose windows have not been seen yet since the start (desktops mode lists
    /// only the desktop shown) keep what was restored.
    public func layout() -> SavedLayout {
        var out = SavedLayout()
        for (n, ws) in saved.workspaces where ws.windows.contains(where: { awaited.contains($0) }) { out.workspaces[n] = ws }
        for ws in workspaces.values where !ws.all.isEmpty {
            out.workspaces[ws.number] = SavedLayout.Workspace(
                tiles: ws.tree.saved,
                floating: ws.floating.filter { !ruled.contains($0) }.map { .init(id: $0, frame: floatFrames[$0], forRoom: floatedForRoom.contains($0)) },
                free: ws.free, stacks: ws.stacks.isEmpty ? nil : ws.stacks)
        }
        if allowOverflow { out.current = currentWorkspace }
        return out
    }

    /// Windows of `layout` go back to their places as they appear.
    public func restore(_ layout: SavedLayout) {
        saved = layout
        awaited = Set(layout.windows).subtracting(home.keys)
        if allowOverflow, let n = layout.current { switchWorkspace(n) }
    }

    /// Put a window of the restored arrangement back. False when it is on another desktop than it was.
    private func reappeared(_ id: WindowID, workspace: Int?, fixedSize: CGSize?) -> Bool {
        guard let (n, was) = saved.workspaces.first(where: { $0.value.windows.contains(id) }), workspace ?? n == n else { return false }
        let ws = ensure(n)
        if let f = was.floating.first(where: { $0.id == id }) {
            ws.floating.append(id)
            floatFrames[id] = f.frame
            if f.forRoom { floatedForRoom.insert(id) }
        } else {
            if let f = fixedSize { fixedSizes[id] = f }
            if rejoinedStack(id, on: n, in: ws) { return true }
            // None of its neighbours is back yet but other windows are: an ordinary new tile.
            if let t = saved.workspaces[n]?.tiles, !ws.tree.restore(id, from: t) { place(id, into: ws) }
        }
        if ws.all.count == 1 { ws.free = was.free }
        home[id] = n
        if ws.lastFocused == nil { ws.lastFocused = id }
        if n == currentWorkspace, focused == nil { focused = id }
        return true
    }

    // MARK: - Commands

    public func switchWorkspace(_ n: Int) {
        guard n != currentWorkspace || workspaces[n] == nil else { return }
        let ws = ensure(n)
        previousWorkspace = currentWorkspace
        currentWorkspace = n
        visible[ws.monitor] = n
        focused = ws.lastFocused ?? ws.tree.windows.first ?? ws.floating.first
    }

    /// The window now lives on workspace `n` (macOS moved it to another Space): re-home it without switching.
    public func relocate(_ id: WindowID, to n: Int) {
        guard let old = home[id], old != 0, old != n, let from = workspaces[old] else { return }
        let wasFloating = from.floating.contains(id)
        let frame = floatFrames[id]
        detach(id, from: from)
        let to = ensure(n)
        home[id] = n
        if wasFloating {
            to.floating.append(id)
            floatFrames[id] = frame
        } else {
            insertTiled(id, into: to)
        }
        to.lastFocused = id
        if focused == id && currentWorkspace == old { focused = from.lastFocused }
    }

    /// Bring a window into view and focus it, switching workspace if it lives on another one.
    public func activate(_ id: WindowID) {
        if home[id] == 0 {
            scratch.removeAll { $0 == id }
            scratch.append(id)
            scratchShown = id
            focused = id
            return
        }
        guard let n = home[id], let ws = workspaces[n] else { return }
        switchWorkspace(n)
        bringToFront(id, in: ws)
        focused = id
        ws.lastFocused = id
    }

    /// AeroSpace `move-workspace-to-monitor --wrap-around next`: the current workspace goes to the next monitor.
    public func moveWorkspaceToNextMonitor() {
        guard monitors.count > 1, let ws = workspaces[currentWorkspace] else { return }
        let old = ws.monitor
        let new = (old + 1) % monitors.count
        monitorOverride[ws.number] = new
        ws.monitor = new
        visible[new] = ws.number
        // The monitor it left shows another workspace that lives there, if any.
        visible[old] = workspaces.values.sorted { $0.number < $1.number }.first { $0.monitor == old && $0.number != ws.number }?.number
    }

    public func backAndForth() { switchWorkspace(previousWorkspace) }

    public func moveFocused(toWorkspace n: Int) {
        if let id = focused, home[id] == 0 { unscratch(id, to: n); return }
        guard let id = focused, let from = home[id], let src = workspaces[from], n != from else { return }
        let wasFloating = src.floating.contains(id)
        detach(id, from: src)
        let dest = ensure(n)
        if wasFloating { dest.floating.append(id) } else { insertTiled(id, into: dest) }
        home[id] = n
        dest.lastFocused = id
        focused = src.lastFocused
    }

    // MARK: - Scratchpad

    /// Put a window into the scratchpad (hidden, floating, centred when shown). `show` pops it up at once.
    public func moveToScratchpad(_ id: WindowID, show: Bool = false) {
        guard let n = home[id], n != 0, let src = workspaces[n] else { return }
        let wasFocused = focused == id
        detach(id, from: src)
        scratch.append(id)
        home[id] = 0
        floatFrames[id] = scratchFrame()
        if wasFocused { focused = src.lastFocused }
        if show {
            scratchShown = id
            focused = id
        }
    }

    /// The focused window goes to the scratchpad; a scratchpad window comes back to this workspace.
    public func moveFocusedToScratchpad() {
        guard let id = focused, let n = home[id] else { return }
        if n == 0 { unscratch(id, to: currentWorkspace) } else { moveToScratchpad(id) }
    }

    /// Show the most recent scratchpad window, or hide it again. False when the scratchpad is empty.
    @discardableResult
    public func toggleScratchpad() -> Bool {
        if scratchShown != nil {
            scratchShown = nil
            focused = workspaces[currentWorkspace]?.lastFocused
            return true
        }
        guard let id = scratch.last else { return false }
        scratchShown = id
        focused = id
        return true
    }

    private func unscratch(_ id: WindowID, to n: Int) {
        scratch.removeAll { $0 == id }
        if scratchShown == id { scratchShown = nil }
        let ws = ensure(n)
        ws.floating.append(id)
        home[id] = n
        ws.lastFocused = id
        focused = (n == currentWorkspace) ? id : workspaces[currentWorkspace]?.lastFocused
    }

    private func scratchFrame() -> CGRect {
        let m = monitors[min(workspaces[currentWorkspace]?.monitor ?? 0, monitors.count - 1)].frame
        let w = (m.width * 0.7).rounded()
        let h = (m.height * 0.6).rounded()
        return CGRect(x: (m.midX - w / 2).rounded(), y: (m.midY - h / 2).rounded(), width: w, height: h)
    }

    @discardableResult
    public func focus(_ d: Direction) -> Bool {
        guard let id = focused, let ws = workspaces[currentWorkspace] else { return false }
        guard let target = Engine.neighbor(of: id, in: tiledFrames(), direction: d) else { return false }
        focused = target
        ws.lastFocused = target
        return true
    }

    /// Swap the focused window with its neighbour in `d`.
    public func swap(_ d: Direction) {
        guard let id = focused, let ws = workspaces[currentWorkspace],
              let other = Engine.neighbor(of: id, in: tiledFrames(), direction: d) else { return }
        ws.tree.swap(id, other)
    }

    public func resize(_ d: Direction, amount: CGFloat = 0.05) {
        guard let id = focused, let ws = workspaces[currentWorkspace] else { return }
        ws.tree.moveDivider(of: id, direction: d, amount: amount, in: rect(of: ws), gap: gap)
    }

    public func resizeSmart(grow: Bool, amount: CGFloat = 0.05) {
        guard let id = focused, let ws = workspaces[currentWorkspace] else { return }
        ws.tree.resizeSmart(of: id, grow: grow, amount: amount, in: rect(of: ws), gap: gap)
    }

    /// Exchange two tiled windows of the current workspace (mouse drop).
    public func swapWindows(_ a: WindowID, _ b: WindowID) {
        guard let ws = workspaces[currentWorkspace] else { return }
        ws.tree.swap(a, b)
    }

    /// A tiled window was dropped at `p`. Near an edge of another tile (its outer quarter) it goes there, on that side;
    /// in the middle the two swap places, and also where that side is taken: it is there already, or the minimum sizes
    /// do not fit that way. False when there is no other tile at `p`.
    @discardableResult
    public func drop(_ id: WindowID, at p: CGPoint) -> Bool {
        guard let ws = workspaces[currentWorkspace], ws.tree.contains(id),
              let (target, f) = tiledFrames().first(where: { $0.key != id && $0.value.contains(p) }) else { return false }
        let x = (p.x - f.minX) / f.width, y = (p.y - f.minY) / f.height
        let edges: [(Direction, CGFloat)] = [(.left, x), (.right, 1 - x), (.up, y), (.down, 1 - y)]
        let near = edges.min { $0.1 < $1.1 }!
        if near.1 < 0.25, ws.tree.move(id, beside: target, on: near.0, in: rect(of: ws), gap: gap) { return true }
        ws.tree.swap(id, target)
        return true
    }

    /// The user resized a tiled window by its edges, from `old` to `new`: the dividers there follow. False when none
    /// does (an edge of the screen).
    @discardableResult
    public func resized(_ id: WindowID, from old: CGRect, to new: CGRect) -> Bool {
        guard let ws = workspaces[currentWorkspace], !ws.free, ws.tree.contains(id) else { return false }
        var any = false
        for (side, delta) in [(Direction.left, new.minX - old.minX), (.right, new.maxX - old.maxX),
                              (.up, new.minY - old.minY), (.down, new.maxY - old.maxY)] where abs(delta) > 3 {
            if ws.tree.moveEdge(of: id, side, by: delta, in: rect(of: ws), gap: gap) { any = true }
        }
        return any
    }

    /// Every divider of the current workspace back to the middle.
    public func balance() { workspaces[currentWorkspace]?.tree.balance() }

    /// The mouse resize (`resizeBy`) is over.
    public func endResize() {
        guard let ws = workspaces[currentWorkspace] else { return }
        ws.tree.endDrag(in: rect(of: ws), gap: gap)
    }

    /// Mouse resize of the focused tiled window: dividers follow the pointer by `dx`/`dy` pixels.
    public func resizeBy(dx: CGFloat, dy: CGFloat) {
        guard let id = focused, let ws = workspaces[currentWorkspace] else { return }
        ws.tree.dragDividers(of: id, dx: dx, dy: dy, in: rect(of: ws), gap: gap)
    }

    public func toggleSplit() {
        guard let id = focused, let ws = workspaces[currentWorkspace] else { return }
        ws.tree.toggleSplit(of: id)
    }

    public func toggleFloating() {
        guard let id = focused, let ws = workspaces[currentWorkspace], !ws.free else { return }
        if let i = ws.floating.firstIndex(of: id) {
            ws.floating.remove(at: i)
            floatedForRoom.remove(id)
            floatFrames[id] = nil
            insertTiled(id, into: ws)
        } else if let f = tiledFrames()[id] {
            removeTile(id, from: ws)
            ws.floating.append(id)
            floatFrames[id] = f.insetBy(dx: 24, dy: 24)
            if ws.fullscreen == id { ws.fullscreen = nil }
            useRoom(in: ws)
        }
    }

    /// The current workspace becomes free (every window floats where it is now) or is arranged again. Windows that
    /// opened while it was free join the layout then; windows floated on their own before stay floating.
    public func toggleWorkspaceFree() {
        guard let ws = workspaces[currentWorkspace] else { return }
        if ws.free {
            ws.free = false
            for id in ws.tiled { floatFrames[id] = nil }
        } else {
            // Where each window is now, so it stays there (and comes back there after a workspace switch).
            for (id, f) in windowFrames(ws) { floatFrames[id] = f }
            if let fs = ws.fullscreen { floatFrames[fs] = monitors[ws.monitor].frame }
            ws.fullscreen = nil
            ws.free = true
        }
    }

    public func toggleFullscreen() {
        guard let id = focused, let ws = workspaces[currentWorkspace], !ws.free else { return }
        ws.fullscreen = (ws.fullscreen == id) ? nil : id
    }

    // MARK: - Result

    /// Where every known window should be. Floating windows without a known frame are left alone
    /// (absent from the result).
    public func plan() -> [WindowID: Placement] {
        var out = [WindowID: Placement]()
        for ws in workspaces.values {
            if visible[ws.monitor] != ws.number {
                for id in ws.all { out[id] = .hidden(monitor: ws.monitor) }
                continue
            }
            if !ws.free { for (id, f) in windowFrames(ws) { out[id] = .frame(f) } }
            // On a free workspace every window floats; one without a known frame (opened meanwhile) is left alone.
            for id in ws.free ? ws.all : ws.floating {
                guard var f = floatFrames[id] else { continue }
                let area = monitors[ws.monitor].frame
                if !f.intersects(area) {   // its monitor was unplugged: bring it back into view
                    f.origin = CGPoint(x: (area.midX - f.width / 2).rounded(), y: (area.midY - f.height / 2).rounded())
                    floatFrames[id] = f
                }
                out[id] = .frame(f)
            }
            if let fs = ws.fullscreen, home[fs] != nil {
                out[fs] = .frame(monitors[ws.monitor].frame)
            }
        }
        let cur = min(workspaces[currentWorkspace]?.monitor ?? 0, monitors.count - 1)
        for id in scratch {
            if id == scratchShown, let f = floatFrames[id] { out[id] = .frame(f) } else { out[id] = .hidden(monitor: cur) }
        }
        return out
    }

    /// Every window of every workspace at its own layout position, as if all workspaces were visible.
    /// Used while Mission Control is open, so macOS lays the windows out instead of showing a pile in one corner.
    public func overviewPlan() -> [WindowID: CGRect] {
        var out = [WindowID: CGRect]()
        for ws in workspaces.values {
            if !ws.free { for (id, f) in windowFrames(ws) { out[id] = f } }
            for id in ws.free ? ws.all : ws.floating { if let f = floatFrames[id] { out[id] = f } }
        }
        return out
    }

    // MARK: - Helpers

    /// Nearest window in `d` that overlaps the focused one on the other axis.
    public static func neighbor(of id: WindowID, in frames: [WindowID: CGRect], direction d: Direction) -> WindowID? {
        guard let f = frames[id] else { return nil }
        var best: (id: WindowID, dist: CGFloat, overlap: CGFloat)?
        for (cid, c) in frames where cid != id {
            let dist: CGFloat
            let overlap: CGFloat
            switch d {
            case .left:
                dist = f.minX - c.maxX
                overlap = min(f.maxY, c.maxY) - max(f.minY, c.minY)
            case .right:
                dist = c.minX - f.maxX
                overlap = min(f.maxY, c.maxY) - max(f.minY, c.minY)
            case .up:
                dist = f.minY - c.maxY
                overlap = min(f.maxX, c.maxX) - max(f.minX, c.minX)
            case .down:
                dist = c.minY - f.maxY
                overlap = min(f.maxX, c.maxX) - max(f.minX, c.minX)
            }
            guard dist >= -1, overlap > 1 else { continue }
            if let b = best {
                if dist < b.dist - 0.5 || (abs(dist - b.dist) <= 0.5 && overlap > b.overlap) {
                    best = (cid, dist, overlap)
                }
            } else {
                best = (cid, dist, overlap)
            }
        }
        return best?.id
    }

    private func clampedMonitor(_ n: Int) -> Int {
        return max(0, min(monitorOverride[n] ?? preferredMonitor(n), monitors.count - 1))
    }

    private func ensure(_ n: Int) -> Workspace {
        if let ws = workspaces[n] { return ws }
        let ws = Workspace(number: n, monitor: clampedMonitor(n))
        ws.tree.minSize = { [unowned self, unowned ws] id in self.leastTile(id, in: ws) }
        ws.tree.maxSize = { [unowned self] id in self.fixedSizes[id] ?? CGSize(width: CGFloat.infinity, height: CGFloat.infinity) }
        ws.tree.hasMaxSizes = { [unowned self] in !self.fixedSizes.isEmpty }
        ws.tree.gridFit = { [unowned self, unowned ws] id, tile in
            // Known by the window's own size, which in a stack is the tile without the tabs.
            let bar = ws.stack(of: id) == nil ? 0 : self.stackBar
            return self.gridFits[id]?.first { $0.tile == CGSize(width: tile.width, height: tile.height - bar) }
                .map { CGSize(width: $0.fit.width, height: $0.fit.height + bar) }
        }
        ws.tree.hasGridFits = { [unowned self] in !self.gridFits.isEmpty }
        workspaces[n] = ws
        if visible[ws.monitor] == nil { visible[ws.monitor] = n }
        return ws
    }

    private func rect(of ws: Workspace) -> CGRect {
        return Monitor.aligned(monitors[ws.monitor].frame.insetBy(dx: outerGap, dy: outerGap))
    }

    /// Put a window among the tiles. When the known minimum sizes do not fit then, the others make room at once (desktops
    /// mode) instead of after the window has been drawn in a tile that is too small. With `stackWhenFull` a window
    /// without room for a tile of its own goes on top of the focused one.
    private func insertTiled(_ id: WindowID, into ws: Workspace) {
        if stackWhenFull, fixedSizes[id] == nil, !ws.tree.isEmpty, !hasSpot(for: id, in: ws), putOnStack(id, in: ws) { return }
        let before = (ws.tree.root, ws.tree.overflowing)
        if stackWhenFull { ws.tree.root = ws.tree.root?.copy() }
        place(id, into: ws)
        if hasRoom(ws) || (!spills && rearrange(ws)) { ws.tree.overflowing = false; return }
        if stackWhenFull, fixedSizes[id] == nil {
            let placed = (ws.tree.root, ws.tree.overflowing)
            (ws.tree.root, ws.tree.overflowing) = before
            if putOnStack(id, in: ws) { return }
            (ws.tree.root, ws.tree.overflowing) = placed
        }
        _ = dropGuesses(in: ws)
        if ws.tree.windows.count > 2 { ws.tree.overflowing = false }   // only ever two windows run past the edge
    }

    private func place(_ id: WindowID, into ws: Workspace) {
        let near = ws.lastFocused.flatMap { ws.tree.contains($0) ? $0 : nil }
        ws.tree.insert(id, near: near, in: rect(of: ws), gap: gap, minTile: minTile)
    }

    private func detach(_ id: WindowID, from ws: Workspace) {
        let next = removeTile(id, from: ws)
        ws.floating.removeAll { $0 == id }
        if ws.fullscreen == id { ws.fullscreen = nil }
        if ws.lastFocused == id { ws.lastFocused = next ?? ws.tree.windows.last ?? ws.floating.last }
        floatedForRoom.remove(id)
        useRoom(in: ws)
    }

    // MARK: - Stacks

    /// Every tiled window with its frame; those of a stack share one.
    private func windowFrames(_ ws: Workspace) -> [WindowID: CGRect] {
        var out = tileFrames(ws)
        for s in ws.stacks {
            guard let f = s.lazy.compactMap({ out[$0] }).first else { continue }
            for id in s { out[id] = f }
        }
        return out
    }

    /// The smallest tile for `id`; for a stack one that holds each of its windows and the tabs.
    private func leastTile(_ id: WindowID, in ws: Workspace) -> CGSize {
        func own(_ w: WindowID) -> CGSize { return fixedSizes[w] ?? minSizes[w] ?? .zero }
        guard let s = ws.stack(of: id) else { return own(id) }
        let most = s.map(own).reduce(CGSize.zero) { CGSize(width: max($0.width, $1.width), height: max($0.height, $1.height)) }
        return CGSize(width: most.width, height: most.height + stackBar)
    }

    /// Can a tile be split for `id` without a half below `minTile`?
    private func hasSpot(for id: WindowID, in ws: Workspace) -> Bool {
        return ws.tree.hasSpot(for: fixedSizes[id] ?? minSizes[id] ?? .zero, in: rect(of: ws), gap: gap, minTile: minTile)
    }

    /// `id`, which has no tile, goes on top of the focused tile, or of another one where the minimum sizes do not fit
    /// there. False when no tile can take it.
    private func putOnStack(_ id: WindowID, in ws: Workspace) -> Bool {
        let focus = ws.lastFocused.flatMap { ws.front(of: $0) } ?? ws.tree.windows.last
        // A window with a size of its own (`tileFixedApps`) shares its tile with nobody.
        let targets = ([focus].compactMap { $0 } + ws.tree.windows.filter { $0 != focus }).filter { fixedSizes[$0] == nil }
        for t in targets {
            let before = (ws.tree.root, ws.tree.overflowing, ws.stacks, saved)
            ws.tree.root = ws.tree.root?.copy()
            if let i = ws.stacks.firstIndex(where: { $0.contains(t) }) { ws.stacks[i].append(id) } else { ws.stacks.append([t, id]) }
            showInTree(id, insteadOf: t, in: ws)
            if hasRoom(ws) || rearrange(ws) {
                ws.tree.overflowing = false
                if ws.fullscreen == t { ws.fullscreen = nil }
                return true
            }
            (ws.tree.root, ws.tree.overflowing, ws.stacks, saved) = before
        }
        return false
    }

    /// `id` turned out not to fit beside its neighbours: it gives up its tile and shares one of theirs.
    private func stackToFit(_ id: WindowID, in ws: Workspace) -> Bool {
        guard fixedSizes[id] == nil, ws.stack(of: id) == nil, ws.tree.windows.count > 1 else { return false }
        let before = (ws.tree.root, ws.tree.overflowing)
        ws.tree.root = ws.tree.root?.copy()
        ws.tree.remove(id, in: rect(of: ws), gap: gap)
        let front = ws.lastFocused
        if putOnStack(id, in: ws) {
            // It was measured in the background: the window in use stays on top.
            if let f = front, f != id { bringToFront(f, in: ws) }
            return true
        }
        (ws.tree.root, ws.tree.overflowing) = before
        return false
    }

    private func showInTree(_ id: WindowID, insteadOf front: WindowID, in ws: Workspace) {
        ws.tree.leaf(of: front)?.window = id
        // Windows of an earlier run that are still to come find their place by the names in the saved arrangement.
        if !awaited.isEmpty, let t = saved.workspaces[ws.number]?.tiles {
            saved.workspaces[ws.number]?.tiles = t.renaming(front, to: id)
        }
    }

    /// Show `id` in its stack. Nothing to do for any other window.
    private func bringToFront(_ id: WindowID, in ws: Workspace) {
        guard let front = ws.front(of: id), front != id else { return }
        showInTree(id, insteadOf: front, in: ws)
        if ws.fullscreen == front { ws.fullscreen = nil }
    }

    /// The window of a stack that is really on top, as the window server draws it: the tabs follow it. Not for the
    /// focused stack, whose front is the focused window.
    public func noteOnTop(_ id: WindowID) {
        guard let n = home[id], let ws = workspaces[n], let s = ws.stack(of: id), !s.contains(where: { $0 == focused }) else { return }
        bringToFront(id, in: ws)
        if let last = ws.lastFocused, s.contains(last) { ws.lastFocused = id }
    }

    /// The next window of the focused stack comes to the front. False when the focused window is in none.
    @discardableResult
    public func nextInStack() -> Bool {
        guard let id = focused, let ws = workspaces[currentWorkspace], home[id] == ws.number, !ws.free,
              let s = ws.stack(of: id), let i = s.firstIndex(of: id) else { return false }
        let next = s[(i + 1) % s.count]
        bringToFront(next, in: ws)
        focused = next
        ws.lastFocused = next
        return true
    }

    /// Take `id` out of the tiles. In a stack the others keep the tile; returns the one in front then.
    @discardableResult
    private func removeTile(_ id: WindowID, from ws: Workspace) -> WindowID? {
        guard let i = ws.stacks.firstIndex(where: { $0.contains(id) }), let k = ws.stacks[i].firstIndex(of: id) else {
            ws.tree.remove(id, in: rect(of: ws), gap: gap)
            return nil
        }
        let wasFront = ws.tree.contains(id)
        ws.stacks[i].remove(at: k)
        let rest = ws.stacks[i], next = rest[max(0, k - 1)]
        if rest.count < 2 { ws.stacks.remove(at: i) }
        if wasFront { showInTree(next, insteadOf: id, in: ws) }
        return ws.front(of: next)
    }

    /// Room became free: stacked windows get tiles of their own again, the oldest first, then the floating ones.
    private func useRoom(in ws: Workspace) {
        while !ws.free, let s = ws.stacks.first(where: { s in s.contains { !ws.tree.contains($0) && hasSpot(for: $0, in: ws) } }),
              let id = s.first(where: { !ws.tree.contains($0) && hasSpot(for: $0, in: ws) }) {
            let before = (ws.tree.root, ws.tree.overflowing, ws.stacks, saved)
            ws.tree.root = ws.tree.root?.copy()
            removeTile(id, from: ws)
            place(id, into: ws)
            guard hasRoom(ws) || rearrange(ws) else {
                (ws.tree.root, ws.tree.overflowing, ws.stacks, saved) = before
                break
            }
        }
        rejoinFloated(in: ws)
    }

    /// A window of a restored stack: on top of those that are back already, or in the stack's tile as the first one.
    private func rejoinedStack(_ id: WindowID, on n: Int, in ws: Workspace) -> Bool {
        guard let s = saved.workspaces[n]?.stacks?.first(where: { $0.contains(id) }), let t = saved.workspaces[n]?.tiles,
              let front = s.first(where: { t.windows.contains($0) }) else { return false }
        let here = s.filter { home[$0] == n && ws.front(of: $0) != nil }
        guard let mate = here.first, let shown = ws.front(of: mate) else {
            if front != id { saved.workspaces[n]?.tiles = t.renaming(front, to: id) }
            return false   // the first one back takes the tile the usual way
        }
        home[id] = n
        let members = ws.stack(of: mate) ?? [mate]
        ws.stacks.removeAll { $0.contains(mate) }
        let all = members + [id]
        ws.stacks.append(s.filter { all.contains($0) } + all.filter { !s.contains($0) })
        if ws.lastFocused == nil { ws.lastFocused = shown }
        return true
    }
}
