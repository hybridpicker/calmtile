/// Desktops mode: an app in macOS's own full screen (a video in a browser, the green button) sits on a Space of its
/// own that no workspace key reaches. Each such Space belongs to the workspace it was entered from. A workspace
/// that was left while it showed its full-screen Space comes back to it, and the workspace's own key goes back and
/// forth between that Space and the desktop. No AppKit; the Space ids come from `Spaces`.
public struct FullscreenSpaces {
    public typealias SpaceID = UInt64

    /// Full-screen Space -> the workspace it was entered from.
    private var home = [SpaceID: Int]()
    /// Workspace -> its full-screen Space that was shown last.
    private var last = [Int: SpaceID]()
    /// Workspaces whose full-screen Space, not their desktop, is what they showed last.
    private var showing = Set<Int>()

    public init() {}

    /// What is on screen now: the active full-screen Space, or the number of the active desktop. `living` is every
    /// full-screen Space that exists; the others are forgotten. A Space seen for the first time is taken to come
    /// from `workspace` (the one the user was on when it appeared), which is then returned.
    @discardableResult
    public mutating func observe(fullscreen: SpaceID?, desktop: Int?, workspace: Int, living: Set<SpaceID>) -> Int? {
        home = home.filter { living.contains($0.key) }
        // A workspace whose full-screen Space is gone shows its desktop; another one it has takes its place.
        for (h, f) in last where !living.contains(f) {
            last[h] = nil
            showing.remove(h)
        }
        for (f, h) in home.sorted(by: { $0.key < $1.key }) where last[h] == nil { last[h] = f }
        if let f = fullscreen {
            guard living.contains(f) else { return nil }
            let known = home[f]
            let h = known ?? workspace
            home[f] = h
            last[h] = f
            showing.insert(h)
            return known == nil ? h : nil
        }
        if let d = desktop { showing.remove(d) }
        return nil
    }

    /// The full-screen Space the key of workspace `n` leads to; nil: the desktop itself. `fullscreen` and `desktop`
    /// say where the user is now, as in `observe`.
    public func target(workspace n: Int, fullscreen: SpaceID?, desktop: Int?) -> SpaceID? {
        guard let f = last[n] else { return nil }
        if fullscreen == f { return nil }   // pressed on the full-screen Space itself: the desktop beneath
        if desktop == n { return f }        // pressed on its own desktop: over to the full-screen Space
        return showing.contains(n) ? f : nil
    }

    /// The key of workspace `n` led to its desktop: that is what the workspace shows from now on.
    public mutating func showsDesktop(_ n: Int) {
        showing.remove(n)
    }
}
