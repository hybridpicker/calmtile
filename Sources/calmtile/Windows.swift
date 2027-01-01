import AppKit
import ApplicationServices
import CalmCore

// Private but long-stable API (also used by AeroSpace, yabai, Rectangle): AXUIElement -> CGWindowID.
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

struct AXWin {
    let id: WindowID
    let element: AXUIElement
    let pid: pid_t
    let bundleID: String
    let resizable: Bool
}

enum Screens {
    /// Monitors in Accessibility coordinates (origin top-left of the main display, y down),
    /// usable area only (below the menu bar, beside the Dock). Main display first, then left to right.
    /// `barHeight`: the top of the main display is left to calmtile's bar (`barFrame`).
    static func monitors(barHeight: CGFloat = 0) -> [Monitor] {
        let all = NSScreen.screens
        guard let main = all.first else { return [] }
        let mainHeight = main.frame.height
        let barBottom = barHeight > 0 ? barFrame(height: barHeight)?.maxY ?? 0 : 0
        let ordered = [main] + all.dropFirst().sorted { $0.frame.minX < $1.frame.minX }
        return ordered.enumerated().map { (i, s) in
            var v = s.visibleFrame
            // The menu bar calmtile hid while mirrored: AppKit keeps the old usable area until something else
            // changes the screens, so the top of the main display is taken from the screen itself.
            if i == 0, MenuBarHiding.active { v = CGRect(x: v.minX, y: v.minY, width: v.width, height: s.frame.maxY - v.minY) }
            let y = mainHeight - v.maxY
            let top = i == 0 ? max(0, barBottom - y) : 0
            return Monitor(id: i, frame: Monitor.aligned(CGRect(x: v.minX, y: y + top, width: v.width,
                                                                height: v.height - top)))
        }
    }

    /// Whether any display is mirrored: in a mirror set or showing another display's picture (a projector set to
    /// mirror). The online list, because a display mirrored in hardware is not in the active one.
    static func mirrored() -> Bool {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return false }
        return ids.prefix(Int(count)).contains {
            CGDisplayIsInMirrorSet($0) != 0 || CGDisplayMirrorsDisplay($0) != kCGNullDirectDisplay
        }
    }

    /// Right and bottom edge of the main display (the whole screen, not the usable area), in Accessibility coordinates.
    static func physicalEdges() -> (right: CGFloat, bottom: CGFloat) {
        guard let main = NSScreen.screens.first else { return (0, 0) }
        return (main.frame.maxX, main.frame.height)
    }

    /// Where the bar goes: the top edge of the main display, over the menu bar. With the menu bar set to always
    /// show, the bar is at least as high as the menu bar and covers it; macOS still keeps that strip out of the
    /// usable area, so Finder starts the desktop icons below it. (With the bar below a shown menu bar, or over a
    /// hidden one, the first row of icons lay under the bar: Finder places them from the top of the usable area
    /// and nothing tells it to leave room for another window.)
    static func barFrame(height: CGFloat) -> CGRect? {
        guard let main = NSScreen.screens.first else { return nil }
        let menuBar = main.frame.maxY - main.visibleFrame.maxY
        return CGRect(x: main.frame.minX, y: 0, width: main.frame.width, height: max(height, menuBar))
    }
}

enum Windows {
    static func isTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Longest wait for one Accessibility answer. Set on the system-wide element it is the default for every
    /// element (window elements do not inherit what is set on their application element; without this they wait
    /// the system's 6 s on an app that does not answer, once per attribute). Well below the key tap's 250 ms, so
    /// that one late answer (Terminal while it opens a window: exactly 250 ms, measured) never makes a key late.
    static let messagingTimeout: Float = 0.15
    /// How long an app that let a call time out is left alone (its windows keep their last known state): 0.25 s
    /// after one timeout, doubling with every further one up to 4 s. A busy app that answers late once (Terminal
    /// while it opens a window, measured) is back at once; a hung one costs a timeout every few seconds.
    private static func stallPause(after timeouts: Int) -> CFTimeInterval {
        return min(4.0, 0.25 * pow(2.0, Double(max(0, timeouts - 1))))
    }

    static func setDefaultTimeout() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), messagingTimeout)
    }

    /// The back-off state is shared by the main thread and the listing thread.
    private static let stallLock = NSLock()
    private static var stalledUntil = [pid_t: CFTimeInterval]()
    private static var timeouts = [pid_t: Int]()
    private static var stallLogged = [pid_t: CFTimeInterval]()

    /// The app sent a notification, so it is answering: stop leaving it alone.
    static func alive(_ pid: pid_t) {
        stallLock.lock(); defer { stallLock.unlock() }
        stalledUntil[pid] = nil
        timeouts[pid] = nil
    }

    /// True while `pid` is being left alone after a timeout. Every read and write to its elements returns at once.
    static func isStalled(_ pid: pid_t) -> Bool {
        stallLock.lock(); defer { stallLock.unlock() }
        guard let t = stalledUntil[pid] else { return false }
        if CACurrentMediaTime() < t { return true }
        stalledUntil[pid] = nil
        return false
    }

    private static func pid(of el: AXUIElement) -> pid_t {
        var p: pid_t = 0
        AXUIElementGetPid(el, &p)   // local, no round trip
        return p
    }

    /// Run one Accessibility call unless the element's app is stalled; a call that ran into the timeout stalls
    /// the app for a while (`stallPause`), so a hung app costs one timeout per pause instead of one per attribute
    /// and tick. Only a real timeout counts (an app answering "cannot complete" at once is not hung); any answer
    /// in time ends the back-off.
    private static func call(_ el: AXUIElement, _ work: () -> AXError) -> AXError {
        let p = pid(of: el)
        if p != 0, isStalled(p) { return .cannotComplete }
        Profile.ax()
        let t0 = CACurrentMediaTime()
        let err = work()
        guard p != 0 else { return err }
        if err == .cannotComplete, CACurrentMediaTime() - t0 >= Double(messagingTimeout) * 0.8 {
            let now = CACurrentMediaTime()
            stallLock.lock()
            let n = (timeouts[p] ?? 0) + 1
            timeouts[p] = n
            stalledUntil[p] = now + stallPause(after: n)
            let log = n >= 3 && now - (stallLogged[p] ?? 0) > 30   // a hang, once per hang
            if log { stallLogged[p] = now }
            stallLock.unlock()
            if log {
                Log.write("app \(NSRunningApplication(processIdentifier: p)?.bundleIdentifier ?? String(p)) did not answer \(n) times in a row: left alone for up to 4 s at a time")
            }
        } else {
            stallLock.lock()
            if timeouts[p] != nil { timeouts[p] = nil }
            stallLock.unlock()
        }
        return err
    }

    /// Register for `name` on `app` under the usual timeout and back-off (a starting app may not answer yet).
    static func addNotification(_ obs: AXObserver, _ app: AXUIElement, _ name: String, _ refcon: UnsafeMutableRawPointer) -> AXError {
        return call(app) { AXObserverAddNotification(obs, app, name as CFString, refcon) }
    }

    private static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var ref: CFTypeRef?
        guard call(el, { AXUIElementCopyAttributeValue(el, name as CFString, &ref) }) == .success else { return nil }
        return ref as? T
    }

    @discardableResult
    private static func set(_ el: AXUIElement, _ name: String, _ value: CFTypeRef) -> AXError {
        return call(el) { AXUIElementSetAttributeValue(el, name as CFString, value) }
    }

    /// Windows of each app from the last listing that reached it, handed out again while the app is stalled.
    private static var lastListed = [pid_t: [AXWin]]()

    private static var enabledPids = Set<pid_t>()

    /// Chromium and Electron apps (Chrome, Slack, Teams, VS Code) expose no windows until an assistive
    /// client asks for it; AXManualAccessibility is their documented switch (no UI side effects).
    static func enableAccessibility(_ ax: AXUIElement, pid: pid_t) {
        stallLock.lock()
        let first = enabledPids.insert(pid).inserted
        stallLock.unlock()
        guard first else { return }
        AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    private static var regular = [NSRunningApplication]()
    private static var regularAt: CFTimeInterval = -1
    private static var observingWorkspace = false

    /// Running apps with a Dock icon. Walking `runningApplications` and asking each one for its activation policy
    /// cost about 16 ms with ~120 processes (the profile's observe phase, which does nothing else once every app is
    /// observed), and it ran twice per tick. The list only changes when an app
    /// launches, quits or turns into a regular app (which it does on activation), so it is kept until then, and
    /// refreshed every 30 s regardless (every 5 s cost 4-5 ms per tick on average once the timer slows to 1 s).
    static func regularApps() -> [NSRunningApplication] {
        if !observingWorkspace {
            observingWorkspace = true
            let nc = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                         NSWorkspace.didActivateApplicationNotification] {
                nc.addObserver(forName: name, object: nil, queue: .main) { _ in regularAt = -1 }
            }
        }
        let now = CACurrentMediaTime()
        if regularAt < 0 || now - regularAt > 30 {
            regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
            regularAt = now
        }
        return regular
    }

    /// Layer-0 windows the window server draws right now, by owning process, and their frames (Accessibility
    /// coordinates: both count from the top left of the main display): one call for all apps.
    static func onscreen() -> (byPid: [pid_t: [WindowID]], frames: [WindowID: CGRect]) {
        Profile.ws()
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID),
              let list = (raw as NSArray) as? [[String: Any]] else { return ([:], [:]) }
        var out = [pid_t: [WindowID]]()
        var frames = [WindowID: CGRect]()
        for w in list where (w["kCGWindowLayer"] as? Int) == 0 {
            guard let pid = w["kCGWindowOwnerPID"] as? Int, let n = w["kCGWindowNumber"] as? Int else { continue }
            out[pid_t(pid), default: []].append(WindowID(n))
            if let b = w["kCGWindowBounds"] as? [String: Any], let r = CGRect(dictionaryRepresentation: b as CFDictionary) {
                frames[WindowID(n)] = r
            }
        }
        for k in out.keys { out[k]?.sort() }
        return (out, frames)
    }

    /// One listing: the managed windows, and the window server's frame of every window it draws right now.
    struct Listing {
        var windows: [AXWin]
        var frames: [WindowID: CGRect]
    }

    /// What the window server showed of an app when it was last listed, and when that was.
    private static var listedOnscreen = [pid_t: [WindowID]]()
    private static var listedAt = [pid_t: CFTimeInterval]()

    /// The managed windows of every regular app (see `classify`).
    ///
    /// Asking an app for its windows is a round trip to that app's main thread; with apps paged out under memory
    /// pressure each one took 50-250 ms (measured with InDesign, Acrobat, Calendar, Preview), and every tick asked
    /// all of them. An app is asked again only when something can have changed: it sent a notification (`changed`),
    /// the window server shows a different set of its windows (opened, closed, minimized, hidden, another desktop),
    /// or a few seconds have passed (10 s for an app with no windows at all). Otherwise its last answer stands.
    /// `all` asks again every app that has windows in either view, as right after a desktop switch, when the
    /// Accessibility view lags the window server; an app with no window in either has nothing to catch up on.
    static func list(excluding selfPid: pid_t, ignoring ignored: [String] = [], changed: Set<pid_t> = [], all: Bool = true) -> Listing {
        return list(apps: apps(excluding: selfPid, ignoring: ignored), changed: changed, all: all)
    }

    /// An app as the listing needs it, read on the main thread.
    struct AppRef {
        let pid: pid_t
        let bundleID: String
    }

    /// The regular apps that calmtile manages (main thread).
    static func apps(excluding selfPid: pid_t, ignoring ignored: [String]) -> [AppRef] {
        return regularApps()
            .filter { $0.processIdentifier != selfPid && !ignored.contains($0.bundleIdentifier ?? "") }
            .map { AppRef(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier ?? "?") }
    }

    /// The listing itself; safe to run off the main thread, but on one thread at a time (its memory of the last
    /// answers is not shared).
    /// `waiting`: apps opening a window right now, which are not asked (see `Controller.opening`).
    static func list(apps: [AppRef], changed: Set<pid_t>, all: Bool, waiting: Set<pid_t> = []) -> Listing {
        var out = [AXWin]()
        let (onscreen, frames) = Windows.onscreen()
        let now = CACurrentMediaTime()
        for app in apps {
            let pid = app.pid
            let shown = onscreen[pid] ?? []
            if waiting.contains(pid) { out += lastListed[pid] ?? []; continue }
            if !changed.contains(pid), let last = lastListed[pid], listedOnscreen[pid] == shown,
               !(all && !(shown.isEmpty && last.isEmpty)),
               now - (listedAt[pid] ?? 0) < (shown.isEmpty && last.isEmpty ? 10 : 3) {
                out += last
                continue
            }
            let t0 = CACurrentMediaTime()
            defer {
                let dt = CACurrentMediaTime() - t0
                Profile.listed(app.bundleID, dt)
                if dt > 0.5 { Log.write("slow: listing \(app.bundleID) took \(String(format: "%.1f", dt)) s (listing thread)") }
            }
            if isStalled(pid) { out += lastListed[pid] ?? []; continue }
            let ax = AXUIElementCreateApplication(pid)
            enableAccessibility(ax, pid: pid)
            var mine = [AXWin]()
            if let wins: [AXUIElement] = attr(ax, kAXWindowsAttribute) {
                for w in wins {
                    if let win = classify(w, pid: pid, bundleID: app.bundleID) { mine.append(win) }
                }
            }
            // A timeout part way through leaves an incomplete list: keep the last complete one instead.
            if isStalled(pid) { out += lastListed[pid] ?? []; continue }
            lastListed[pid] = mine
            listedOnscreen[pid] = shown
            listedAt[pid] = now
            out += mine
        }
        let living = Set(apps.map { $0.pid })
        for pid in Array(lastListed.keys) where !living.contains(pid) {
            lastListed[pid] = nil
            listedOnscreen[pid] = nil
            listedAt[pid] = nil
        }
        return Listing(windows: out, frames: frames)
    }

    /// Bundle ids whose native fullscreen is kept; nil keeps all of them (`exitFullscreen` off). Set from the config.
    static var fullscreenExempt: Set<String>? = nil

    /// The managed-window test for one element: a standard, non-minimized, non-fullscreen window with a window id.
    private static func classify(_ w: AXUIElement, pid: pid_t, bundleID: String) -> AXWin? {
        let role: String? = attr(w, kAXRoleAttribute)
        let subrole: String? = attr(w, kAXSubroleAttribute)
        guard role == kAXWindowRole as String, subrole == "AXStandardWindow" else { return nil }
        if let min: Bool = attr(w, kAXMinimizedAttribute), min { return nil }
        if let fs: Bool = attr(w, "AXFullScreen"), fs {
            // Native macOS fullscreen: leave alone, or (exitFullscreen) take the window out of it; the next listing
            // finds an ordinary window and tiles it.
            if let exempt = fullscreenExempt, !exempt.contains(bundleID) {
                if set(w, "AXFullScreen", kCFBooleanFalse) == .success { Log.write("fullscreen left: \(bundleID)") }
            }
            return nil
        }
        var wid = CGWindowID(0)
        guard call(w, { _AXUIElementGetWindow(w, &wid) }) == .success, wid != 0 else { return nil }
        var settable = DarwinBoolean(false)
        // No answer says nothing about the window: taken for "cannot be resized" it would float for good.
        guard call(w, { AXUIElementIsAttributeSettable(w, kAXSizeAttribute as CFString, &settable) }) != .cannotComplete else { return nil }
        // Transient popups and system alerts claim to be standard windows but have no window
        // buttons and cannot be resized: leave them completely alone (never tile, park or move).
        if !settable.boolValue, (attr(w, kAXCloseButtonAttribute) as AXUIElement?) == nil,
           (attr(w, kAXMinimizeButtonAttribute) as AXUIElement?) == nil { return nil }
        return AXWin(id: wid, element: w, pid: pid, bundleID: bundleID, resizable: settable.boolValue)
    }

    /// Neither a close nor a minimize button: a panel shown as a window of its own (two round trips). An app too busy
    /// to answer has not said so.
    static func hasNoWindowButtons(_ el: AXUIElement) -> Bool {
        for name in [kAXCloseButtonAttribute, kAXMinimizeButtonAttribute] {
            var ref: CFTypeRef?
            let err = call(el) { AXUIElementCopyAttributeValue(el, name as CFString, &ref) }
            if err == .cannotComplete || (err == .success && ref != nil) { return false }
        }
        return true
    }

    // MARK: Windows being opened

    /// Longest wait for one answer from an app that is opening a window. Measured with Terminal: it does not answer
    /// for about 200 ms after the creation notification, until just before it draws the window. Too short to count
    /// as a stall (`call`), so asking every few milliseconds does not make it leave the app alone.
    private static let openingTimeout: Float = 0.02

    private static func opening<T>(_ el: AXUIElement, _ work: () -> T) -> T {
        AXUIElementSetMessagingTimeout(el, openingTimeout)
        defer { AXUIElementSetMessagingTimeout(el, 0) }   // 0: back to the default of `setDefaultTimeout`
        return work()
    }

    /// False while the element's app is too busy to answer.
    static func answers(_ el: AXUIElement) -> Bool {
        return opening(el) {
            var ref: CFTypeRef?
            return call(el) { AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &ref) } != .cannotComplete
        }
    }

    /// `standardWindow` under the short timeout.
    static func openedWindow(_ el: AXUIElement, ignoring ignored: [String]) -> AXWin? {
        return opening(el) { standardWindow(el, ignoring: ignored) }
    }

    /// The managed windows among `ids` of an app that is opening one; nil while it is too busy to answer.
    static func openedWindows(_ ids: Set<WindowID>, pid: pid_t, bundleID: String) -> [AXWin]? {
        let ax = AXUIElementCreateApplication(pid)
        enableAccessibility(ax, pid: pid)
        guard let wins: [AXUIElement] = opening(ax, { attr(ax, kAXWindowsAttribute) }) else { return nil }
        return wins.compactMap { w -> AXWin? in
            opening(w) {
                var wid = CGWindowID(0)
                guard call(w, { _AXUIElementGetWindow(w, &wid) }) == .success, ids.contains(wid) else { return nil }
                return classify(w, pid: pid, bundleID: bundleID)
            }
        }
    }

    /// Give a window its frame while its app is too busy to answer. The requests time out here but still reach the app,
    /// which carries them out when it gets to them, about when it draws the window (measured with Terminal: at its
    /// tile within 50 ms of the first frame, during macOS's opening animation, against 600 ms when waiting for an answer).
    static func sendFrame(_ el: AXUIElement, _ r: CGRect) {
        opening(el) { setFrame(el, r) }
    }

    /// Press the menu item on ⌘N (File > New Window in Chrome, Safari, Finder, ...) without activating the app. Activating
    /// it first made macOS switch to the desktop of its windows, and a ⌘N key event sent to an inactive Chrome does
    /// nothing (measured). False when the app has no such item.
    static func pressNewWindow(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        enableAccessibility(app, pid: pid)
        guard let bar: AXUIElement = attr(app, kAXMenuBarAttribute),
              let tops: [AXUIElement] = attr(bar, kAXChildrenAttribute) else { return false }
        for top in tops.dropFirst().prefix(3) {   // past the Apple menu: the app's, File and the next one
            guard let menus: [AXUIElement] = attr(top, kAXChildrenAttribute), let menu = menus.first,
                  let items: [AXUIElement] = attr(menu, kAXChildrenAttribute) else { continue }
            for item in items {
                let key: String? = attr(item, kAXMenuItemCmdCharAttribute)
                let mods: Int? = attr(item, kAXMenuItemCmdModifiersAttribute)   // 0: ⌘ alone
                if key == "N", mods == 0 {
                    return call(item) { AXUIElementPerformAction(item, kAXPressAction as CFString) } == .success
                }
            }
        }
        return false
    }

    /// A window element straight from an Accessibility notification, if it is one calmtile manages (regular app,
    /// not ignored, standard window).
    static func standardWindow(_ el: AXUIElement, ignoring ignored: [String]) -> AXWin? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(el, &pid) == .success, let app = NSRunningApplication(processIdentifier: pid),
              app.activationPolicy == .regular, !ignored.contains(app.bundleIdentifier ?? "") else { return nil }
        return classify(el, pid: pid, bundleID: app.bundleIdentifier ?? "?")
    }

    /// Why an element is or is not a managed window, for the debug log: role, subrole, flags, never the title.
    static func describe(_ w: AXUIElement) -> String {
        var pid: pid_t = 0
        AXUIElementGetPid(w, &pid)
        let role: String = attr(w, kAXRoleAttribute) ?? "?"
        let sub: String = attr(w, kAXSubroleAttribute) ?? "-"
        let min: Bool = attr(w, kAXMinimizedAttribute) ?? false
        var wid = CGWindowID(0)
        let widErr = call(w) { _AXUIElementGetWindow(w, &wid) }
        return "\(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?") role=\(role) subrole=\(sub) min=\(min) wid=\(wid) err=\(widErr.rawValue) stalled=\(isStalled(pid))"
    }

    /// One line per window of every regular app: role, subrole and capabilities, never the title.
    /// Run through `open -a calmtile --stdout <file> --args --dump-windows` (it needs the Accessibility grant).
    static func dump() -> String {
        var lines = [String]()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited && !app.isTerminated {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(ax, 0.5)
            enableAccessibility(ax, pid: app.processIdentifier)
            guard let wins: [AXUIElement] = attr(ax, kAXWindowsAttribute), !wins.isEmpty else {
                var ref: CFTypeRef?
                let err = AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &ref)
                if app.activationPolicy == .regular { lines.append("\(app.bundleIdentifier ?? "?") no windows (AX error \(err.rawValue))") }
                continue
            }
            for w in wins {
                let fullscreen: Bool = attr(w, "AXFullScreen") ?? false
                if fullscreen { lines.append("\(app.bundleIdentifier ?? "?") fullscreen window") }
                let role: String = attr(w, kAXRoleAttribute) ?? "?"
                let sub: String = attr(w, kAXSubroleAttribute) ?? "-"
                var settable = DarwinBoolean(false)
                _ = AXUIElementIsAttributeSettable(w, kAXSizeAttribute as CFString, &settable)
                let modal: Bool = attr(w, "AXModal") ?? false
                let min: Bool = attr(w, kAXMinimizedAttribute) ?? false
                let hasClose = (attr(w, kAXCloseButtonAttribute) as AXUIElement?) != nil
                let hasMin = (attr(w, kAXMinimizeButtonAttribute) as AXUIElement?) != nil
                let hasFull = (attr(w, kAXFullScreenButtonAttribute) as AXUIElement?) != nil
                let f = frame(of: w)
                lines.append("\(app.bundleIdentifier ?? "?") role=\(role) subrole=\(sub) resizable=\(settable.boolValue) modal=\(modal) min=\(min) close=\(hasClose) minimize=\(hasMin) full=\(hasFull) size=\(f.map { "\(Int($0.width))x\(Int($0.height))" } ?? "?") at=\(f.map { "\(Int($0.minX)),\(Int($0.minY))" } ?? "?")")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func title(of el: AXUIElement) -> String? {
        let t: String? = attr(el, kAXTitleAttribute)
        return t
    }

    /// True when the app says the element no longer exists (the window was closed). One round trip; an app that
    /// does not answer in time does not count as having closed it.
    static func isGone(_ el: AXUIElement) -> Bool {
        var ref: CFTypeRef?
        return call(el, { AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &ref) }) == .invalidUIElement
    }

    static func frame(of el: AXUIElement) -> CGRect? {
        guard let p: AXValue = attr(el, kAXPositionAttribute), let s: AXValue = attr(el, kAXSizeAttribute) else { return nil }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p, .cgPoint, &pos), AXValueGetValue(s, .cgSize, &size) else { return nil }
        return CGRect(origin: pos, size: size)
    }

    /// True when two frames agree within a few pixels (apps round and clamp).
    static func framesMatch(_ a: CGRect, _ b: CGRect, within d: CGFloat = 3) -> Bool {
        return abs(a.minX - b.minX) <= d && abs(a.minY - b.minY) <= d
            && abs(a.width - b.width) <= d && abs(a.height - b.height) <= d
    }

    /// True when a window sits at the tile's corner and is off in size by less than one grid cell, which is what
    /// snapping to a grid does: up to 8 px larger (the overshoot `trimOvershoot` takes back), or up to one large cell
    /// (32 px, as `Engine.noteFit`) smaller. A Terminal row is 19 px: in the 874 px tile below the bar it took 881 and,
    /// trimmed, 862, and with the old 8 px limit it was placed again on every tick (881, 862, 881, ...), six times
    /// and again after each desktop switch, the text jumping up and down as if scrolled (measured 11 Nov 2026).
    /// A snapped window does not move by itself, so a different position still has to be placed.
    static func snapped(_ a: CGRect, into want: CGRect) -> Bool {
        let dw = want.width - a.width, dh = want.height - a.height
        return abs(a.minX - want.minX) <= 1 && abs(a.minY - want.minY) <= 1
            && dw >= -8 && dw <= 32 && dh >= -8 && dh <= 32
    }

    static func setFrame(_ el: AXUIElement, _ r: CGRect) {
        var pos = r.origin
        var size = r.size
        // size, position, size: apps clamp the size to the screen they are currently on.
        var codes = [AXError]()
        if let sv = AXValueCreate(.cgSize, &size) { codes.append(set(el, kAXSizeAttribute, sv)) }
        if let pv = AXValueCreate(.cgPoint, &pos) { codes.append(set(el, kAXPositionAttribute, pv)) }
        if let sv = AXValueCreate(.cgSize, &size) { codes.append(set(el, kAXSizeAttribute, sv)) }
        if Log.debug { Log.write("  set -> \(codes.map { $0.rawValue }) now=\(frame(of: el).map { "\($0)" } ?? "?")") }
    }

    /// Apps that snap their size to a grid (Terminal: character cells) come out a few pixels larger than asked
    /// and overlap the neighbouring tile. Ask once more for a size smaller by the overshoot, so the snapped result
    /// stays inside the tile. Larger differences are a minimum size, which the engine handles.
    static func trimOvershoot(_ el: AXUIElement, to want: CGRect) {
        guard let got = frame(of: el) else { return }
        let dw = got.width - want.width, dh = got.height - want.height
        // At the bottom or right edge of the screen the overshoot is left alone: it only reaches below the screen,
        // where nobody sees it, and trimming it took the window a whole row (12 px) short of the edge (Terminal in
        // the 874 px tile: 881 asked 874, 862 after the trim, a strip of backdrop along the bottom).
        let edges = Screens.physicalEdges()
        let trimW = dw > 0 && dw <= 8 && want.maxX < edges.right - 1
        let trimH = dh > 0 && dh <= 8 && want.maxY < edges.bottom - 1
        guard trimW || trimH else { return }
        var size = CGSize(width: trimW ? want.width - dw : want.width, height: trimH ? want.height - dh : want.height)
        guard let sv = AXValueCreate(.cgSize, &size) else { return }
        set(el, kAXSizeAttribute, sv)
        if Log.debug { Log.write("  trimmed overshoot \(Int(dw))x\(Int(dh)) -> now=\(frame(of: el).map { "\($0)" } ?? "?")") }
    }

    static func setPosition(_ el: AXUIElement, _ p: CGPoint) {
        var pos = p
        if let pv = AXValueCreate(.cgPoint, &pos) {
            let e = set(el, kAXPositionAttribute, pv)
            if Log.debug { Log.write("  setPosition \(p) -> err=\(e.rawValue)") }
        }
    }

    static func setSize(_ el: AXUIElement, _ s: CGSize) {
        var size = s
        if let sv = AXValueCreate(.cgSize, &size) { set(el, kAXSizeAttribute, sv) }
    }

    /// Mission Control (also App Exposé, Launchpad) puts full-screen Dock windows above everything. One such
    /// window is always there; two or more mean an overview is open (measured on macOS 26: 1 idle, 3 open).
    static func overviewOpen() -> Bool {
        Profile.ws()
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID),
              let list = (raw as NSArray) as? [[String: Any]] else { return false }
        var n = 0
        for w in list where (w["kCGWindowOwnerName"] as? String) == "Dock" && ((w["kCGWindowLayer"] as? Int) ?? 0) > 0 {
            if let b = w["kCGWindowBounds"] as? [String: Any], let r = CGRect(dictionaryRepresentation: b as CFDictionary),
               r.width >= 800, r.height >= 500 { n += 1 }
        }
        return n >= 2
    }

    /// The app in front has laid a window over the whole main display, menu bar included (`BarVisibility`). Only the
    /// app in front: others keep clear windows of that size up there for good (dimmers, drawing tools).
    static func menuBarCovered() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, let main = NSScreen.screens.first else { return false }
        Profile.ws()
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID),
              let list = (raw as NSArray) as? [[String: Any]] else { return false }
        let screen = CGRect(origin: .zero, size: main.frame.size)   // both count from the top left of the main display
        return list.contains { w in
            guard (w["kCGWindowOwnerPID"] as? Int) == Int(front), let level = w["kCGWindowLayer"] as? Int,
                  let b = w["kCGWindowBounds"] as? [String: Any], let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return false }
            return BarVisibility.menuBarCovered(by: r, level: level, screen: screen, menuBarLevel: Int(CGWindowLevelForKey(.mainMenuWindow)))
        }
    }

    /// Topmost normal window under `p` (Accessibility coordinates), front to back.
    static func windowID(at p: CGPoint) -> WindowID? {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID),
              let list = (raw as NSArray) as? [[String: Any]] else { return nil }
        for w in list {
            guard (w["kCGWindowLayer"] as? Int) == 0,
                  let num = w["kCGWindowNumber"] as? Int,
                  let b = w["kCGWindowBounds"] as? [String: Any],
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.contains(p) else { continue }
            return WindowID(num)
        }
        return nil
    }

    /// Park a window at the bottom-right corner of its monitor so only one pixel stays on screen.
    static func hide(_ el: AXUIElement, on monitor: Monitor) {
        var pos = CGPoint(x: monitor.frame.maxX - 1, y: monitor.frame.maxY - 1)
        if let pv = AXValueCreate(.cgPoint, &pos) { set(el, kAXPositionAttribute, pv) }
    }

    static func focus(_ w: AXWin) {
        _ = call(w.element) { AXUIElementPerformAction(w.element, kAXRaiseAction as CFString) }
        set(w.element, kAXMainAttribute, kCFBooleanTrue)
        set(w.element, kAXFocusedAttribute, kCFBooleanTrue)
        // No `.activateIgnoringOtherApps`: deprecated since macOS 14, where it has no effect, so the call is the same.
        NSRunningApplication(processIdentifier: w.pid)?.activate(options: [])
    }

    /// The frontmost app's focused window when it is in macOS's own full screen: what a full-screen app's Space
    /// shows. Its element still answers from another Space, where the window list no longer names it.
    static func focusedFullscreenWindow() -> AXWin? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        guard let w: AXUIElement = attr(ax, kAXFocusedWindowAttribute), let fs: Bool = attr(w, "AXFullScreen"), fs else { return nil }
        var wid = CGWindowID(0)
        guard call(w, { _AXUIElementGetWindow(w, &wid) }) == .success, wid != 0 else { return nil }
        return AXWin(id: wid, element: w, pid: app.processIdentifier, bundleID: app.bundleIdentifier ?? "?", resizable: false)
    }

    static func close(_ w: AXWin) {
        guard let btn: AXUIElement = attr(w.element, kAXCloseButtonAttribute) else { return }
        _ = call(btn) { AXUIElementPerformAction(btn, kAXPressAction as CFString) }
    }

    /// The window that currently has keyboard focus, if any.
    static func focusedWindowID() -> (id: WindowID, bundleID: String)? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return focusedWindowID(of: AppRef(pid: app.processIdentifier, bundleID: app.bundleIdentifier ?? "?"))
    }

    /// The focused window of `app` (any thread).
    static func focusedWindowID(of app: AppRef) -> (id: WindowID, bundleID: String)? {
        let ax = AXUIElementCreateApplication(app.pid)
        guard let w: AXUIElement = attr(ax, kAXFocusedWindowAttribute) else { return nil }
        var wid = CGWindowID(0)
        guard call(w, { _AXUIElementGetWindow(w, &wid) }) == .success, wid != 0 else { return nil }
        return (wid, app.bundleID)
    }
}
