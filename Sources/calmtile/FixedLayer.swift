import AppKit

/// A layer of the window server's own that no desktop switch moves, as SketchyBar and JankyBorders use: a window
/// on every desktop (`canJoinAllSpaces`) slides out with the desktop being left and a copy slides in with the next
/// one, even when stationary (measured on macOS 26: x from 0 to -1504 in 0.4 s, the strip black meanwhile). A window
/// moved into this layer stays where it is. Private SkyLight calls, looked up at run time: without them the bar
/// keeps the old behaviour.
enum FixedLayer {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Void
    private typealias SpacesOf = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static func symbol<T>(_ name: String, as: T.Type) -> T? {
        guard let lib = skyLight, let p = dlsym(lib, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }
    private static let addWindows = symbol("SLSSpaceAddWindowsAndRemoveFromSpaces", as: AddWindows.self)
    private static let spacesOf = symbol("SLSCopySpacesForWindows", as: SpacesOf.self)

    /// The layer, created once; nil when a call is missing.
    private static let space: (cid: Int32, sid: UInt64)? = {
        guard let main = symbol("SLSMainConnectionID", as: MainConnection.self),
              let create = symbol("SLSSpaceCreate", as: SpaceCreate.self),
              let level = symbol("SLSSpaceSetAbsoluteLevel", as: SetLevel.self),
              let show = symbol("SLSShowSpaces", as: ShowSpaces.self), addWindows != nil else { return nil }
        let cid = main()
        let sid = create(cid, 1, 0)
        guard sid != 0 else { return nil }
        _ = level(cid, sid, 0)
        _ = show(cid, [NSNumber(value: sid)] as CFArray)
        return (cid, sid)
    }()

    /// Moves the window into the layer; false when that is not possible here. The call has no usable result (macOS 27
    /// leaves a random number, which read as a failure on every call), so the window server is asked where it is.
    @discardableResult
    static func hold(_ window: NSWindow) -> Bool {
        guard let s = space, let add = addWindows, window.windowNumber > 0 else { return false }
        let list = [NSNumber(value: window.windowNumber)] as CFArray
        add(s.cid, s.sid, list, 0x7)
        // 0xF: spaces of every type; the layer is not among the user's own (0x7).
        let on = spacesOf?(s.cid, 0xF, list)?.takeRetainedValue() as? [NSNumber]
        return on?.contains { $0.uint64Value == s.sid } ?? false
    }
}

/// Tells when Mission Control, App Exposé or Show Desktop is open. macOS does not take the windows of the fixed layer
/// away for it, so their owner has to. The Dock announces them through Accessibility notifications on its application
/// element (the names yabai listens to as well).
final class OverviewWatch {
    /// Called on the main thread; true when one of them opens, false when it closes.
    var onChange: ((Bool) -> Void)?
    private var since: Date?
    private var observer: AXObserver?
    private var dockPid: pid_t = 0

    private static let openNotifications = ["AXExposeShowAllWindows", "AXExposeShowFrontWindows", "AXExposeShowDesktop"]
    private static let exitNotification = "AXExposeExit"

    /// A missed exit notification (the Dock restarted meanwhile) must not count as open for good.
    func isOpen() -> Bool {
        if let s = since, Date().timeIntervalSince(s) > 1.5, !Windows.overviewOpen() { since = nil }
        return since != nil
    }

    /// Cheap when it is already listening; registers again when the Dock has restarted.
    func start() {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let pid = dock.processIdentifier
        if pid == dockPid, observer != nil { return }
        if let old = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(old), .defaultMode)
            observer = nil
        }
        dockPid = pid
        since = nil
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, name, refcon in
            guard let refcon = refcon else { return }
            Unmanaged<OverviewWatch>.fromOpaque(refcon).takeUnretainedValue().dockSaid(name as String)
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let new = created else { return }
        let app = AXUIElementCreateApplication(pid)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for name in OverviewWatch.openNotifications + [OverviewWatch.exitNotification] {
            AXObserverAddNotification(new, app, name as CFString, me)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(new), .defaultMode)
        observer = new
    }

    private func dockSaid(_ name: String) {
        if OverviewWatch.openNotifications.contains(name) {
            since = Date()
            onChange?(true)
        } else if name == OverviewWatch.exitNotification {
            since = nil
            onChange?(false)
        }
    }
}
