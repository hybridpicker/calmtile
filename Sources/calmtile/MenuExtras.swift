import AppKit
import ApplicationServices

/// Where the menu bar's status items are, asked from the apps that own them through Accessibility. macOS 27 no longer
/// draws them as windows of their own, so the window list (`StatusBlock.leftmostStatusItem`) has none of them.
enum MenuExtras {
    struct Item { let bundleID: String; let frame: CGRect }

    /// Every status item of the running apps, in Accessibility coordinates. Asks each app, so never on the main thread.
    static func all(of apps: [(pid: pid_t, bundleID: String)]) -> [Item] {
        var out = [Item]()
        for app in apps {
            let el = AXUIElementCreateApplication(app.pid)
            AXUIElementSetMessagingTimeout(el, 0.25)
            guard let bar = value(el, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
                  let items = value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for item in items {
                var p = CGPoint.zero, s = CGSize.zero
                guard let pv = value(item, kAXPositionAttribute), CFGetTypeID(pv) == AXValueGetTypeID(),
                      let sv = value(item, kAXSizeAttribute), CFGetTypeID(sv) == AXValueGetTypeID(),
                      AXValueGetValue(pv as! AXValue, .cgPoint, &p), AXValueGetValue(sv as! AXValue, .cgSize, &s) else { continue }
                out.append(Item(bundleID: app.bundleID, frame: CGRect(origin: p, size: s)))
            }
        }
        return out
    }

    static func runningApps() -> [(pid: pid_t, bundleID: String)] {
        return NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0.bundleIdentifier ?? "?") }
    }

    /// Keeps track of how far the status items reach to the left. The apps are asked on a queue of their own: those that
    /// had items the last time on every `refresh`, all of them once a minute and after an app was started.
    final class Watch {
        /// Distance from the leftmost status item to the right edge of the main display; nil until it is known.
        private(set) var width: CGFloat?
        var onChange: (() -> Void)?
        private let queue = DispatchQueue(label: "calmtile.menu-extras", qos: .utility)
        private var owners = Set<pid_t>()
        private var allAt = Date.distantPast
        private var running = false

        init() {
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                                              object: nil, queue: .main) { [weak self] _ in self?.allAt = .distantPast }
        }

        func refresh() {
            guard !running, let main = NSScreen.screens.first else { return }
            running = true
            let everyone = Date().timeIntervalSince(allAt) > 60, me = getpid()
            if everyone { allAt = Date() }
            let apps = MenuExtras.runningApps().filter { $0.pid != me && (everyone || owners.contains($0.pid)) }
            let screen = main.frame, menuBar = main.frame.maxY - main.visibleFrame.maxY
            queue.async { [weak self] in
                var found = Set<pid_t>(), left: CGFloat?
                for app in apps {
                    for item in MenuExtras.all(of: [app]) {
                        found.insert(app.pid)
                        // On the right half of the menu bar only: an item macOS has no room for is parked elsewhere.
                        let f = item.frame
                        guard f.minY >= 0, f.maxY <= menuBar + 1, f.width > 0, f.minX >= screen.width / 2, f.maxX <= screen.width else { continue }
                        left = min(left ?? f.minX, f.minX)
                    }
                }
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.running = false
                    self.owners = everyone ? found : self.owners.union(found)
                    let width = left.map { screen.width - $0 }
                    if width != self.width { self.width = width; self.onChange?() }
                }
            }
        }
    }

    private static func value(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    /// Test aid (`--dump-menu-extras`): owner and place of every status item, never a title.
    static func dump() -> String {
        let t0 = Date()
        let lines = all(of: runningApps()).sorted { $0.frame.minX < $1.frame.minX }
            .map { "\($0.bundleID) x=\(Int($0.frame.minX)) y=\(Int($0.frame.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))" }
        return (["trusted=\(AXIsProcessTrusted())"] + lines + ["\(Int(Date().timeIntervalSince(t0) * 1000)) ms"]).joined(separator: "\n")
    }
}
