import AppKit
import CalmCore

/// The tabs above a stack (`stackWhenFull`): one per window that shares the tile, so a covered window stays in sight.
/// App icon and app name only, never a window title. A click brings that window to the front. The panels belong to the
/// desktop they were opened on and slide with it, like the windows below them.
final class StackTabs {
    struct Tab: Equatable {
        let id: WindowID
        let name: String
        let pid: pid_t
    }
    struct Strip: Equatable {
        let tabs: [Tab]
        let front: WindowID
        /// In Accessibility coordinates (origin top-left of the main display, y down).
        let frame: CGRect
    }

    /// Per workspace, so that the panels of one desktop never have to move to another.
    private var panels = [Int: [NSPanel]]()
    var onSelect: ((WindowID) -> Void)?
    var background = NSColor.black { didSet { each { $0.background = background } } }
    var accent = NSColor.white { didSet { each { $0.accent = accent } } }

    private func each(_ change: (StripView) -> Void) {
        for p in panels.values.joined() { if let v = p.contentView as? StripView { change(v); v.needsDisplay = true } }
    }

    func show(_ strips: [Strip], on workspace: Int) {
        guard let mainHeight = NSScreen.screens.first?.frame.height else { return }
        var own = panels[workspace] ?? []
        while own.count < strips.count { own.append(makePanel()) }
        panels[workspace] = own
        for (p, s) in zip(own, strips) {
            let r = NSRect(x: s.frame.minX, y: mainHeight - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            if p.frame != r { p.setFrame(r, display: true) }
            if let v = p.contentView as? StripView, v.strip != s { v.strip = s }
            // Left on another desktop (the numbers of the desktops changed): ordering it in again brings it here.
            if p.isVisible, !p.isOnActiveSpace { p.orderOut(nil) }
            if !p.isVisible { p.orderFrontRegardless() }
        }
        for p in own.dropFirst(strips.count) where p.isVisible { p.orderOut(nil) }
    }

    func hide(on workspace: Int) {
        for p in panels[workspace] ?? [] where p.isVisible { p.orderOut(nil) }
    }

    func hideAll(except workspace: Int? = nil) {
        for n in panels.keys where n != workspace { hide(on: n) }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.isOpaque = true
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        // Over the apps' windows, under their menus and popovers. Hidden by Mission Control (transient).
        p.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)
        p.collectionBehavior = [.transient, .ignoresCycle]
        let v = StripView()
        v.background = background
        v.accent = accent
        v.onSelect = { [weak self] in self?.onSelect?($0) }
        p.contentView = v
        return p
    }
}

private final class StripView: NSView {
    var strip: StackTabs.Strip? {
        didSet {
            icons = strip.map { $0.tabs.map { NSRunningApplication(processIdentifier: $0.pid)?.icon } } ?? []
            setAccessibilityElement(true)
            setAccessibilityRole(.tabGroup)
            setAccessibilityLabel(strip.map { s in "Stack: " + s.tabs.map { $0.name + ($0.id == s.front ? " (in front)" : "") }.joined(separator: ", ") })
            needsDisplay = true
        }
    }
    var background = NSColor.black
    var accent = NSColor.white
    var onSelect: ((WindowID) -> Void)?
    private var icons = [NSImage?]()

    override var isFlipped: Bool { return true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

    private func rect(of i: Int, count: Int) -> NSRect {
        let width = min(190, bounds.width / CGFloat(max(1, count)))
        return NSRect(x: CGFloat(i) * width, y: 0, width: width, height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
        guard let strip = strip else { return }
        // Readable on a light theme's background too.
        let rgb = background.usingColorSpace(.sRGB) ?? .black
        let light = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent > 0.55
        let ink: NSColor = light ? .black : .white
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        for (i, tab) in strip.tabs.enumerated() {
            let r = rect(of: i, count: strip.tabs.count), front = tab.id == strip.front
            if front {
                ink.withAlphaComponent(0.16).setFill()
                r.fill()
                accent.setFill()
                NSRect(x: r.minX, y: r.maxY - 2, width: r.width, height: 2).fill()
            }
            var x = r.minX + 8
            if i < icons.count, let icon = icons[i] {
                icon.draw(in: NSRect(x: x, y: (r.height - 15) / 2, width: 15, height: 15), from: .zero, operation: .sourceOver,
                          fraction: front ? 1 : 0.7, respectFlipped: true, hints: nil)
                x += 21
            }
            let text = NSAttributedString(string: tab.name, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: front ? .medium : .regular),
                .foregroundColor: ink.withAlphaComponent(front ? 1 : 0.7), .paragraphStyle: style,
            ])
            let h = ceil(text.size().height)
            text.draw(in: NSRect(x: x, y: (r.height - h) / 2, width: max(0, r.maxX - 6 - x), height: h))
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let strip = strip else { return }
        let p = convert(event.locationInWindow, from: nil)
        if let i = strip.tabs.indices.first(where: { rect(of: $0, count: strip.tabs.count).contains(p) }) { onSelect?(strip.tabs[i].id) }
    }
}
