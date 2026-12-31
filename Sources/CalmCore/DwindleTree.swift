import CoreGraphics

public typealias WindowID = UInt32

public enum Direction: String {
    case left, right, up, down
}

public enum Axis {
    /// first | second (side by side)
    case horizontal
    /// first over second
    case vertical
}

/// Binary space partition like Hyprland's "dwindle" layout: a new window splits the focused
/// one along its longer side; closing a window gives its space to its sibling.
public final class DwindleTree {
    final class Node {
        var window: WindowID?
        var first: Node?
        var second: Node?
        weak var parent: Node?
        var axis: Axis = .horizontal
        var ratio: CGFloat = 0.5
        /// The user flipped this split by hand: closing a neighbour does not turn it again.
        var pinned = false

        init(window: WindowID) { self.window = window }
        init(first: Node, second: Node, axis: Axis) {
            self.first = first
            self.second = second
            self.axis = axis
        }

        func copy() -> Node {
            if let w = window { return Node(window: w) }
            let c = Node(first: first!.copy(), second: second!.copy(), axis: axis)
            c.ratio = ratio
            c.pinned = pinned
            c.first!.parent = c
            c.second!.parent = c
            return c
        }
    }

    var root: Node?

    public init() {}

    public var isEmpty: Bool { return root == nil }

    /// Windows in tree order (left/top first).
    public var windows: [WindowID] {
        var out = [WindowID]()
        func walk(_ n: Node?) {
            guard let n = n else { return }
            if let w = n.window { out.append(w) } else { walk(n.first); walk(n.second) }
        }
        walk(root)
        return out
    }

    public func contains(_ id: WindowID) -> Bool { return leaf(of: id) != nil }

    func leaf(of id: WindowID) -> Node? {
        func find(_ n: Node?) -> Node? {
            guard let n = n else { return nil }
            if n.window == id { return n }
            return find(n.first) ?? find(n.second)
        }
        return find(root)
    }

    /// Minimum size an app insists on (learned by the engine); a split never gives a window less.
    public var minSize: (WindowID) -> CGSize = { _ in .zero }

    /// Smallest area `n` can be laid out in.
    func minimum(of n: Node, gap: CGFloat) -> CGSize {
        if let w = n.window { return minSize(w) }
        guard let a = n.first, let b = n.second else { return .zero }
        let ma = minimum(of: a, gap: gap), mb = minimum(of: b, gap: gap)
        switch n.axis {
        case .horizontal: return CGSize(width: ma.width + mb.width + gap, height: max(ma.height, mb.height))
        case .vertical: return CGSize(width: max(ma.width, mb.width), height: ma.height + mb.height + gap)
        }
    }

    public func minimum(gap: CGFloat) -> CGSize { return root.map { minimum(of: $0, gap: gap) } ?? .zero }

    /// Largest size a window can take (a window that cannot be resized, tiled at its own size); infinite for the
    /// rest. A split gives such a window no more than that, so its neighbours get the space it cannot use.
    public var maxSize: (WindowID) -> CGSize = { _ in CGSize(width: CGFloat.infinity, height: CGFloat.infinity) }
    /// False while no window has a maximum: the layout then skips that bookkeeping (it took the self-test's
    /// benchmark from 18 to 24 ms).
    public var hasMaxSizes: () -> Bool = { false }

    /// Split `r` into the two children's rectangles, the first one `extent` wide (or high). Edges are rounded to
    /// whole points, so every tile is integral, the halves never overlap and with no gap they meet exactly, even
    /// when `r` or `gap` is fractional (a Dock of 64.5 pt, a gap of 7.5).
    static func halves(of r: CGRect, axis: Axis, first extent: CGFloat, gap: CGFloat) -> (CGRect, CGRect) {
        switch axis {
        case .horizontal:
            let minX = r.minX.rounded(), maxX = r.maxX.rounded()
            let split = (r.minX + extent).rounded(), next = (r.minX + extent + gap).rounded()
            return (CGRect(x: minX, y: r.minY, width: max(0, split - minX), height: r.height),
                    CGRect(x: next, y: r.minY, width: max(0, maxX - next), height: r.height))
        case .vertical:
            let minY = r.minY.rounded(), maxY = r.maxY.rounded()
            let split = (r.minY + extent).rounded(), next = (r.minY + extent + gap).rounded()
            return (CGRect(x: r.minX, y: minY, width: r.width, height: max(0, split - minY)),
                    CGRect(x: r.minX, y: next, width: r.width, height: max(0, maxY - next)))
        }
    }

    /// What a window really takes of a tile of the given size, for a window that snaps to its own grid (Terminal:
    /// whole character cells); nil when nothing is known for that size. The rest of the tile goes to the neighbours.
    public var gridFit: (WindowID, CGSize) -> CGSize? = { _, _ in nil }
    /// False while no window is known to snap: the layout then runs once.
    public var hasGridFits: () -> Bool = { false }

    /// The space of every split as it is laid out, minimum sizes included (grid snapping left out: a few points).
    private func nodeRects(in rect: CGRect, gap: CGFloat) -> [ObjectIdentifier: CGRect] {
        var rects = [ObjectIdentifier: CGRect]()
        _ = layout(in: rect, gap: gap, slack: [:]) { rects[ObjectIdentifier($0)] = $1 }
        return rects
    }

    public func frames(in rect: CGRect, gap: CGFloat) -> [WindowID: CGRect] {
        let plain = layout(in: rect, gap: gap, slack: [:])
        guard hasGridFits() else { return plain }
        // Fits are known by the tile a window gets without them, which does not depend on what was given away before.
        var slack = [WindowID: CGSize]()
        for (w, f) in plain {
            if let fit = gridFit(w, f.size) { slack[w] = CGSize(width: f.width - fit.width, height: f.height - fit.height) }
        }
        return slack.isEmpty ? plain : layout(in: rect, gap: gap, slack: slack)
    }

    private func layout(in rect: CGRect, gap: CGFloat, slack: [WindowID: CGSize],
                        split: ((Node, CGRect) -> Void)? = nil) -> [WindowID: CGRect] {
        var out = [WindowID: CGRect]()
        /// How much narrower and lower a subtree can be. Beside a neighbour without slack the neighbour takes it, so
        /// nothing is left to pass on along the split; across the split the one with the most slack decides, because
        /// the other side can follow it.
        func slackOf(_ n: Node) -> CGSize {
            if let w = n.window { return slack[w] ?? .zero }
            guard let a = n.first, let b = n.second else { return .zero }
            let sa = slackOf(a), sb = slackOf(b)
            switch n.axis {
            case .horizontal: return CGSize(width: min(sa.width, sb.width), height: max(sa.height, sb.height))
            case .vertical: return CGSize(width: max(sa.width, sb.width), height: min(sa.height, sb.height))
            }
        }
        // Each split asks for the minimum of both of its subtrees; computed once per node instead of once per
        // ancestor (quadratic in a dwindle spiral, which is as deep as it has windows).
        var mins = [ObjectIdentifier: CGSize]()
        func minimum(of n: Node, gap: CGFloat) -> CGSize {
            if let m = mins[ObjectIdentifier(n)] { return m }
            let m: CGSize
            if let w = n.window { m = minSize(w) }
            else if let a = n.first, let b = n.second {
                let ma = minimum(of: a, gap: gap), mb = minimum(of: b, gap: gap)
                switch n.axis {
                case .horizontal: m = CGSize(width: ma.width + mb.width + gap, height: max(ma.height, mb.height))
                case .vertical: m = CGSize(width: max(ma.width, mb.width), height: ma.height + mb.height + gap)
                }
            } else { m = .zero }
            mins[ObjectIdentifier(n)] = m
            return m
        }
        var maxs = [ObjectIdentifier: CGSize]()
        func maximum(of n: Node) -> CGSize {
            if let m = maxs[ObjectIdentifier(n)] { return m }
            let m: CGSize
            if let w = n.window { m = maxSize(w) }
            else if let a = n.first, let b = n.second {
                let xa = maximum(of: a), xb = maximum(of: b)
                switch n.axis {
                case .horizontal: m = CGSize(width: xa.width + xb.width + gap, height: max(xa.height, xb.height))
                case .vertical: m = CGSize(width: max(xa.width, xb.width), height: xa.height + xb.height + gap)
                }
            } else { m = CGSize(width: CGFloat.infinity, height: CGFloat.infinity) }
            maxs[ObjectIdentifier(n)] = m
            return m
        }
        /// A side that cannot grow past its maximum leaves the rest to the other side, so a fixed-size window's
        /// neighbour gets everything it cannot use. When both sides have a maximum and space is left over, the first
        /// side's tile takes it and its window keeps its own size in the corner.
        func capped(_ e1: CGFloat, total: CGFloat, maxA: CGFloat, maxB: CGFloat) -> CGFloat {
            var e = e1
            if maxA.isFinite { e = min(e, maxA) }
            if maxB.isFinite { e = max(e, total - gap - maxB) }
            return e
        }
        let limited = hasMaxSizes()
        func place(_ n: Node, _ r: CGRect) {
            if let w = n.window, !limited { out[w] = r; return }
            if let w = n.window {
                // A fixed-size window gets a tile of its own size at the tile's top-left corner, never larger.
                let m = maxSize(w)
                out[w] = CGRect(x: r.minX, y: r.minY, width: min(r.width, m.width), height: min(r.height, m.height))
                return
            }
            guard let a = n.first, let b = n.second else { return }
            split?(n, r)
            switch n.axis {
            case .horizontal:
                var w1 = ((r.width - gap) * n.ratio).rounded()
                let ma = minimum(of: a, gap: gap).width, mb = minimum(of: b, gap: gap).width
                if limited { w1 = capped(w1, total: r.width, maxA: maximum(of: a).width, maxB: maximum(of: b).width) }
                if !slack.isEmpty { w1 += slackOf(b).width - slackOf(a).width }
                if ma + mb + gap <= r.width {   // a minimum is only honoured when both sides can have theirs
                    w1 = min(max(w1, ma), r.width - gap - mb)
                } else if overflowing {         // the first side has its minimum, the second runs past the edge
                    w1 = min(max(w1, ma), r.width - gap)
                }
                let (ra, rb) = DwindleTree.halves(of: r, axis: .horizontal, first: w1, gap: gap)
                place(a, ra)
                place(b, rb)
            case .vertical:
                var h1 = ((r.height - gap) * n.ratio).rounded()
                let ma = minimum(of: a, gap: gap).height, mb = minimum(of: b, gap: gap).height
                if limited { h1 = capped(h1, total: r.height, maxA: maximum(of: a).height, maxB: maximum(of: b).height) }
                if !slack.isEmpty { h1 += slackOf(b).height - slackOf(a).height }
                if ma + mb + gap <= r.height {
                    h1 = min(max(h1, ma), r.height - gap - mb)
                }
                let (ra, rb) = DwindleTree.halves(of: r, axis: .vertical, first: h1, gap: gap)
                place(a, ra)
                place(b, rb)
            }
        }
        if let root = root { place(root, rect) }
        return out
    }

    /// Insert `id` by splitting the leaf of `near` (or the last window) along its longer side. When that would leave
    /// a tile below `minTile` or a learned minimum, another tile is split instead (see `roomierSpot`).
    public func insert(_ id: WindowID, near: WindowID?, in rect: CGRect, gap: CGFloat, minTile: CGSize = .zero) {
        guard !contains(id) else { return }
        let newLeaf = Node(window: id)
        guard let root = root else {
            self.root = newLeaf
            return
        }
        let frames = self.frames(in: rect, gap: gap)
        var target: Node
        if let n = near, let l = leaf(of: n) { target = l }
        else if let last = windows.last, let l = leaf(of: last) { target = l }
        else { target = root }
        let targetFrame = target.window.flatMap { frames[$0] } ?? rect
        var axis: Axis = targetFrame.width >= targetFrame.height ? .horizontal : .vertical
        // A fixed-size window keeps its size, so the new one can only have what that leaves free; split on the side of
        // the workspace where it leaves more. Its own tile is no guide, being cut to its size. Going by the window's
        // shape (a tall Simulator) put a new window into the 20 px under it, where it could not fit and ended up
        // floating as a strip.
        if let w = target.window {
            let m = maxSize(w)
            if m.width.isFinite || m.height.isFinite {
                let freeW = rect.width - min(rect.width, m.width)
                let freeH = rect.height - min(rect.height, m.height)
                axis = freeW >= freeH ? .horizontal : .vertical
            } else if let spot = roomierSpot(than: w, for: minSize(id), frames: frames, gap: gap, minTile: minTile), let l = leaf(of: spot.window) {
                target = l
                axis = spot.axis
            }
        }
        wrap(target, with: newLeaf, axis: axis)
    }

    /// Replace `target` by a split of it and `leaf`.
    @discardableResult
    private func wrap(_ target: Node, with leaf: Node, axis: Axis, leafFirst: Bool = false) -> Node {
        let oldParent = target.parent
        let split = Node(first: leafFirst ? leaf : target, second: leafFirst ? target : leaf, axis: axis)
        split.parent = oldParent
        if let p = oldParent {
            if p.first === target { p.first = split } else { p.second = split }
        } else {
            root = split
        }
        target.parent = split
        leaf.parent = split
        return split
    }

    /// Can the tile `f` of `w` be split along `axis` with both halves at least `minTile` and the known minimums?
    private func holdsTwo(_ w: WindowID, _ f: CGRect, _ axis: Axis, new: CGSize, gap: CGFloat, minTile: CGSize) -> Bool {
        let least = minSize(w)
        switch axis {
        case .horizontal: return max(least.width, minTile.width) + gap + max(new.width, minTile.width) <= f.width
        case .vertical: return max(least.height, minTile.height) + gap + max(new.height, minTile.height) <= f.height
        }
    }

    /// Is there a tile that `insert` can split for a window of at least `new` without going below `minTile`? Always
    /// where the rule does not apply: without a `minTile`, on an empty tree, and beside nothing but fixed-size windows.
    func hasSpot(for new: CGSize, in rect: CGRect, gap: CGFloat, minTile: CGSize) -> Bool {
        guard minTile.width > 0 || minTile.height > 0 else { return true }
        let tiles = frames(in: rect, gap: gap).filter { !isFixed($0.key) }
        return tiles.isEmpty || tiles.contains { w, f in
            [Axis.horizontal, .vertical].contains { holdsTwo(w, f, $0, new: new, gap: gap, minTile: minTile) }
        }
    }

    /// Where a new window goes when halving `focused` along its longer side would leave a tile too small to use:
    /// `focused` split the other way, else the largest other tile with room for two. When no tile has room, the
    /// largest one is split, so tiles shrink evenly instead of the newest ones to slivers. Nil: split `focused` as usual.
    /// `new` is the minimum size of the new window, as far as it is known.
    private func roomierSpot(than focused: WindowID, for new: CGSize, frames: [WindowID: CGRect], gap: CGFloat, minTile: CGSize) -> (window: WindowID, axis: Axis)? {
        guard minTile.width > 0 || minTile.height > 0, let own = frames[focused] else { return nil }
        func longer(_ f: CGRect) -> Axis { return f.width >= f.height ? .horizontal : .vertical }
        func other(_ a: Axis) -> Axis { return a == .horizontal ? .vertical : .horizontal }
        func hasRoom(_ w: WindowID, _ f: CGRect, _ axis: Axis) -> Bool { return holdsTwo(w, f, axis, new: new, gap: gap, minTile: minTile) }
        if hasRoom(focused, own, longer(own)) { return nil }
        if hasRoom(focused, own, other(longer(own))) { return (focused, other(longer(own))) }
        func area(_ f: CGRect) -> CGFloat { return f.width * f.height }
        var roomy: (window: WindowID, axis: Axis, area: CGFloat)?
        var largest: (window: WindowID, axis: Axis, area: CGFloat)?
        for w in windows where w != focused {
            // A fixed-size window has nothing to give.
            guard let f = frames[w], !isFixed(w) else { continue }
            if area(f) > (largest?.area ?? 0) { largest = (w, longer(f), area(f)) }
            guard area(f) > (roomy?.area ?? 0),
                  let axis = [longer(f), other(longer(f))].first(where: { hasRoom(w, f, $0) }) else { continue }
            roomy = (w, axis, area(f))
        }
        if let r = roomy { return (r.window, r.axis) }
        // Clearly larger only: tiles differ by a few points when a window snaps to its own grid.
        if let l = largest, l.area > area(own) * 1.25 { return (l.window, l.axis) }
        return nil
    }

    private func isFixed(_ w: WindowID) -> Bool {
        guard hasMaxSizes() else { return false }
        let m = maxSize(w)
        return m.width.isFinite || m.height.isFinite
    }

    /// Remove `id` and give its space to its sibling. The splits in there were made for a smaller tile of another
    /// shape, so each turns along the longer side of the space it has now, as if its windows had just opened (two
    /// stacked windows that get the whole width go side by side). Splits flipped by hand stay as they are.
    public func remove(_ id: WindowID, in rect: CGRect, gap: CGFloat) {
        guard let parent = leaf(of: id)?.parent, let sibling = parent.first?.window == id ? parent.second : parent.first else {
            remove(id)
            return
        }
        remove(id)
        guard sibling.window == nil else { return }
        let space = plainRect(of: sibling, in: rect, gap: gap)
        var turned = [Node]()
        func turn(_ n: Node, _ r: CGRect) {
            guard let a = n.first, let b = n.second else { return }
            let axis: Axis = r.width >= r.height ? .horizontal : .vertical
            // Beside a fixed-size window the direction was chosen by the room it leaves, not by the shape.
            let besideFixed = [a, b].contains { $0.window.map(isFixed) ?? false }
            if n.axis != axis, !n.pinned, !besideFixed {
                n.axis = axis
                turned.append(n)
            }
            let (ra, rb) = plainHalves(of: n, in: r, gap: gap)
            turn(a, ra)
            turn(b, rb)
        }
        turn(sibling, space)
        guard !turned.isEmpty else { return }
        let need = minimum(gap: gap)
        if need.width > rect.width || need.height > rect.height {   // the old directions may hold the learned minimums
            for n in turned { n.axis = n.axis == .horizontal ? .vertical : .horizontal }
        }
    }

    public func remove(_ id: WindowID) {
        guard let l = leaf(of: id) else { return }
        guard let parent = l.parent else {
            root = nil
            return
        }
        let sibling = (parent.first === l) ? parent.second! : parent.first!
        let grand = parent.parent
        sibling.parent = grand
        if let g = grand {
            if g.first === parent { g.first = sibling } else { g.second = sibling }
        } else {
            root = sibling
        }
    }

    public func swap(_ a: WindowID, _ b: WindowID) {
        guard let la = leaf(of: a), let lb = leaf(of: b) else { return }
        la.window = b
        lb.window = a
    }

    /// Take `id` out and put it on the given side of `target`, each with half of the tile. The direction was chosen by
    /// hand, so it stays when a neighbour closes. False, changing nothing, when it is there already or when the known
    /// minimum sizes do not fit `rect` that way.
    public func move(_ id: WindowID, beside target: WindowID, on side: Direction, in rect: CGRect, gap: CGFloat) -> Bool {
        guard id != target, let start = root, let l = leaf(of: id), let t = leaf(of: target) else { return false }
        let axis: Axis = (side == .left || side == .right) ? .horizontal : .vertical
        let first = side == .left || side == .up
        if let p = l.parent, p === t.parent, p.axis == axis, (p.first === l) == first { return false }
        root = start.copy()
        remove(id, in: rect, gap: gap)
        guard let spot = leaf(of: target) else { root = start; return false }
        wrap(spot, with: Node(window: id), axis: axis, leafFirst: first).pinned = true
        let need = minimum(gap: gap)
        guard need.width <= rect.width, need.height <= rect.height else { root = start; return false }
        return true
    }

    /// The tree as it is written to a file.
    var saved: SavedLayout.Tile? {
        func save(_ n: Node) -> SavedLayout.Tile {
            if let w = n.window { return .window(w) }
            return .split(sideBySide: n.axis == .horizontal, ratio: n.ratio, byHand: n.pinned, first: save(n.first!), second: save(n.second!))
        }
        return root.map(save)
    }

    /// Insert `id` where it was in a saved tree: beside whatever of its former neighbours is here already. Windows come
    /// back one by one and in any order; the result is the saved tree without those that are missing. False, changing
    /// nothing, when none of them is here (but the first window always goes in).
    func restore(_ id: WindowID, from saved: SavedLayout.Tile) -> Bool {
        guard !contains(id), let path = saved.path(to: id) else { return false }
        guard root != nil else { root = Node(window: id); return true }
        for step in path {
            let there = step.other.compactMap { leaf(of: $0) }
            guard var spot = there.first else { continue }
            func holds(_ n: Node, _ l: Node) -> Bool {   // l is n or below it
                var c: Node? = l
                while let x = c { if x === n { return true }; c = x.parent }
                return false
            }
            while !there.allSatisfy({ holds(spot, $0) }), let up = spot.parent { spot = up }
            let split = wrap(spot, with: Node(window: id), axis: step.sideBySide ? .horizontal : .vertical, leafFirst: step.first)
            split.ratio = min(0.9, max(0.1, step.ratio))
            split.pinned = step.byHand
            return true
        }
        return false
    }

    /// Every divider back to the middle. Minimum sizes still count when the tiles are laid out.
    public func balance() {
        func walk(_ n: Node?) {
            guard let n = n, n.window == nil else { return }
            n.ratio = 0.5
            walk(n.first)
            walk(n.second)
        }
        walk(root)
    }

    /// Flip the split that directly contains `id` (side by side <-> stacked).
    public func toggleSplit(of id: WindowID) {
        guard let p = leaf(of: id)?.parent else { return }
        p.axis = (p.axis == .horizontal) ? .vertical : .horizontal
        p.pinned = true
    }

    /// Two windows whose minimums fit neither side by side nor stacked were placed side by side anyway, the second one
    /// running past the screen edge.
    public var overflowing = false

    /// Two windows side by side with `id` first, the other one allowed past the screen edge. False for any other tree.
    public func placeSideBySide(first id: WindowID) -> Bool {
        guard let r = root, let a = r.first, let b = r.second, a.window != nil, b.window != nil else { return false }
        r.axis = .horizontal
        if b.window == id {
            r.first = b
            r.second = a
        }
        overflowing = true
        return true
    }

    /// Flip splits (side by side <-> stacked) until the minimum sizes fit `rect`, changing as few splits as possible.
    /// Returns false, leaving the tree as it was, when no combination fits. The order of the windows is kept.
    public func rearrangeToFit(in rect: CGRect, gap: CGFloat) -> Bool {
        var inner = [Node]()
        func collect(_ n: Node?) {
            guard let n = n, n.window == nil else { return }
            inner.append(n)
            collect(n.first); collect(n.second)
        }
        collect(root)
        guard !inner.isEmpty, inner.count <= 12 else { return false }
        func fits() -> Bool {
            let m = minimum(gap: gap)
            return m.width <= rect.width && m.height <= rect.height
        }
        func flip(_ i: Int) { inner[i].axis = inner[i].axis == .horizontal ? .vertical : .horizontal }
        // Subsets by number of flips: 1, 2, ... (at most 4095 trees of at most 12 splits).
        for count in 1...inner.count {
            var chosen = [Int]()
            func search(from i: Int) -> Bool {
                if chosen.count == count { return fits() }
                guard i < inner.count, inner.count - i >= count - chosen.count else { return false }
                flip(i); chosen.append(i)
                if search(from: i + 1) { return true }
                flip(i); chosen.removeLast()
                return search(from: i + 1)
            }
            if search(from: 0) { return true }
        }
        return false
    }

    /// Take one window out and put it beside another tile or group of tiles, so that the minimum sizes fit `rect`: for
    /// when no flip of the splits does. Of all such arrangements the one whose smallest tile is largest wins.
    /// Returns false, leaving the tree as it was, when none fits.
    public func regroupToFit(in rect: CGRect, gap: CGFloat) -> Bool {
        let all = windows
        guard all.count > 2, all.count <= 12, let start = root else { return false }
        var best: (root: Node, smallest: CGFloat)?
        for w in all {
            root = start.copy()
            remove(w)
            var spots = [Node]()
            func collect(_ n: Node?) {
                guard let n = n else { return }
                spots.append(n)
                collect(n.first); collect(n.second)
            }
            collect(root)
            for spot in spots {
                for axis in [Axis.horizontal, .vertical] {
                    for leafFirst in [false, true] {
                        wrap(spot, with: Node(window: w), axis: axis, leafFirst: leafFirst)
                        let need = minimum(gap: gap)
                        if need.width <= rect.width, need.height <= rect.height {
                            let smallest = frames(in: rect, gap: gap).values.map { $0.width * $0.height }.min() ?? 0
                            if smallest > (best?.smallest ?? -1) { best = (root!.copy(), smallest) }
                        }
                        remove(w)
                    }
                }
            }
        }
        root = best?.root ?? start
        return best != nil
    }

    /// Move the divider of `p` by `delta` (a share of its space), from where it is shown: a minimum size can hold it
    /// back from where its ratio says, and moving the ratio alone left the next presses the other way without effect
    /// until it had caught up. It stops where a minimum does.
    private func move(_ p: Node, by delta: CGFloat, in rect: CGRect, gap: CGFloat) {
        func within(_ x: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { return max(lo, min(x, hi)) }
        guard let a = p.first, let b = p.second, let r = nodeRects(in: rect, gap: gap)[ObjectIdentifier(p)] else { return }
        let ma = minimum(of: a, gap: gap), mb = minimum(of: b, gap: gap)
        let side = p.axis == .horizontal
        let extent = (side ? r.width : r.height) - gap
        let least = side ? ma.width : ma.height, rest = side ? mb.width : mb.height
        guard extent > 1, least + rest <= extent else {   // no room for both minimums: they hold nothing back
            p.ratio = within(p.ratio + delta, 0.1, 0.9)
            return
        }
        var lo = least / extent, hi = 1 - rest / extent
        if a.window.map(isFixed) ?? false { hi = lo } else if b.window.map(isFixed) ?? false { lo = hi }   // nor do they grow
        p.ratio = within(within(within(p.ratio, lo, hi) + delta, 0.1, 0.9), lo, hi)
    }

    /// Move the nearest divider of the matching axis in `direction`.
    public func moveDivider(of id: WindowID, direction: Direction, amount: CGFloat, in rect: CGRect, gap: CGFloat) {
        let want: Axis = (direction == .left || direction == .right) ? .horizontal : .vertical
        var n = leaf(of: id)
        while let cur = n, let p = cur.parent {
            if p.axis == want {
                let sign: CGFloat = (direction == .right || direction == .down) ? 1 : -1
                move(p, by: sign * amount, in: rect, gap: gap)
                return
            }
            n = p
        }
    }

    /// AeroSpace `resize smart`: grow or shrink `id` along its nearest split, whichever side it is on.
    public func resizeSmart(of id: WindowID, grow: Bool, amount: CGFloat, in rect: CGRect, gap: CGFloat) {
        guard let leaf = leaf(of: id), let p = leaf.parent else { return }
        let isFirst = p.first === leaf
        let sign: CGFloat = (grow == isFirst) ? 1 : -1
        move(p, by: sign * amount, in: rect, gap: gap)
    }

    /// The user pulled the edge of `id` on the given side by `delta` points (right and down are positive): the divider
    /// on that side follows. An edge at the end of the workspace has none; false then.
    public func moveEdge(of id: WindowID, _ side: Direction, by delta: CGFloat, in rect: CGRect, gap: CGFloat) -> Bool {
        let axis: Axis = (side == .left || side == .right) ? .horizontal : .vertical
        let first = side == .right || side == .down   // the window is on the first side of the divider at its right
        var n = leaf(of: id)
        while let cur = n, let p = cur.parent {
            if p.axis == axis, (p.first === cur) == first, let r = nodeRects(in: rect, gap: gap)[ObjectIdentifier(p)] {
                let extent = (axis == .horizontal ? r.width : r.height) - gap
                guard extent > 1 else { return false }
                move(p, by: delta / extent, in: rect, gap: gap)
                return true
            }
            n = p
        }
        return false
    }

    private func plainHalves(of n: Node, in r: CGRect, gap: CGFloat) -> (CGRect, CGRect) {
        let extent = n.axis == .horizontal ? r.width : r.height
        return DwindleTree.halves(of: r, axis: n.axis, first: ((extent - gap) * n.ratio).rounded(), gap: gap)
    }

    /// The space of one split or window by the ratios alone.
    private func plainRect(of n: Node, in rect: CGRect, gap: CGFloat) -> CGRect {
        guard let p = n.parent else { return rect }
        let (ra, rb) = plainHalves(of: p, in: plainRect(of: p, in: rect, gap: gap), gap: gap)
        return p.first === n ? ra : rb
    }

    /// The space of every split and window by the ratios alone, without minimum, fixed or grid sizes.
    private func plainRects(in rect: CGRect, gap: CGFloat) -> [ObjectIdentifier: CGRect] {
        var rects = [ObjectIdentifier: CGRect]()
        func walk(_ n: Node, _ r: CGRect) {
            rects[ObjectIdentifier(n)] = r
            guard let a = n.first, let b = n.second else { return }
            let (ra, rb) = plainHalves(of: n, in: r, gap: gap)
            walk(a, ra)
            walk(b, rb)
        }
        if let root = root { walk(root, rect) }
        return rects
    }

    /// Dividers moved by the mouse resize that is going on.
    private var dragged = [Node]()

    /// The mouse resize is over: the dividers it moved stay where they are shown. Until then their ratios follow the
    /// pointer past a minimum size, so the divider is under the pointer again when it comes back.
    public func endDrag(in rect: CGRect, gap: CGFloat) {
        for n in dragged { move(n, by: 0, in: rect, gap: gap) }
        dragged = []
    }

    /// Mouse resize: move the nearest horizontal and vertical dividers around `id` by pixels.
    /// `rect` and `gap` must match what `frames` was called with.
    public func dragDividers(of id: WindowID, dx: CGFloat, dy: CGFloat, in rect: CGRect, gap: CGFloat) {
        guard let target = leaf(of: id) else { return }
        let rects = plainRects(in: rect, gap: gap)
        for axis in [Axis.horizontal, Axis.vertical] {
            let delta = axis == .horizontal ? dx : dy
            guard delta != 0 else { continue }
            var n = target.parent
            while let p = n {
                if p.axis == axis, let r = rects[ObjectIdentifier(p)] {
                    let extent = (axis == .horizontal ? r.width : r.height) - gap
                    if extent > 1 {
                        p.ratio = min(0.9, max(0.1, p.ratio + delta / extent))
                        if !dragged.contains(where: { $0 === p }) { dragged.append(p) }
                    }
                    break
                }
                n = p.parent
            }
        }
    }
}
