import CoreGraphics

/// The arrangement of every workspace as it is written to a file, so that a restart of calmtile finds each window in its
/// place again. Windows are named by the window server's ids, which last as long as the window does.
public struct SavedLayout: Codable, Equatable {
    public indirect enum Tile: Codable, Equatable {
        case window(WindowID)
        case split(sideBySide: Bool, ratio: CGFloat, byHand: Bool, first: Tile, second: Tile)

        public var windows: [WindowID] {
            switch self {
            case .window(let w): return [w]
            case .split(_, _, _, let a, let b): return a.windows + b.windows
            }
        }

        /// Without the windows that are gone: their space goes to what they were split from.
        func keeping(_ keep: (WindowID) -> Bool) -> Tile? {
            switch self {
            case .window(let w): return keep(w) ? self : nil
            case .split(let sideBySide, let ratio, let byHand, let a, let b):
                guard let ka = a.keeping(keep) else { return b.keeping(keep) }
                guard let kb = b.keeping(keep) else { return ka }
                return .split(sideBySide: sideBySide, ratio: ratio, byHand: byHand, first: ka, second: kb)
            }
        }

        func renaming(_ old: WindowID, to new: WindowID) -> Tile {
            switch self {
            case .window(let w): return .window(w == old ? new : w)
            case .split(let sideBySide, let ratio, let byHand, let a, let b):
                return .split(sideBySide: sideBySide, ratio: ratio, byHand: byHand,
                              first: a.renaming(old, to: new), second: b.renaming(old, to: new))
            }
        }

        /// The splits around `id`, innermost first: what is on the other side and whether `id` comes first.
        func path(to id: WindowID) -> [Step]? {
            switch self {
            case .window(let w): return w == id ? [] : nil
            case .split(let sideBySide, let ratio, let byHand, let a, let b):
                if let p = a.path(to: id) {
                    return p + [Step(sideBySide: sideBySide, ratio: ratio, byHand: byHand, first: true, other: b.windows)]
                }
                if let p = b.path(to: id) {
                    return p + [Step(sideBySide: sideBySide, ratio: ratio, byHand: byHand, first: false, other: a.windows)]
                }
                return nil
            }
        }
    }

    struct Step {
        var sideBySide: Bool
        var ratio: CGFloat
        var byHand: Bool
        var first: Bool
        var other: [WindowID]
    }

    public struct Floating: Codable, Equatable {
        public var id: WindowID
        public var frame: CGRect?
        /// It floats only because the desktop had no room for it, not by the user's choice.
        public var forRoom: Bool
    }

    public struct Workspace: Codable, Equatable {
        public var tiles: Tile?
        public var floating: [Floating] = []
        public var free = false

        /// Windows sharing a tile, in the order of their tabs; `tiles` names the front one. Optional: files written before
        /// there were stacks have none.
        public var stacks: [[WindowID]]?

        public var windows: [WindowID] {
            let tiled = tiles?.windows ?? []
            return tiled + (stacks ?? []).flatMap { $0 }.filter { !tiled.contains($0) } + floating.map { $0.id }
        }
    }

    public var workspaces: [Int: Workspace] = [:]
    /// The workspace shown (parked mode only; with real desktops macOS knows).
    public var current: Int?

    public init() {}

    public var windows: [WindowID] { return workspaces.values.flatMap { $0.windows } }

    /// Only the windows that still exist; workspaces left without any are dropped.
    public func keeping(_ keep: (WindowID) -> Bool) -> SavedLayout {
        var out = SavedLayout()
        out.current = current
        for (n, ws) in workspaces {
            var w = ws
            // A stack whose front window is gone keeps its tile for the others.
            for s in ws.stacks ?? [] {
                guard let tiled = w.tiles?.windows, let front = s.first(where: { tiled.contains($0) }), !keep(front),
                      let next = s.first(where: keep) else { continue }
                w.tiles = w.tiles?.renaming(front, to: next)
            }
            w.tiles = w.tiles?.keeping(keep)
            let left = (ws.stacks ?? []).map { $0.filter(keep) }.filter { $0.count > 1 }
            w.stacks = left.isEmpty ? nil : left
            w.floating = ws.floating.filter { keep($0.id) }
            if !w.windows.isEmpty { out.workspaces[n] = w }
        }
        return out
    }
}

/// The smallest size each app has accepted so far (bundle id -> size, 0 = not known on that axis). A new window of the app
/// gets a tile it fits right away instead of being measured in one that is too small and then moved.
public struct AppMinimums: Codable, Equatable {
    public struct Size: Codable, Equatable {
        public var width: CGFloat
        public var height: CGFloat
    }
    public private(set) var sizes: [String: Size] = [:]

    public init() {}

    /// A window of `app` was asked to be `want` and stayed at `got`. True when that is news. The smallest size seen
    /// counts, since windows of one app differ. A side as long as the whole `area` says nothing: more likely the app
    /// was too busy to resize.
    public mutating func note(_ app: String, want: CGSize, got: CGSize, area: CGSize) -> Bool {
        let old = sizes[app] ?? Size(width: 0, height: 0)
        func side(_ old: CGFloat, _ want: CGFloat, _ got: CGFloat, _ all: CGFloat) -> CGFloat {
            guard got > want + 8, got < all - 8 else { return old }
            return old == 0 ? got : min(old, got)
        }
        let new = Size(width: side(old.width, want.width, got.width, area.width),
                       height: side(old.height, want.height, got.height, area.height))
        guard new != old else { return false }
        sizes[app] = new
        return true
    }

    /// What a new window of `app` probably insists on; never more than the size it opened at.
    public func guess(_ app: String, opened: CGSize? = nil) -> CGSize? {
        guard let s = sizes[app] else { return nil }
        return CGSize(width: min(s.width, opened?.width ?? s.width), height: min(s.height, opened?.height ?? s.height))
    }
}
