import AppKit
import IOKit.ps
import CalmCore

/// calmtile's own status block over the right end of the menu bar (`menuBarStatus`): how busy the Mac is
/// (`systemStatus`), workspace, battery, day and time, evenly spaced, on the menu bar's colour. macOS 26 lets no app
/// remove the Control Center icon or close the gap it would leave, so the block covers all status items instead. The
/// app menus on the left stay free. A click on the figures or the workspace opens a menu (`onClick`); the rest is
/// click-through and reaches the status item underneath. Like the bar it sits in the fixed layer: with
/// `canJoinAllSpaces` alone it was seen on one desktop only and stayed behind on a switch.
final class StatusBlock {
    enum Part { case system, workspace }

    private let panel: NSPanel
    /// Transparent, over the parts that take clicks: a window is click-through as a whole or not at all.
    private let clickPanel: NSPanel
    /// The rest of the menu bar, only while a desktop switch is drawn (`coverMenuBar`).
    private let cover: NSPanel
    private var coverSerial = 0
    private let view = StatusBlockView()
    private let clickView = ClickView()
    private let overview = OverviewWatch()
    private var clockTimer: Timer?
    private var inFixedLayer = false
    private var loggedNoLayer = false
    private var fadingOut = false
    /// From the leftmost status item to the right edge, as last measured with the desktops at rest.
    private var statusItemsWidth: CGFloat = 0
    /// The same on macOS 27, where the window list no longer has the status items.
    private let extras = MenuExtras.Watch()
    /// macOS adds an item of its own while the screen is recorded or shared, which pushes the others 62 points to the
    /// left at once; the leftmost one stuck out until the next measurement, up to 5 s later.
    private static let indicatorRoom: CGFloat = 64
    private var last: (workspace: String, settled: Bool)?

    /// The workspaces as dots, for `quiet`.
    struct Dots: Equatable {
        struct Dot: Equatable { let current: Bool; let occupied: Bool }
        var dots = [Dot]()
        /// The current workspace is free (its windows float).
        var free = false
    }

    /// The part clicked and where its menu belongs: the top left corner, in screen coordinates.
    var onClick: ((Part, NSPoint) -> Void)?

    init() {
        panel = StatusBlock.makePanel()
        panel.isOpaque = true
        panel.ignoresMouseEvents = true
        view.wantsLayer = true   // for the crossfade to the next workspace
        panel.contentView = view
        clickPanel = StatusBlock.makePanel()
        clickPanel.isOpaque = false
        clickPanel.backgroundColor = .clear
        clickPanel.ignoresMouseEvents = false   // set explicitly, or clicks fall through where nothing is drawn
        clickPanel.contentView = clickView
        cover = StatusBlock.makePanel()
        cover.isOpaque = true
        cover.ignoresMouseEvents = true
        cover.animationBehavior = .none   // it zoomed in, and the menu bar showed at both ends meanwhile
        clickView.onClick = { [weak self] in self?.clicked(at: $0) }
        extras.onChange = { [weak self] in
            guard let self = self, self.panel.isVisible, !self.fadingOut, let l = self.last else { return }
            self.show(workspace: l.workspace, settled: l.settled)
        }
        overview.onChange = { [weak self] open in if open { self?.orderOut() } }   // the next `show` brings it back
    }

    private static func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        // Above the status items, below pop-up menus (Control Center's panel, calmtile's menu), like the bar.
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        return p
    }

    var color = NSColor.black {
        didSet { panel.backgroundColor = color; cover.backgroundColor = color; view.background = color; view.needsDisplay = true }
    }

    /// Only the workspaces, day and time; a figure or the battery appears when it runs short (`menuBarStatusQuiet`).
    var quiet = false {
        didSet { if quiet != oldValue { view.quiet = quiet; view.needsDisplay = true } }
    }
    var dots = Dots() {
        didSet {
            guard dots != oldValue else { return }
            if quiet, panel.isVisible { view.crossfade() }
            view.dots = dots
            view.needsDisplay = true
        }
    }

    /// What of `system` is shown (`systemStatus`).
    var systemItems = [SystemLoad.Item]() {
        didSet { if systemItems != oldValue { view.systemItems = systemItems; view.needsDisplay = true } }
    }
    var system = SystemStats.Reading() {
        didSet { if system != oldValue { view.system = system; view.needsDisplay = true } }
    }

    /// `workspace` is the status item's title ("▦ 1", "▦ ⏸"). `settled`: no desktop switch is being drawn. During
    /// one the menu bar's status items slide along with the desktops, and a block that measured them then stretched
    /// over half the menu bar for a moment (seen: 1177 points instead of 462).
    func show(workspace: String, settled: Bool) {
        guard let main = NSScreen.screens.first else { hide(); return }
        let menuBar = main.frame.maxY - main.visibleFrame.maxY
        guard menuBar > 0 else { hide(); return }
        last = (workspace, settled)
        overview.start()
        if overview.isOpen() { orderOut(); return }
        if view.workspace != workspace {
            if panel.isVisible, !quiet { view.crossfade() }
            view.workspace = workspace
            view.needsDisplay = true
        }
        if clockTimer == nil {
            refreshClock()
            extras.refresh()
            let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
                self?.refreshClock()
                self?.extras.refresh()
            }
            RunLoop.main.add(t, forMode: .common)
            clockTimer = t
        }
        // From a little left of the leftmost status item (or as far as the contents need) to the right edge.
        let right = main.frame.maxX
        if settled { statusItemsWidth = right - (StatusBlock.leftmostStatusItem(on: main, menuBar: menuBar) ?? right) }
        let items = max(statusItemsWidth, extras.width ?? 0)
        var left = right - max(items > 0 ? items + StatusBlock.indicatorRoom : 0, view.contentWidth()) - 8
        // The status items move by a point or two with every workspace number and figure: the edge does not follow
        // that, it would twitch on each switch. The 8 points of room above take the small steps to the left.
        let shown = panel.frame
        if panel.isVisible, shown.maxX == right, shown.minX > left - 24, shown.minX <= left + 6 { left = shown.minX }
        let r = NSRect(x: left, y: main.frame.maxY - menuBar, width: right - left, height: menuBar)
        if panel.frame != r { panel.setFrame(r, display: true) }
        let area = view.clickArea()
        let c = NSRect(x: r.minX + area.minX, y: r.minY, width: area.width, height: r.height)
        if clickPanel.frame != c { clickPanel.setFrame(c, display: true) }
        if fadingOut { fadingOut = false; setAlpha(1, of: panel) }
        // Without the fixed layer the panels are on one desktop only and have to follow to the next.
        if !panel.isVisible || !clickPanel.isVisible || (!inFixedLayer && !panel.isOnActiveSpace) { order() }
    }

    private func order() {
        panel.orderFrontRegardless()
        clickPanel.orderFrontRegardless()
        inFixedLayer = [panel, clickPanel].allSatisfy { FixedLayer.hold($0) }
        if !inFixedLayer, !loggedNoLayer {
            loggedNoLayer = true
            Log.write("status block: the fixed layer is not available, it follows the desktops a moment late")
        }
    }

    /// Call right before a desktop switch. macOS slides the menu bars of both desktops through, and their status items
    /// passed by in the open part left of the block. That part is covered until `arrived` says the slide is over (at
    /// the latest after 1.5 s); then the app menus fade in again.
    func coverMenuBar(until arrived: @escaping () -> Bool) {
        guard panel.isVisible, !fadingOut, let main = NSScreen.screens.first else { return }
        coverSerial += 1
        let b = panel.frame
        cover.setFrame(NSRect(x: main.frame.minX, y: b.minY, width: b.minX + 4 - main.frame.minX, height: b.height), display: true)   // 4: into the block's empty margin
        setAlpha(1, of: cover)
        cover.orderFrontRegardless()
        guard FixedLayer.hold(cover) else { uncover(); return }   // it would slide along
        waitForArrival(arrived, serial: coverSerial, deadline: Date().addingTimeInterval(1.5))
    }

    private func waitForArrival(_ arrived: @escaping () -> Bool, serial: Int, deadline: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self = self, self.coverSerial == serial else { return }   // the next switch took over
            guard arrived() || Date() > deadline else {
                self.waitForArrival(arrived, serial: serial, deadline: deadline)
                return
            }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.12
                self.cover.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                if self?.coverSerial == serial { self?.uncover() }
            })
        }
    }

    private func uncover() {
        coverSerial += 1
        if cover.isVisible { cover.orderOut(nil) }
    }

    private func orderOut() {
        uncover()
        for p in [panel, clickPanel] where p.isVisible { p.orderOut(nil) }
        if fadingOut { fadingOut = false; setAlpha(1, of: panel) }
    }

    /// At once, also when a fade is under way.
    private func setAlpha(_ alpha: CGFloat, of window: NSWindow) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            window.animator().alphaValue = alpha
        }
    }

    private func fadeOut() {
        uncover()
        if clickPanel.isVisible { clickPanel.orderOut(nil) }
        guard panel.isVisible, !fadingOut else { return }
        fadingOut = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            if self?.fadingOut == true { self?.orderOut() }   // not when `show` came in between
        })
    }

    private func clicked(at p: NSPoint) {
        guard let hit = view.part(atX: p.x - panel.frame.minX) else { return }
        onClick?(hit.part, NSPoint(x: panel.frame.minX + hit.minX, y: panel.frame.minY))
    }

    func hide() {
        clockTimer?.invalidate()
        clockTimer = nil
        fadeOut()
    }

    private func refreshClock() {
        let clock = StatusBlockView.clockText(Date())
        let battery = StatusBlock.battery()
        if clock != view.clock || battery != view.battery {
            view.clock = clock
            view.battery = battery
            view.needsDisplay = true
        }
    }

    /// Left edge (AppKit x) of the leftmost status item on the main display's menu bar. Since macOS 26 Control
    /// Center hosts every app's status item as its own window on the status level, so the window list has them all.
    private static func leftmostStatusItem(on main: NSScreen, menuBar: CGFloat) -> CGFloat? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let level = Int(CGWindowLevelForKey(.statusWindow))
        let me = ProcessInfo.processInfo.processIdentifier
        var left: CGFloat?
        for w in list {
            guard w[kCGWindowLayer as String] as? Int == level,
                  w[kCGWindowOwnerPID as String] as? Int32 != me,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let width = b["Width"], let height = b["Height"],
                  y == 0, height <= menuBar + 1, width < main.frame.width / 2,
                  x >= main.frame.minX, x < main.frame.maxX else { continue }
            left = min(left ?? x, x)
        }
        return left
    }

    /// Charge of the internal battery in percent and whether it charges; nil on a Mac without one.
    struct Battery: Equatable { let percent: Int; let charging: Bool }

    static func battery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return Battery(percent: Int((Double(now) / Double(max) * 100).rounded()), charging: d[kIOPSIsChargingKey] as? Bool ?? false)
        }
        return nil
    }
}

/// Draws nothing; hands over where it was clicked, in screen coordinates.
private final class ClickView: NSView {
    var onClick: ((NSPoint) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
    override func mouseDown(with event: NSEvent) { clicked(event) }
    override func rightMouseDown(with event: NSEvent) { clicked(event) }
    /// Where the event happened, not where the pointer is by now: on a busy Mac it has moved on.
    private func clicked(_ event: NSEvent) {
        guard let window else { return }
        onClick?(window.convertPoint(toScreen: event.locationInWindow))
    }
}

private final class StatusBlockView: NSView {
    var workspace = ""
    var clock = ""
    var battery: StatusBlock.Battery?
    var systemItems = [SystemLoad.Item]()
    var system = SystemStats.Reading()
    var quiet = false
    var dots = StatusBlock.Dots()
    var background = NSColor.black
    private let foreground = NSColor.white
    private let spacing: CGFloat = 18
    private let rightPadding: CGFloat = 10

    override var isFlipped: Bool { return true }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("dMMM")   // "23. Nov.", without the weekday
        return f
    }()
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("HHmm")
        return f
    }()
    static func clockText(_ date: Date) -> String {
        return "\(dayFormatter.string(from: date))  \(timeFormatter.string(from: date))"
    }
    /// The menu bar's font with digits of one width, so nothing moves when a number changes.
    private var font: NSFont {
        return NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
    }

    /// The next drawing fades in over the present one instead of replacing it at once.
    func crossfade() {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.2
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(fade, forKey: kCATransition)
    }

    /// Text, or a symbol followed by its text. `minTextWidth` keeps the pieces left of it still while the figure changes.
    private struct Piece {
        var symbol: NSImage?
        let text: NSAttributedString
        var minTextWidth: CGFloat = 0
        var part: StatusBlock.Part?   // nil: not clickable
        var width: CGFloat { return (symbol.map { $0.size.width + 5 } ?? 0) + max(minTextWidth, ceil(text.size().width)) }
    }

    private func symbol(_ name: String, _ color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }

    /// The workspaces as an image: a bar for the one shown, dots for the others, faint without windows.
    private func dotsImage() -> NSImage {
        let dot: CGFloat = 6, bar: CGFloat = 18, gap: CGFloat = 6
        let width = dots.dots.reduce(0) { $0 + ($1.current ? bar : dot) } + gap * CGFloat(max(0, dots.dots.count - 1))
        let (all, free, ink) = (dots.dots, dots.free, foreground)
        return NSImage(size: NSSize(width: max(1, width), height: dot), flipped: false) { _ in
            var x: CGFloat = 0
            for d in all {
                let r = NSRect(x: x, y: 0, width: d.current ? bar : dot, height: dot)
                ink.withAlphaComponent(d.current ? 1 : d.occupied ? 0.6 : 0.28).set()
                if d.current && free {
                    let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), xRadius: 2.25, yRadius: 2.25)
                    p.lineWidth = 1.5
                    p.stroke()
                } else {
                    NSBezierPath(roundedRect: r, xRadius: dot / 2, yRadius: dot / 2).fill()
                }
                x += r.width + gap
            }
            return true
        }
    }

    private func color(_ level: SystemLoad.Level) -> NSColor {
        switch level {
        case .normal: return foreground
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }

    /// One figure of `systemStatus`; nil while there is no reading yet.
    private func piece(_ item: SystemLoad.Item) -> Piece? {
        let name: String, text: String, widest: String, level: SystemLoad.Level
        switch item {
        case .cpu:
            guard let cpu = system.cpu else { return nil }
            (name, text, widest) = ("cpu", SystemStats.percent(cpu), SystemStats.percent(0.88))
            level = SystemLoad.cpuLevel(cpu)
        case .gpu:
            guard let gpu = system.gpu else { return nil }
            (name, text, widest) = ("cube", SystemStats.percent(gpu), SystemStats.percent(0.88))
            level = SystemLoad.gpuLevel(gpu)
        case .memory:
            guard system.memoryUsed > 0 else { return nil }
            (name, text, widest) = ("memorychip", SystemStats.percent(system.memoryShare), SystemStats.percent(0.88))
            level = SystemLoad.memoryLevel(pressure: system.memoryPressure)
        case .disk:
            guard let free = system.diskFree, let total = system.diskTotal else { return nil }
            (name, text, widest) = ("internaldrive", SystemStats.shortDisk(free), "")
            level = SystemLoad.diskLevel(free: free, total: total)
        }
        if quiet, level == .normal { return nil }
        let color = self.color(level)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: color,
        ]
        return Piece(symbol: symbol(name, color), text: NSAttributedString(string: text, attributes: attrs),
                     minTextWidth: ceil(NSAttributedString(string: widest, attributes: attrs).size().width), part: .system)
    }

    /// The pieces from left to right. The clickable ones come first, so one panel covers them.
    private func pieces() -> [Piece] {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: foreground]
        var out = systemItems.compactMap { piece($0) }
        // Paused has no dots: the text says so.
        if quiet, !dots.dots.isEmpty, !workspace.contains("\u{23F8}") {
            out.append(Piece(symbol: dotsImage(), text: NSAttributedString(string: ""), part: .workspace))
        } else if !workspace.isEmpty {
            let widest = ["\u{25A6} 0", "\u{25A1} 0"].map { ceil(NSAttributedString(string: $0, attributes: attrs).size().width) }.max() ?? 0
            out.append(Piece(text: NSAttributedString(string: workspace, attributes: attrs), minTextWidth: widest, part: .workspace))
        }
        let batteryLevel = battery.map { SystemLoad.batteryLevel(percent: $0.percent, charging: $0.charging) } ?? .normal
        if let b = battery, !quiet || batteryLevel != .normal {
            let color = quiet ? self.color(batteryLevel) : foreground
            let name = b.charging ? "battery.100percent.bolt"
                : "battery.\([0, 25, 50, 75, 100].min(by: { abs($0 - b.percent) < abs($1 - b.percent) }) ?? 100)percent"
            out.append(Piece(symbol: symbol(name, color),
                             text: NSAttributedString(string: SystemStats.percent(Double(b.percent) / 100), attributes: [.font: font, .foregroundColor: color])))
        }
        if !clock.isEmpty { out.append(Piece(text: NSAttributedString(string: clock, attributes: attrs))) }
        return out
    }

    func contentWidth() -> CGFloat {
        let ps = pieces()
        return ps.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, ps.count - 1)) + rightPadding
    }

    /// Every piece with its left edge.
    private func layout(width: CGFloat) -> [(piece: Piece, x: CGFloat)] {
        var x = width - rightPadding
        var out = [(piece: Piece, x: CGFloat)]()
        for p in pieces().reversed() {
            x -= p.width
            out.append((p, x))
            x -= spacing
        }
        return out.reversed()
    }

    /// The clickable pieces with half the gap on either side, so there is no dead spot between them.
    private func clickable() -> [(part: StatusBlock.Part, x: CGFloat, from: CGFloat, to: CGFloat)] {
        return layout(width: bounds.width).compactMap { p, x in
            p.part.map { ($0, x, x - spacing / 2, x + p.width + spacing / 2) }
        }
    }

    func clickArea() -> (minX: CGFloat, width: CGFloat) {
        let c = clickable()
        guard let first = c.first, let last = c.last else { return (0, 0) }
        return (first.from, last.to - first.from)
    }

    /// The part at `x`, and the left edge its menu lines up with: the first piece of that part.
    func part(atX x: CGFloat) -> (part: StatusBlock.Part, minX: CGFloat)? {
        let c = clickable()
        guard let hit = c.first(where: { x >= $0.from && x <= $0.to }) else { return nil }
        return (hit.part, (c.first { $0.part == hit.part } ?? hit).from)
    }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
        for (p, x) in layout(width: bounds.width) {
            var px = x
            if let s = p.symbol {
                s.draw(in: NSRect(x: px, y: (bounds.height - s.size.height) / 2, width: s.size.width, height: s.size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                px += s.size.width + 5
            }
            p.text.draw(at: NSPoint(x: px, y: (bounds.height - p.text.size().height) / 2))
        }
    }
}
