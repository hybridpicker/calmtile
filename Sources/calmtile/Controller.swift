import AppKit
import Carbon
import CalmCore

final class Controller {
    private var config: Config
    private let engine: Engine
    private let hotkeys = HotkeyTap()
    private let secureKeys = SecureInputHotkeys()
    /// When a launcher key was last acted on: the tap and `secureKeys` can both deliver the same press.
    private var lastLauncherKey: CFTimeInterval = 0
    private let border = BorderOverlay()
    private let backdrop = BackdropOverlay()
    private let cornerMasks = CornerMasks()
    private let bar = TopBar()
    private let stackTabs = StackTabs()
    private let menuBarStrip = MenuBarStrip()
    private let statusBlock = StatusBlock()
    private let systemStats = SystemStats()
    private let launcher = Launcher()
    private var theme = Theme.all[0]
    private var known = [WindowID: AXWin]()
    private var applied = [WindowID: Placement]()
    private var retries = [WindowID: Int]()
    /// Where a window actually ended up after we placed it (apps clamp or snap to character cells).
    private var settled = [WindowID: CGRect]()
    private var observers = [pid_t: AXObserver]()
    private var tickQueued = false
    private var overview = false
    private var overviewTimer: Timer?
    private var drag: Drag?
    /// A tiled window the user is dragging by its title bar (not with the mouse modifier).
    private var nativeDrag: WindowID?
    /// A tiled window the user is resizing by its own edge, and where it was before.
    private var nativeResize: (id: WindowID, from: CGRect)?
    /// What each app's windows insisted on so far (`Memory.minimums`).
    private var minimums = Memory.minimums()
    private var savedLayout = SavedLayout()
    /// Set when the scratchpad was toggled while empty: the next window of `scratchpadApp` is captured.
    private var pendingScratch: Date?
    /// Mission Control is being driven to create a desktop: ticks and further workspace keys wait.
    private var creatingDesktop = false
    /// Mission Control is being driven to remove an empty desktop: ticks wait, and a workspace key pressed
    /// meanwhile runs once it is done.
    private var removingDesktop = false
    private var pendingWorkspace: Int?
    /// Secure Keyboard Entry is on somewhere: no hotkey can arrive (shown in the menu bar, logged once).
    private var secureInput = false
    /// Window the outline is showing for; with `borderFlash` it hides itself after that time.
    private var borderShownFor: WindowID?
    private var borderTimer: Timer?
    /// When the current desktop last changed (desktops mode): the Accessibility window list lags behind for a moment.
    private var switchedAt = Date.distantPast
    /// Which workspace each full-screen app Space belongs to, and which workspaces last showed theirs (desktops mode).
    private var fullscreenSpaces = FullscreenSpaces()
    /// The window in full screen on each of those Spaces, noted while the user is there. Focusing it is the way
    /// back in one slide, as `⌘Tab` does it; the Dock's arrow shortcut slides over every Space in between.
    private var fullscreenWindows = [UInt64: AXWin]()
    /// Counts the workspace keys: a check that was waiting for an earlier switch to arrive gives up.
    private var switchSerial = 0
    /// Desktop a window was last reported on by the window server; a window is re-homed only when two ticks agree
    /// and no desktop transition is being drawn, since the report wobbles while the Dock animates a switch.
    private var reportedDesktop = [WindowID: Int]()
    /// The window server's frames of the windows on screen, read once at the start of this tick; empty outside a
    /// tick. A window calmtile moves during the tick is dropped from it, so later reads ask the app again.
    private var serverFrames = [WindowID: CGRect]()
    private var checkedServerFrame = Set<WindowID>()
    /// Where each window was when it appeared, before it was tiled: where it goes back to if it has to float after all.
    private var appearedAt = [WindowID: CGRect]()

    /// Where a window is now. Within a tick from the window server's snapshot (no round trip to the app: two
    /// Accessibility reads per window and tick before, for every tiled window, the outline and floating ones),
    /// otherwise, or for a window not on screen, from the app.
    private func currentFrame(_ id: WindowID, _ w: AXWin) -> CGRect? {
        guard let f = serverFrames[id] else { return Windows.frame(of: w.element) }
        // Debug: the two views are expected to agree; say so once per window when they do not.
        if Log.debug, checkedServerFrame.insert(id).inserted, let ax = Windows.frame(of: w.element), !Windows.framesMatch(ax, f, within: 1) {
            Log.write("frame of \(w.bundleID) window \(id): window server \(f) but Accessibility \(ax)")
        }
        return f
    }

    /// Parked mode: when a still-drawn window first went missing from the Accessibility list.
    private var missingSince = [WindowID: Date]()
    /// Apps that sent an Accessibility notification since the last listing: asked for their windows again.
    private var changedApps = Set<pid_t>()
    /// Until then every app is asked on every tick (the Accessibility view catches up with a desktop switch).
    private var listAllUntil = Date.distantPast

    private struct Drag {
        let id: WindowID
        let resize: Bool
        let floating: Bool
        let startCursor: CGPoint
        let startFrame: CGRect
        var lastCursor: CGPoint
        var lastApplied: CFTimeInterval = 0
    }
    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var paused = false
    /// Menu toggle for this run; starts from `spotlightAppsOnly` and follows it on reload.
    private var spotlightOn = false
    private var monitorsDirty = true
    /// A display is mirrored (`Screens.mirrored`); read again a moment after the displays change.
    private var mirrored = false
    private var mirrorCheck: DispatchWorkItem?
    /// The bar is up: `bar`, unless the screen is mirrored and `hideBarWhenMirrored` takes it away.
    private var barShown: Bool {
        return BarVisibility.shown(enabled: config.bar, hideWhenMirrored: config.hideBarWhenMirrored, mirrored: mirrored)
    }
    /// The menu bar strip and the status block, which also go while mirrored.
    private var menuBarExtrasShown: Bool {
        return BarVisibility.menuBarExtrasShown(hideWhenMirrored: config.hideBarWhenMirrored, mirrored: mirrored)
    }
    private var lastWindowCount = -1
    private var windowCountLogged = Date.distantPast
    private var lastTrusted: Bool?
    private let myPid = ProcessInfo.processInfo.processIdentifier

    /// Problems found in the config file at launch, shown once the app runs (an alert needs the run loop).
    private var startProblems = [String]()

    init() {
        let (cfg, problems) = Config.load()
        config = cfg
        startProblems = problems
        spotlightOn = cfg.spotlightAppsOnly
        let mirroredNow = Screens.mirrored()
        mirrored = mirroredNow
        let barNow = BarVisibility.shown(enabled: cfg.bar, hideWhenMirrored: cfg.hideBarWhenMirrored, mirrored: mirroredNow)
        engine = Engine(monitors: Screens.monitors(barHeight: barNow ? cfg.barHeight : 0))
        applyConfig()
    }

    // MARK: - Lifecycle

    func start() {
        Windows.setDefaultTimeout()
        Log.write("start: trusted=\(Windows.isTrusted(prompt: false)) monitors=\(engine.monitors.count)")
        if !Windows.isTrusted(prompt: true) {
            notify("Allow calmtile under System Settings > Privacy & Security > Accessibility, then start it again.")
        }
        setUpMenu()
        updateSpotlight()
        updateGestures()
        updateMenuBarHiding()
        installTerminationHandlers()
        launcher.provider = { [weak self] appsOnly in self?.launcherItems(appsOnly: appsOnly) ?? [] }
        Apps.refresh()   // warm the application list before the first ⌘Space
        launcher.onClose = { [weak self] in self?.focusEngineChoice() }
        stackTabs.onSelect = { [weak self] id in self?.menuSelect(id) }
        bar.onWorkspace = { [weak self] n in self?.goTo(n) }
        hotkeys.handler = { [weak self] action, late in self?.handle(action, late: late) ?? false }
        secureKeys.handler = { [weak self] action in _ = self?.handle(action) }
        hotkeys.mouseHandler = { [weak self] type, p, flags in self?.handleMouse(type, p, flags) ?? false }
        hotkeys.onClick = { [weak self] in
            self?.lastAction = CACurrentMediaTime()
            self?.wake()
        }
        let tapOK = hotkeys.start()
        Log.write("key tap installed=\(tapOK) bindings=\(hotkeys.table.count)")
        if !tapOK {
            notify("Could not install the global key tap - is Accessibility (and Input Monitoring) allowed?")
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.monitorsDirty = true
            self?.scheduleMirrorCheck()
        }
        // A desktop switch (ours, a swipe, Mission Control): the outline belongs to the desktop just left, so it goes
        // at once instead of lingering until the next tick; the newly focused window flashes afterwards.
        // A starting app draws its first window long before the next look at it would find it.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            guard let self = self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != self.myPid, !self.config.ignoreApps.contains(app.bundleIdentifier ?? "") else { return }
            self.expectWindow(of: app.processIdentifier, for: 10)
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.hideBorder()
            self?.updateBar()   // a full-screen app's Space: the bar goes at once
            self?.updateStatusBlock()
            self?.listAllUntil = Date().addingTimeInterval(1.5)
            self?.requestTick()
        }
        // Mission Control opens within a fraction of a second: poll for it faster than the main tick.
        let ot = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in self?.checkOverview() }
        RunLoop.main.add(ot, forMode: .common)
        overviewTimer = ot
        setTickInterval(Controller.activeInterval)
        savedLayout = Memory.layout()
        engine.restore(savedLayout)
        if !savedLayout.windows.isEmpty { Log.write("restoring the arrangement of \(savedLayout.windows.count) windows") }
        tick()
        // After the first tick, so the windows are tiled while the alert waits for a click.
        let problems = startProblems
        startProblems = []
        DispatchQueue.main.async { [weak self] in self?.reportConfigProblems(problems) }
    }

    // MARK: - Tick rate

    static let activeInterval: TimeInterval = 0.25
    static let quietInterval: TimeInterval = 1.0
    /// Full ticks in a row in which nothing changed; after `quietAfter` of them the timer slows to `quietInterval`.
    private var quietTicks = 0
    private static let quietAfter = 20
    /// Something was placed, re-homed or refocused during the current tick.
    private var tickChanged = false
    private var lastTickAt: CFTimeInterval = 0

    private func setTickInterval(_ interval: TimeInterval) {
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Back to the fast rate: a notification, a hotkey or a click may be the start of something (a title-bar drag
    /// is only noticed by the tick, so a click must bring the fast rate back before the drag gets far).
    private func wake() {
        quietTicks = 0
        setTickInterval(Controller.activeInterval)
    }

    private func applyConfig() {
        engine.gap = config.gap
        engine.outerGap = config.outerGap
        engine.minTile = CGSize(width: config.minTileWidth, height: config.minTileHeight)
        engine.stackWhenFull = config.stackWhenFull
        let n = config.mainWorkspaces
        engine.preferredMonitor = config.useSpaces ? { _ in 0 } : { $0 <= n ? 0 : 1 }
        engine.allowOverflow = !config.useSpaces
        Windows.fullscreenExempt = config.exitFullscreen ? Set(config.fullscreenApps) : nil
        hotkeys.table = config.table()
        updateLauncherKeys()
        hotkeys.mouseModifier = parseMods(config.mouseModifier)
        border.width = config.borderWidth
        border.inside = config.gap < config.borderWidth
        border.radius = config.borderRadius
        statusBlock.systemItems = config.systemStatus
        statusBlock.quiet = config.menuBarStatusQuiet
        statusBlock.onClick = { [weak self] part, corner in self?.openStatusMenu(part, at: corner) }
        systemStats.onChange = { [weak self] in self?.statusBlock.system = $0 }
        systemStats.setRunning(!config.systemStatus.isEmpty)
        applyTheme()
    }

    private func reload() {
        let (cfg, problems) = Config.load()
        config = cfg
        applyConfig()
        spotlightOn = config.spotlightAppsOnly
        updateSpotlight()
        updateGestures()
        updateMenuBarHiding()
        monitorsDirty = true
        applied = [:]
        reportConfigProblems(problems)
    }

    /// Before, problems found at launch were dropped: a broken config only showed up on Reload.
    private func reportConfigProblems(_ problems: [String]) {
        guard !problems.isEmpty else { return }
        for p in problems { Log.write("config: \(p)") }
        notify("~/.config/calmtile/config.json:\n" + problems.joined(separator: "\n"))
    }

    // MARK: - Accessibility notifications

    /// React to new windows, closed windows and focus changes immediately instead of waiting for
    /// the next timer tick (a new window would otherwise sit at the app's own position for a moment).
    private func observeApps() {
        var live = Set<pid_t>()
        for app in Windows.regularApps() where app.processIdentifier != myPid {
            live.insert(app.processIdentifier)
            if opening[app.processIdentifier] == nil { observe(pid: app.processIdentifier) }
        }
        for pid in Array(observers.keys) where !live.contains(pid) {
            if let o = observers[pid] { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes) }
            observers[pid] = nil
            unregistered[pid] = nil
        }
    }

    /// Notifications an app has not accepted yet because it did not answer in time (it was still starting up):
    /// tried again on later ticks instead of waiting up to a second for each one. Each try that fails doubles the
    /// wait before the next one, up to a minute. Measured after a restart at load average 50, with Photoshop,
    /// Acrobat and Excel not answering: registering took 70 ms of main thread per tick for two minutes (idle p95
    /// 255 ms against a target of 20). The stall back-off alone does not bound this, since any call an app answers
    /// in time ends it. Without the notifications an app's windows are still found by the tick.
    private var unregistered = [pid_t: (notes: [String], tries: Int, next: CFTimeInterval)]()
    private static let notifications = [kAXWindowCreatedNotification, kAXUIElementDestroyedNotification,
                                        kAXFocusedWindowChangedNotification] as [String]

    private func observe(pid: pid_t) {
        if let obs = observers[pid] {
            guard let left = unregistered[pid], CACurrentMediaTime() >= left.next, !Windows.isStalled(pid) else { return }
            register(left.notes, on: obs, pid: pid, tries: left.tries)
            return
        }
        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon = refcon else { return }
            let me = Unmanaged<Controller>.fromOpaque(refcon).takeUnretainedValue()
            if Profile.on {
                var pid: pid_t = 0
                AXUIElementGetPid(element, &pid)
                Profile.note((notification as String).replacingOccurrences(of: "AX", with: ""),
                             NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?")
            }
            var pid: pid_t = 0
            if AXUIElementGetPid(element, &pid) == .success {
                me.changedApps.insert(pid)
                Windows.alive(pid)
            }
            if notification as String == kAXWindowCreatedNotification { me.windowCreated(element) }
            if notification as String == kAXUIElementDestroyedNotification { me.elementDestroyed(element) }
            me.requestTick()
        }
        var created: AXObserver?
        guard AXObserverCreate(pid, callback, &created) == .success, let obs = created else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .commonModes)
        observers[pid] = obs
        register(Controller.notifications, on: obs, pid: pid)
    }

    private func register(_ notes: [String], on obs: AXObserver, pid: pid_t, tries: Int = 0) {
        let app = AXUIElementCreateApplication(pid)
        let me = Unmanaged.passUnretained(self).toOpaque()
        let left = timed("observing \(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? String(pid))") {
            notes.filter { Windows.addNotification(obs, app, $0, me) == .cannotComplete }
        }
        if left.isEmpty { unregistered[pid] = nil; return }
        let wait = min(60.0, pow(2.0, Double(tries)))
        unregistered[pid] = (left, tries + 1, CACurrentMediaTime() + wait)
        if Log.debug {
            Log.write("notifications not accepted by \(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? String(pid)) (\(left.count) left), next try in \(Int(wait)) s")
        }
    }

    /// Hand a new window to the engine: floating (rules, a panel, or it cannot be resized), tiled at its own size
    /// (cannot be resized, app in `tileFixedApps`), or tiled.
    @discardableResult
    private func appear(_ w: AXWin, on desktop: Int?) -> Bool {
        // A window of the same app that is already closed still has its tile until the next listing. A new window
        // (Terminal replacing the one just closed) was then split off as a third tile, half as high, for a tenth of a
        // second, and jumped back when the old one was dropped (measured: 720 x 450 beside the other window).
        for (id, old) in known where id != w.id && old.pid == w.pid && Windows.isGone(old.element) {
            forget(id)
        }
        let fixed = !w.resizable && config.tileFixedApps.contains(w.bundleID)
        // A resizable standard window without close and minimize buttons is a panel in a window of its own, such as
        // the open panel TextEdit shows at launch (880 x 448, no buttons, measured): tiled, its minimum width pushed
        // the neighbour down to 176 px. It floats. Checked once per window, not on every listing.
        let panel = w.resizable && Windows.hasNoWindowButtons(w.element)
        let float = (!w.resizable && !fixed) || panel || config.floatApps.contains(w.bundleID) || titleFloats(w)
        let frame = currentFrame(w.id, w)
        appearedAt[w.id] = frame
        engine.windowAppeared(w.id, floating: float, frame: float ? frame : nil, workspace: desktop,
                              fixedSize: fixed && !float ? frame?.size : nil, minSize: minimums.guess(w.bundleID, opened: frame?.size))
        if let t = pendingScratch {
            if Date().timeIntervalSince(t) > 5 {
                pendingScratch = nil
            } else if NSRunningApplication(processIdentifier: w.pid)?.localizedName == config.scratchpadApp {
                engine.moveToScratchpad(w.id, show: true)
                pendingScratch = nil
            }
        }
        return float
    }

    /// A window was just created: tile it now, while it is still appearing, instead of on the next tick (a few
    /// hundred milliseconds later, when it had already been drawn at the app's own size and visibly jumped).
    /// The tick afterwards finds it known and only confirms the placement.
    private func windowCreated(_ element: AXUIElement) {
        guard !paused, !overview, !creatingDesktop else { return }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard Windows.answers(element) else { windowCreatedBusy(element, pid: pid); return }
        guard let w = Windows.openedWindow(element, ignoring: config.ignoreApps) else {
            if Log.debug { Log.write("created element not managed (yet): \(Windows.describe(element))") }
            return
        }
        guard known[w.id] == nil else { return }
        arrived(w)
    }

    /// The app that just created a window cannot say yet what it is (Terminal, measured). When the window was asked
    /// for by a key it is the window asked for: it gets its tile now, unseen, and is taken over once the app answers.
    /// Any other window is left alone until then, as it may be a dialog.
    private func windowCreatedBusy(_ element: AXUIElement, pid: pid_t) {
        guard var o = opening[pid] else { expectWindow(of: pid, for: 1); return }
        guard o.asked, !o.placed, pendingScratch == nil,
              let app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
              !config.floatApps.contains(app), let tile = engine.nextTile(minSize: minimums.guess(app)) else { return }
        o.placed = true
        opening[pid] = o
        Windows.sendFrame(element, tile)
        if Log.debug { Log.write("created window of \(app), which does not answer yet: sent its tile \(tile)") }
    }

    /// A new window, known now: into the engine, onto its tile, and focused when it was asked for by a key.
    private func arrived(_ w: AXWin) {
        let desktop: Int? = config.useSpaces ? (Spaces.number(ofWindow: w.id) ?? engine.currentWorkspace) : nil
        let float = appear(w, on: desktop)
        known[w.id] = w
        if Log.debug { Log.write("created win \(w.id) \(w.bundleID) float=\(float): placed at once") }
        applyPlan()
        if opening.removeValue(forKey: w.pid)?.asked == true {
            lastAction = CACurrentMediaTime()
            focusEngineChoice()
        }
        updateBorder()
    }

    // MARK: - Windows being opened

    /// An app about to show a window: it was asked to by a key (`asked`), it just launched, or it created one but does
    /// not answer yet. An app answers late around that moment, and a call that runs into the usual timeout makes calmtile
    /// leave it alone for a while, which kept a new Terminal at its own frame for 600 ms and a starting Font Book for
    /// 820 ms (measured). So until the window is there nothing else asks that app: no listing, no focus read, no
    /// notification registration. Instead the window server is watched every 20 ms and the app is asked with a short
    /// timeout as soon as it shows a new window.
    private struct Opening {
        var until: CFTimeInterval
        var asked: Bool
        var placed = false   // its tile was sent to the window already
    }
    private var opening = [pid_t: Opening]()
    private var openingTimer: Timer?

    private func expectWindow(of pid: pid_t, for seconds: TimeInterval, asked: Bool = false) {
        opening[pid] = Opening(until: CACurrentMediaTime() + seconds, asked: asked || opening[pid]?.asked == true)
        guard openingTimer == nil else { return }
        let t = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in self?.watchOpening() }
        RunLoop.main.add(t, forMode: .common)
        openingTimer = t
    }

    private func watchOpening() {
        let now = CACurrentMediaTime()
        opening = opening.filter { $0.value.until > now }
        if opening.isEmpty {
            openingTimer?.invalidate()
            openingTimer = nil
            return
        }
        guard !paused, !overview, !creatingDesktop, !removingDesktop, !screenLockedOrSaver else { return }
        let shown = Windows.onscreen().byPid
        for pid in Array(opening.keys) {
            let fresh = Set((shown[pid] ?? []).filter { known[$0] == nil })
            guard !fresh.isEmpty, let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
                  let windows = Windows.openedWindows(fresh, pid: pid, bundleID: app.bundleIdentifier ?? "?") else { continue }
            for w in windows { arrived(w) }
        }
    }

    /// Known windows whose element reported its own destruction since the last tick.
    private var destroyed = Set<WindowID>()

    /// A closed window is still reported by the window server for about half a second (its closing animation),
    /// which kept its tile, and the neighbour waiting to grow back, that long (measured: 0.5 s). Its element's
    /// destroyed notification comes first. Only elements equal to a known window count; the many other elements
    /// an app destroys (tabs, buttons, fields) match none.
    private func elementDestroyed(_ element: AXUIElement) {
        guard let id = known.first(where: { CFEqual($0.value.element, element) })?.key else { return }
        destroyed.insert(id)
    }

    /// While Mission Control is open every window sits at its layout position (not parked in a corner), so
    /// macOS shows a proper overview. On leaving it, the workspace of the window you picked becomes current.
    private func checkOverview() {
        guard !paused, !config.useSpaces else { return }
        let open = Windows.overviewOpen()
        if open == overview { return }
        overview = open
        if open {
            hideBorder()
            for (id, f) in engine.overviewPlan() {
                guard let w = known[id], case .hidden? = applied[id] else { continue }
                Windows.setFrame(w.element, f)
            }
            Log.write("overview opened")
        } else {
            if let f = Windows.focusedWindowID(), known[f.id] != nil,
               let n = engine.workspaceOf(f.id), n != 0, n != engine.currentWorkspace {
                engine.activate(f.id)
            }
            applied = [:]
            listAllUntil = Date().addingTimeInterval(1.5)
            Log.write("overview closed")
            tick()
        }
    }

    /// A tick soon, but not sooner than 100 ms after the last one: a burst of notifications (closing a window
    /// destroys its tabs, buttons and fields, one notification each) becomes one tick instead of one per element.
    private func requestTick() {
        Profile.tickRequested()
        wake()
        guard !tickQueued else { return }
        tickQueued = true
        let wait = max(0, 0.1 - (CACurrentMediaTime() - lastTickAt))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.tickQueued = false
            self?.tick()
        }
    }

    // MARK: - The loop

    /// Run `work` and log it when it took long: a step that blocks the main thread holds up every hotkey
    /// (the key is kept, but the action runs late) and every placement.
    @discardableResult
    private func timed<T>(_ what: @autoclosure () -> String, limit: TimeInterval = 0.5, _ work: () -> T) -> T {
        let t0 = CACurrentMediaTime()
        let r = work()
        let dt = CACurrentMediaTime() - t0
        if dt > limit { Log.write("slow: \(what()) took \(String(format: "%.1f", dt)) s") }
        return r
    }

    /// The listing runs on its own thread (`listQueue`): asking the apps for their windows is the one step that
    /// waits on other processes, and on the main thread it held up every hotkey for as long as the slowest app took.
    /// The tick starts here, hands the listing over, and `finishTick` continues on the main thread with the result.
    private let listQueue = DispatchQueue(label: "calmtile.listing", qos: .userInteractive)
    private var listingInFlight = false
    /// A tick was asked for while a listing was running: run one as soon as it is done.
    private var tickAgain = false
    /// When the running listing started, and when a hotkey or click last acted: a focus read before that action
    /// is out of date by the time it arrives and must not undo the focus the action set.
    private var listingStarted: CFTimeInterval = 0
    private var lastAction: CFTimeInterval = 0

    private var screenLockedOrSaver: Bool {
        guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return ["com.apple.loginwindow", "com.apple.ScreenSaver.Engine"].contains(front)
    }

    private func tick() {
        if listingInFlight { tickAgain = true; return }
        lastTickAt = CACurrentMediaTime()
        Profile.beginTick()
        Spaces.beginTick()
        defer { Spaces.endTick() }
        // The usable area also changes when the menu bar or Dock hide/show setting is switched, which
        // sends no notification, so compare on every tick (cheap) instead of waiting for an event.
        let monitors = Screens.monitors(barHeight: barShown ? config.barHeight : 0)
        if monitorsDirty || monitors != engine.monitors {
            engine.setMonitors(monitors)
            monitorsDirty = false
            applied = [:]
            updateBar()   // the menu bar setting changed: the bar must cover the new menu bar height
            updateMenuBarStrip()
        }
        updateStatusBlock()
        if paused { hideBorder(); updateStatus(); return }
        if overview || creatingDesktop || removingDesktop { return }
        // Locked screen / screen saver: apps expose no windows, which would empty the layout.
        if screenLockedOrSaver {
            hideBorder()
            return
        }
        watchSecureInput()
        runCommandFile()

        timed("observing apps", limit: 1.0) { Profile.phase("observe") { observeApps() } }
        // The Dock animates a switch calmtile asked for; the window server reports the new desktop only when it is
        // done, so a switch of our own is not second-guessed for a moment.
        observeFullscreenSpaces()
        if config.useSpaces, Date().timeIntervalSince(switchedAt) > 0.8, let n = Spaces.activeNumber(), n != engine.currentWorkspace {
            let left = engine.currentWorkspace
            engine.switchWorkspace(n)   // the user switched desktops by gesture or Mission Control
            switchedAt = Date()
            updateStatus()
            removeIfEmpty(left)
        }

        // Hand the listing (and the focused window, also a question to an app) to the listing thread.
        let apps = Windows.apps(excluding: myPid, ignoring: config.ignoreApps)
        let changed = changedApps
        changedApps.removeAll()
        let all = Date() < listAllUntil
        let waiting = Set(opening.keys)
        let front = NSWorkspace.shared.frontmostApplication.map {
            Windows.AppRef(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier ?? "?")
        }
        listingInFlight = true
        listingStarted = CACurrentMediaTime()
        Profile.suspendTick()
        listQueue.async { [weak self] in
            let t0 = CACurrentMediaTime()
            let listing = Windows.list(apps: apps, changed: changed, all: all, waiting: waiting)
            let focused = front.flatMap { waiting.contains($0.pid) ? nil : Windows.focusedWindowID(of: $0) }
            let dt = CACurrentMediaTime() - t0
            DispatchQueue.main.async {
                self?.finishTick(listing, focused: focused, notified: !changed.isEmpty, listTime: dt)
            }
        }
    }

    /// The rest of the tick, on the main thread, with the windows the listing thread found.
    private func finishTick(_ listing: Windows.Listing, focused: (id: WindowID, bundleID: String)?, notified: Bool, listTime: Double) {
        listingInFlight = false
        defer {
            if tickAgain { tickAgain = false; requestTick() }
        }
        // Things may have changed while the apps were asked: the result is not used then.
        if paused || overview || creatingDesktop || removingDesktop || screenLockedOrSaver { return }
        Profile.resumeTick()
        Profile.add("list(thread)", listTime)
        if listTime > 1.0 { Log.write("listing windows took \(String(format: "%.1f", listTime)) s on the listing thread") }
        Spaces.beginTick()
        defer { Spaces.endTick() }

        // 1. reconcile the set of windows
        // Desktops mode: which desktop a window is on comes from the window server, never from its presence in
        // the Accessibility list. That list lags a desktop switch by a moment and still shows the desktop just
        // left; taking those windows as "here" tiled them into the wrong workspace, and focusing one of them
        // then pulled macOS straight back to its desktop.
        // A hidden app (Cmd+H) still lists its windows in Accessibility, with the desktop they sit on, but nothing is
        // drawn: as tiles they took half of a desktop from the windows that are really there. They are treated like
        // minimized ones (no tile) and come back when the app is shown again.
        var hiddenApps = [pid_t: Bool]()
        let current = !config.useSpaces ? listing.windows : listing.windows.filter { w in
            if hiddenApps[w.pid] == nil { hiddenApps[w.pid] = NSRunningApplication(processIdentifier: w.pid)?.isHidden ?? false }
            return hiddenApps[w.pid] != true
        }
        serverFrames = listing.frames
        defer { serverFrames = [:] }
        let knownBefore = Set(known.keys)
        let reconcileStart = CACurrentMediaTime()
        // While the Dock draws a transition (two or more desktops shown) the per-window reports are not trusted.
        let settled = !config.useSpaces || Spaces.shownSpaces().count <= 1
        var seen = Set<WindowID>()
        for w in current {
            seen.insert(w.id)
            let desktop: Int? = config.useSpaces ? (Spaces.number(ofWindow: w.id) ?? engine.currentWorkspace) : nil
            if Log.debug, let d = desktop, d != engine.currentWorkspace {
                Log.write("Accessibility still lists a window of \(w.bundleID) from desktop \(d) on \(engine.currentWorkspace)")
            }
            // Dragged to another desktop by macOS itself: it now belongs to that workspace.
            if let d = desktop, let home = engine.workspaceOf(w.id), home != 0, home != d {
                if settled, reportedDesktop[w.id] == d { relocateKnown(w.id, to: d, from: home) }
            }
            reportedDesktop[w.id] = desktop
            if known[w.id] == nil { appear(w, on: desktop) }
            if Log.debug, known[w.id] == nil {
                Log.write("new win \(w.id) \(w.bundleID) resizable=\(w.resizable) float=\(engine.isFloating(w.id)) frame=\(Windows.frame(of: w.element).map { "\($0)" } ?? "?")")
            }
            known[w.id] = w
        }
        let focusedBefore = engine.focused
        var focusedClosed = false
        let missing = known.keys.filter { !seen.contains($0) }
        let living = Spaces.existingWindows(among: missing)
        let justSwitched = Date().timeIntervalSince(switchedAt) < 0.8
        for id in seen { missingSince[id] = nil }
        for id in missing {
            if keepsMissing(id, living: living, settled: settled, justSwitched: justSwitched) { continue }
            if id == focusedBefore { focusedClosed = true }
            forget(id)
        }
        destroyed.removeAll()

        // The focused window was closed: focus returns to the window the engine picked (the last one
        // used on this workspace), not to whatever the OS happens to raise.
        if focusedClosed, !paused, let id = engine.focused, known[id] != nil { focusEngineChoice() }

        // Half of all log lines used to be this one. Outside debug mode a changed count is written at most once a
        // minute, and whenever the permission state changes (asked only when there is something to write).
        if current.count != lastWindowCount, Log.debug || Date().timeIntervalSince(windowCountLogged) > 60 || current.count == 0 {
            let trusted = Windows.isTrusted(prompt: false)
            if Log.debug || trusted != lastTrusted || Date().timeIntervalSince(windowCountLogged) > 60 {
                Log.write("windows seen=\(current.count) trusted=\(trusted)")
                windowCountLogged = Date()
                lastTrusted = trusted
            }
            lastWindowCount = current.count
        }

        Profile.add("reconcile", CACurrentMediaTime() - reconcileStart)

        // 2. follow the focus the user set by clicking / app switching
        Profile.phase("focus") {
            if let f = focused, lastAction < listingStarted, known[f.id] != nil, f.id != engine.focused {
                engine.setFocused(f.id)
            }
        }

        // 3. floating windows keep wherever the user put them
        Profile.phase("float") {
            for (id, w) in known where engine.isFloating(id) {
                // Also a window calmtile never placed on the shown free workspace (it opened there): its place is
                // kept for when the workspace comes back after a switch. A parked window is never noted.
                let untouchedFree = applied[id] == nil && engine.workspaceOf(id) == engine.currentWorkspace
                    && engine.isFree(engine.currentWorkspace)
                var placed = false
                if case .frame? = applied[id] { placed = true }
                if placed || untouchedFree, let f = currentFrame(id, w) { engine.noteFloatFrame(id, f) }
            }
            trackNativeDrag()
            floatByTitle()
        }

        // 4. apply what changed
        timed("placing windows", limit: 1.0) { Profile.phase("place") { applyPlan() } }
        Profile.phase("border") { updateBorder() }
        updateBackdrop()
        updateStackTabs(settled: CACurrentMediaTime() - lastAction > 0.6)
        updateBar()
        updateStatus()
        if drag == nil { saveLayout() }
        // Nothing happened: no notification, the same windows, nothing placed, no button held. After a few seconds
        // of that, tick once a second until something does.
        let changed = notified || tickChanged || Set(known.keys) != knownBefore || focusedBefore != engine.focused
            || NSEvent.pressedMouseButtons != 0 || drag != nil || nativeDrag != nil || nativeResize != nil
        tickChanged = false
        if changed { wake() } else {
            quietTicks += 1
            if quietTicks >= Controller.quietAfter { setTickInterval(Controller.quietInterval) }
        }
        Profile.workspace = engine.currentWorkspace
        Profile.endTick()
    }

    /// A window that the Accessibility list no longer shows: does it keep its tile for now (true), or is it gone?
    private func keepsMissing(_ id: WindowID, living: [WindowID: Bool], settled: Bool, justSwitched: Bool) -> Bool {
        let gone = destroyed.contains(id)   // its element said so: no reason to wait for the window server
        // Parked mode: the window server, not one Accessibility answer, says whether a window still exists. An
        // app that answered the window list wrongly once (busy, a call that failed) used to lose its windows:
        // they came back the next tick as new ones, appended to the layout with their place and split ratios
        // gone. A window that is still drawn keeps its tile for a few seconds; one that stays missing from
        // Accessibility that long (it became a sheet or a panel) goes as before.
        if !gone, !config.useSpaces, living[id] == true, !(known[id].map { Windows.isGone($0.element) } ?? false) {
            let since = missingSince[id] ?? Date()
            missingSince[id] = since
            if Date().timeIntervalSince(since) < 3 { return true }
        }
        if !gone, config.useSpaces, let onscreen = living[id] {
            let n = Spaces.number(ofWindow: id)
            if let n = n, n != engine.currentWorkspace {
                // On another desktop (not visible to Accessibility right now): keep it, follow it if it moved.
                if let home = engine.workspaceOf(id), home != 0, home != n, settled, reportedDesktop[id] == n {
                    relocateKnown(id, to: n, from: home)
                }
                reportedDesktop[id] = n
                return true
            }
            // On this desktop but missing from Accessibility: right after a switch the list has simply not
            // caught up yet, so the window stays. Otherwise its app hid, minimized or ordered it out (Word's
            // start gallery, say) and it must not keep a tile. A window that is closing is still drawn for its
            // closing animation and its destroyed notification comes after the listing (measured: the neighbour
            // got the room back 0.5 s after Terminal's close, every time); its element already answers that it
            // is gone, so it goes now.
            if n != nil, onscreen || justSwitched, !(onscreen && known[id].map { Windows.isGone($0.element) } ?? false) { return true }
        }
        return false
    }

    /// Drop a window that is gone, with everything remembered about it.
    private func forget(_ id: WindowID) {
        engine.windowGone(id)
        known[id] = nil
        applied[id] = nil
        retries[id] = nil
        settled[id] = nil
        checkedServerFrame.remove(id)
        appearedAt[id] = nil
        reportedDesktop[id] = nil
        missingSince[id] = nil
        titleChecked.remove(id)
    }

    /// Development aid (CALMTILE_DEBUG only): an action written to ~/.config/calmtile/command, e.g. `workspace 2`, runs
    /// on the next tick as if its key had been pressed, without any helper process being launched. Launching a
    /// helper app from a shell makes macOS re-activate the shell's owning app a moment later, and with real desktops
    /// that switches back to that app's desktop, which made every switch look as if it had been undone.
    private static let commandFile = NSString(string: "~/.config/calmtile/command").expandingTildeInPath
    private func runCommandFile() {
        guard Log.debug, let data = FileManager.default.contents(atPath: Controller.commandFile) else { return }
        try? FileManager.default.removeItem(atPath: Controller.commandFile)
        guard let line = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let action = Action.parse(line) else { Log.write("command file: not an action"); return }
        Log.write("command file: \(line)")
        _ = perform(action)
    }

    /// macOS moved a window to another desktop (drag in Mission Control, or calmtile's own move): re-home it.
    private func relocateKnown(_ id: WindowID, to n: Int, from home: Int) {
        engine.relocate(id, to: n)
        applied[id] = nil
        tickChanged = true
        Log.write("window of \(known[id]?.bundleID ?? "?") is on desktop \(n) now (was \(home))")
    }

    private func titleFloats(_ w: AXWin) -> Bool {
        guard let words = config.floatTitles[w.bundleID], !words.isEmpty,
              let t = Windows.title(of: w.element)?.lowercased(), !t.isEmpty else { return false }
        return words.contains { t.contains($0.lowercased()) }
    }

    /// Titles often arrive after the window exists (DevTools, playlists): float a tiled window once it matches.
    /// Done once per window, so toggling it back to tiled by hand sticks.
    private var titleChecked = Set<WindowID>()
    private func floatByTitle() {
        for (id, w) in known where !titleChecked.contains(id) && config.floatTitles[w.bundleID] != nil {
            guard !engine.isFloating(id), engine.workspaceOf(id) != 0 else { titleChecked.insert(id); continue }
            if titleFloats(w), let f = Windows.frame(of: w.element) {
                titleChecked.insert(id)
                engine.makeFloating(id, frame: f.insetBy(dx: 0, dy: 0))
                applied[id] = nil
                Log.write("float by title rule (\(w.bundleID))")
            }
        }
    }

    /// The arrangement goes to a file whenever it changed, so the next start finds it even after a crash.
    private func saveLayout() {
        let now = engine.layout()
        guard now != savedLayout else { return }
        savedLayout = now
        Memory.save(now)
    }

    /// The pointer in Accessibility coordinates (origin top-left of the main display).
    private var pointer: CGPoint {
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: mouse.x, y: (NSScreen.screens.first?.frame.height ?? 0) - mouse.y)
    }

    /// Is the pointer at an edge of `now` that is not where it was in `rest`? Only then is the user resizing the window;
    /// an app that changes its size by itself while a button is held (a click that opens a sidebar) is not.
    private func pulledByEdge(_ now: CGRect, from rest: CGRect) -> Bool {
        let p = pointer, reach: CGFloat = 24   // the window lags behind the pointer a little
        guard now.insetBy(dx: -reach, dy: -reach).contains(p) else { return false }
        return (abs(now.minX - rest.minX) > 3 && abs(p.x - now.minX) <= reach)
            || (abs(now.maxX - rest.maxX) > 3 && abs(p.x - now.maxX) <= reach)
            || (abs(now.minY - rest.minY) > 3 && abs(p.y - now.minY) <= reach)
            || (abs(now.maxY - rest.maxY) > 3 && abs(p.y - now.maxY) <= reach)
    }

    /// A tiled window pulled by its title bar follows the pointer; on release it goes where it was dropped
    /// (`Engine.drop`), or snaps back to its own tile. One pulled by an edge keeps the new size on release: the
    /// dividers there move along.
    private func trackNativeDrag() {
        let down = NSEvent.pressedMouseButtons & 1 != 0
        if down {
            guard nativeDrag == nil, nativeResize == nil, drag == nil, let id = engine.focused, !engine.isFloating(id), let w = known[id],
                  case .frame(let want)? = applied[id], let actual = currentFrame(id, w) else { return }
            let rest = settled[id] ?? want
            let moved = hypot(actual.minX - rest.minX, actual.minY - rest.minY) > 8
            let sameSize = abs(actual.width - rest.width) <= 3 && abs(actual.height - rest.height) <= 3
            if moved && sameSize { nativeDrag = id }
            if !sameSize, engine.currentFullscreen != id, pulledByEdge(actual, from: rest) { nativeResize = (id, rest) }
        } else if let r = nativeResize {
            nativeResize = nil
            // Read from the app: the tick's snapshot may be from before the release.
            if let w = known[r.id], let now = Windows.frame(of: w.element) {
                let follows = engine.resized(r.id, from: r.from, to: now)
                Log.write("edge resize released\(follows ? "" : ": no divider there")")
            }
            applied = [:]
            retries[r.id] = 0
        } else if let id = nativeDrag {
            nativeDrag = nil
            engine.drop(id, at: pointer)
            applied[id] = nil
            retries[id] = 0
            Log.write("title-bar drag released")
        }
    }

    /// The solid colour behind the menu bar (`menuBarBackground`); the bar, when on, covers that strip itself.
    private func updateMenuBarStrip() {
        let color = config.menuBarBackground.flatMap { NSColor(hex: $0) }
        if let color { menuBarStrip.color = color }
        menuBarStrip.update(enabled: color != nil && !barShown && menuBarExtrasShown)
        statusBlock.color = color ?? .black
    }

    /// calmtile's status block over the menu bar's status items (`menuBarStatus`). Not over a fullscreen app's
    /// Space or Mission Control, where the menu bar is not shown in its place, nor over a game's window that covers it.
    private func updateStatusBlock() {
        guard config.menuBarStatus, !barShown, menuBarExtrasShown, !overview, !Spaces.fullscreenSpaceActive(),
              !Windows.menuBarCovered() else { statusBlock.hide(); return }
        let settled = !config.useSpaces || (Date().timeIntervalSince(switchedAt) > 0.8 && Spaces.shownSpaces().count <= 1)
        statusBlock.show(workspace: statusItem?.button?.title ?? "\u{25A6} \(engine.currentWorkspace)", settled: settled)
    }

    /// Only from one desktop to another that exists, and only with a menu bar in one colour (`menuBarBackground`): a
    /// cover would stand out on a see-through one.
    private func coverMenuBar(whileSwitchingTo n: Int) {
        guard config.menuBarStatus, config.menuBarBackground != nil, Spaces.exists(n),
              let from = Spaces.activeNumber(), from != n else { return }
        statusBlock.coverMenuBar { Spaces.activeNumber() == n && Spaces.shownSpaces().count <= 1 }
    }

    /// Plugging in a display sends several screen notifications within a second, and the mirror set is only
    /// complete after the last: look once things are quiet. On a change the next tick lays out the tiles again with
    /// or without the bar's room (`monitorsDirty`).
    private func scheduleMirrorCheck() {
        mirrorCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.mirrorCheck = nil
            let now = Screens.mirrored()
            guard now != self.mirrored else { return }
            self.mirrored = now
            Log.write("displays \(now ? "mirrored" : "no longer mirrored"): top strips \(self.menuBarExtrasShown ? "shown" : "hidden")")
            self.monitorsDirty = true
            self.updateMenuBarHiding()
            self.updateBar()
            self.updateMenuBarStrip()
            self.requestTick()
        }
        mirrorCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// `hideMenuBarWhenMirrored`: macOS's menu bar hides while mirrored; the next tick sees the larger usable area.
    /// `hideMenuBarInFullscreen`: the menu bar over apps in full screen is off as long as calmtile runs.
    private func updateMenuBarHiding() {
        MenuBarHiding.apply(hideBar: BarVisibility.hidesMenuBar(enabled: config.hideMenuBarWhenMirrored, mirrored: mirrored),
                            hideInFullscreen: config.hideMenuBarInFullscreen)
    }

    /// The bar (`bar`): which workspaces exist, which one is shown, which have windows.

    private func updateBar() {
        // In the fixed layer the bar would also cover an app in macOS's own fullscreen (a video), whose Space it is
        // not part of: it is taken away there.
        guard barShown, !Spaces.fullscreenSpaceActive(), let frame = Screens.barFrame(height: config.barHeight) else {
            bar.hide(); return
        }
        bar.show(at: frame)
        bar.update(TopBar.State(count: config.workspaceCount, current: engine.currentWorkspace,
                                occupied: Set((1...9).filter { !engine.windows(in: $0).isEmpty })))
    }

    /// The layer under the tiles (`backdrop`): only while this desktop has tiled windows, and as large as they are.
    private func updateBackdrop() {
        let tiles = engine.tiledFrames()
        let frames = Array(tiles.values)
        if config.backdrop, let first = frames.first, !(config.useSpaces && Spaces.activeNumber() != engine.currentWorkspace) {
            backdrop.show(over: frames.dropFirst().reduce(first) { $0.union($1) })
            updateCornerMasks(tiles)
        } else {
            backdrop.hide()
            cornerMasks.hide()
        }
    }

    /// The tabs above stacked windows (`stackWhenFull`). `settled` (from the tick): no key was pressed just now, so the
    /// order of the windows on screen is what the user sees and the tabs follow it.
    private func updateStackTabs(settled: Bool = false) {
        let n = engine.currentWorkspace
        if config.useSpaces {
            // During a switch the panels slide with their desktop; nothing is opened on the one being left.
            guard Spaces.activeNumber() == n, Spaces.shownSpaces().count <= 1 else { return }
        } else {
            stackTabs.hideAll(except: n)
        }
        guard !paused, !overview, !engine.stacks().isEmpty else { stackTabs.hide(on: n); return }
        // Every window on screen, front to back: which of a stack is on top, and whether something lies over the tabs.
        var order = [(id: WindowID, frame: CGRect)]()
        let me = Int(getpid())
        for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        where (w["kCGWindowOwnerPID"] as? Int) != me && (w["kCGWindowLayer"] as? Int) == 0 && ((w["kCGWindowAlpha"] as? Double) ?? 1) > 0 {
            guard let id = w["kCGWindowNumber"] as? Int, let b = w["kCGWindowBounds"] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b) else { continue }
            order.append((WindowID(id), r))
        }
        if settled {
            for s in engine.stacks() {
                if let top = order.first(where: { s.windows.contains($0.id) })?.id, top != s.front { engine.noteOnTop(top) }
            }
        }
        var counts = [pid_t: Int]()
        let strips = engine.stacks().compactMap { s -> StackTabs.Strip? in
            if let d = drag?.id ?? nativeDrag ?? nativeResize?.id, s.windows.contains(d) { return nil }
            // A floating window over the tabs: they sit above normal windows and would cut into it.
            let over = order.prefix { !s.windows.contains($0.id) }
            guard !over.contains(where: { $0.frame.intersection(s.bar).width > 1 && $0.frame.intersection(s.bar).height > 1 }) else { return nil }
            let pids = s.windows.map { known[$0]?.pid ?? 0 }
            counts = [:]
            let tabs = zip(s.windows, pids).compactMap { id, pid -> StackTabs.Tab? in
                guard let w = known[id] else { return nil }
                counts[pid, default: 0] += 1
                let name = Apps.name(of: NSRunningApplication(processIdentifier: pid)) ?? w.bundleID
                // Two windows of one app are told apart by a number, not by their titles.
                return StackTabs.Tab(id: id, name: pids.filter { $0 == pid }.count > 1 ? "\(name) \(counts[pid]!)" : name, pid: pid)
            }
            return StackTabs.Strip(tabs: tabs, front: s.front, frame: s.bar)
        }
        stackTabs.show(strips, on: n)
    }

    /// `cornerMasks`: the backdrop's colour over each tile's corners. Not while a window is pulled (the masks would
    /// stay behind), over calmtile's fullscreen window, or while paused (no tick moves them then). A corner that
    /// another window lies over is skipped: the mask sits above normal windows and would cut into that one.
    private func updateCornerMasks(_ tiles: [WindowID: CGRect]) {
        let r = config.cornerMasks
        guard r > 0, !paused, engine.currentFullscreen == nil, drag == nil, nativeDrag == nil,
              NSEvent.pressedMouseButtons == 0 else { cornerMasks.hide(); return }
        let me = Int(getpid())
        var out = [(point: CGPoint, corner: CornerMasks.Corner)]()
        for (id, f) in tiles.sorted(by: { $0.key < $1.key }) {
            // Windows in front of this tile, up to the masks' own level (anything higher is drawn over them anyway).
            var over = [CGRect]()
            if let list = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements], CGWindowID(id)) as? [[String: Any]] {
                for w in list where (w["kCGWindowOwnerPID"] as? Int) != me && ((w["kCGWindowLayer"] as? Int) ?? 0) <= 1
                    && ((w["kCGWindowAlpha"] as? Double) ?? 1) > 0 {
                    if let b = w["kCGWindowBounds"] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: b) { over.append(rect) }
                }
            }
            let corners: [(CGPoint, CornerMasks.Corner, CGRect)] = [
                (CGPoint(x: f.minX, y: f.minY), .topLeft, CGRect(x: f.minX, y: f.minY, width: r, height: r)),
                (CGPoint(x: f.maxX, y: f.minY), .topRight, CGRect(x: f.maxX - r, y: f.minY, width: r, height: r)),
                (CGPoint(x: f.minX, y: f.maxY), .bottomLeft, CGRect(x: f.minX, y: f.maxY - r, width: r, height: r)),
                (CGPoint(x: f.maxX, y: f.maxY), .bottomRight, CGRect(x: f.maxX - r, y: f.maxY - r, width: r, height: r)),
            ]
            for (p, c, square) in corners {
                let covered = over.contains { o in
                    let i = o.intersection(square)
                    return !i.isNull && i.width > 0.5 && i.height > 0.5
                }
                if !covered { out.append((p, c)) }
            }
        }
        cornerMasks.show(out, radius: r)
    }

    /// Outline the focused window, unless it is parked, fullscreen-native, or gone. With `borderFlash` only while a
    /// focus key's flash lasts (`flashBorder`), and only around the window it was for; otherwise all the time.
    private func updateBorder() {
        guard let id = engine.focused, let w = known[id] else { hideBorder(); return }
        if config.borderFlash > 0, borderShownFor != id { hideBorder(); return }
        if case .hidden? = applied[id] { hideBorder(); return }
        if nativeDrag == id || nativeResize?.id == id { hideBorder(); return }   // a tick behind the window, and it has no tile right now
        if config.useSpaces {
            // Desktops mode: the window's frame can still be read while it sits on another desktop; no outline then.
            // While the Dock animates a switch the window server still reports the old desktop, so the new window's
            // outline waits until the desktop has arrived instead of appearing over the sliding one.
            if let n = Spaces.number(ofWindow: id), n != engine.currentWorkspace { hideBorder(); return }
            if Spaces.activeNumber() != engine.currentWorkspace { hideBorder(); return }
        }
        guard let f = (drag == nil ? currentFrame(id, w) : Windows.frame(of: w.element)) else {
            // An app that does not answer for a moment says nothing about its window: no flicker for that.
            if borderShownFor != id { hideBorder() }
            return
        }
        borderShownFor = id
        border.show(around: f)
    }

    /// A focus key moved the focus: the outline shows where it went, for `borderFlash` seconds from the last key.
    private func flashBorder() {
        guard config.borderFlash > 0, let id = engine.focused else { updateBorder(); return }
        borderShownFor = id
        borderTimer?.invalidate()
        let t = Timer(timeInterval: config.borderFlash, repeats: false) { [weak self] _ in self?.hideBorder() }
        RunLoop.main.add(t, forMode: .common)
        borderTimer = t
        if Log.debug { Log.write("border flash \(id)") }
        updateBorder()
    }

    /// Hide the outline.
    private func hideBorder() {
        borderShownFor = nil
        borderTimer?.invalidate()
        borderTimer = nil
        border.hide()
    }

    private func applyPlan() {
        let plan = engine.plan()
        let monitors = engine.monitors
        for (id, placement) in plan {
            guard let w = known[id] else { continue }
            if config.useSpaces, let home = engine.workspaceOf(id), home != 0 {
                if case .hidden = placement { continue }              // nothing is parked: the desktops do that
                if home != engine.currentWorkspace { continue }       // lives on another desktop
            }
            if let d = drag, d.id == id, !d.resize || d.floating { continue }   // the user is placing it by hand
            if nativeDrag == id || nativeResize?.id == id { continue }
            // Where the window is, as far as this placement is concerned: the window server's snapshot first (cheap),
            // and when that disagrees, what Accessibility says. The snapshot can be taken while a desktop switch still
            // slides the windows: Terminal's read (3, 28, 1430, 858) against its real (0, 26, 1436, 862), and every
            // window was placed again after each switch, twice (measured 11 Nov 2026): a Terminal jumped by a row
            // (881, then trimmed to 862) and the backdrop flashed in the strip under it.
            func fulfils(_ actual: CGRect, _ want: CGRect) -> Bool {
                return Windows.framesMatch(actual, want, within: 0.5)
                    || (engine.snapsToGrid(id)
                        && settled[id].map { Windows.framesMatch(actual, $0) && Windows.snapped($0, into: want) } ?? false)
            }
            if applied[id] != placement {
                retries[id] = 0
                // A new plan the window already fulfils: every window gets one after a desktop switch (which forgets
                // what was applied), and each was written its unchanged frame again, three writes and the trim per
                // window right when the next key may come (measured: every window on every switch). Recorded instead;
                // a window that snapped a few pixels inside the same tile counts as fulfilling it, as above. Any other
                // window has to be placed: it may be the neighbour that takes those few pixels.
                if case .frame(let want) = placement, var actual = currentFrame(id, w) {
                    if !fulfils(actual, want), serverFrames[id] != nil, let ax = Windows.frame(of: w.element) { actual = ax }
                    if fulfils(actual, want) {
                        applied[id] = placement
                        if settled[id] == nil { settled[id] = actual }
                        continue
                    }
                }
            } else {
                // Same plan as before: only act when the app moved or resized the window itself
                // (a new window opening, an app restoring its own frame). Give up after a few tries
                // for apps whose minimum size cannot fit the tile.
                guard case .frame(let want) = placement, !engine.isFloating(id),
                      var actual = currentFrame(id, w), !Windows.framesMatch(actual, want) else { continue }
                if serverFrames[id] != nil, !(settled[id].map { Windows.framesMatch(actual, $0) } ?? false),
                   let ax = Windows.frame(of: w.element) {
                    if Windows.framesMatch(ax, want) { continue }
                    actual = ax
                }
                // A window tiled at its own size changed that size by itself: give it a tile of the new size instead of
                // trying to resize it, which it refuses. Its size is read from the app, which is where it was taken.
                if let fixed = engine.fixedSize(of: id), let now = Windows.frame(of: w.element)?.size,
                   abs(now.width - fixed.width) > 2 || abs(now.height - fixed.height) > 2 {
                    engine.setFixedSize(id, now)
                    Log.write("fixed-size window of \(w.bundleID) is \(Int(now.width))x\(Int(now.height)) now")
                    applied = [:]
                    requestTick()
                    return
                }
                // Still where our last placement left it, a few pixels off because the app snaps to its own grid
                // (Terminal: 716 px in a 720 px tile after the trim): that is the app's answer, not a change. Placing
                // it again gives the same result, and it did so every tick (measured: four AX writes and two reads
                // per tick for each such window). Larger differences, such as a set call that timed out, still retry.
                if let s = settled[id], Windows.framesMatch(actual, s), Windows.snapped(s, into: want) { continue }
                // Larger than its tile: the app insists on a minimum size. After a few tries it stays where our
                // last attempt left it, and that is not an intervention by the app, so do not fight it. A window
                // that is smaller than its tile or sits elsewhere never has that excuse (a set call may have timed
                // out while the app was busy): it is placed again, so a neighbour's close always gives it the room.
                let tooBig = actual.width > want.width + 8 || actual.height > want.height + 8
                if tooBig {
                    guard (retries[id] ?? 0) < 6 else { continue }
                    if let s = settled[id], Windows.framesMatch(actual, s) { continue }
                    retries[id] = (retries[id] ?? 0) + 1
                } else if let s = settled[id], Windows.framesMatch(actual, s),
                          abs(actual.minX - want.minX) <= 2, abs(actual.minY - want.minY) <= 2 {
                    // In its place and smaller than its tile, as it was after our last attempt: it does not grow (Quartet
                    // stays 1051 x 816). A few tries for a set call that timed out, then no more writes for this plan.
                    guard (retries[id] ?? 0) < 6 else { continue }
                    retries[id] = (retries[id] ?? 0) + 1
                }
            }
            if Log.debug {
                Log.write("place \(id) \(w.bundleID) want=\(placement) actual=\(Windows.frame(of: w.element).map { "\($0)" } ?? "?") retry=\(retries[id] ?? 0)")
            }
            switch placement {
            case .frame(let r):
                Windows.setFrame(w.element, r)
                if !engine.isFloating(id) { Windows.trimOvershoot(w.element, to: r) }
            case .hidden(let m): Windows.hide(w.element, on: monitors[min(m, monitors.count - 1)])
            }
            applied[id] = placement
            serverFrames[id] = nil   // moved just now: the snapshot no longer says where it is
            tickChanged = true
            if case .frame = placement { settled[id] = Windows.frame(of: w.element) } else { settled[id] = nil }
            if case .frame(let want) = placement, !engine.isFloating(id), engine.fixedSize(of: id) == nil, let got = settled[id],
               let area = monitors.first(where: { $0.frame.intersects(want) })?.frame.size,
               minimums.note(w.bundleID, want: want.size, got: got.size, area: area) {
                Memory.save(minimums)
            }
            // A minimum size larger than the tile would overlap the neighbours: tell the engine, which
            // makes room for it (or floats the window when the workspace cannot hold it).
            if case .frame(let want) = placement, !engine.isFloating(id), engine.tiledFrames().count > 1,
               let got = settled[id], got.width > want.width + 8 || got.height > want.height + 8,
               engine.noteMinSize(id, want: want.size, got: got.size, natural: { appearedAt[$0] }) {
                Log.write("minimum size exceeds the tile (\(w.bundleID))")
                applied = [:]
                requestTick()
                return
            }
            // Snapped a little inside its tile: the neighbours take the rest, so no strip of desktop stays between them.
            if case .frame(let want) = placement, !engine.isFloating(id), engine.fixedSize(of: id) == nil,
               let got = settled[id], engine.noteFit(id, tile: want.size, got: got.size) {
                if Log.debug { Log.write("fit \(id) \(w.bundleID) tile=\(want.size) got=\(got.size)") }
                applied = [:]
                requestTick()
                return
            }
        }
    }

    private func focusEngineChoice() {
        guard let id = engine.focused, let w = known[id] else { return }
        // Activating a window that sits on another desktop makes macOS switch there: never by accident.
        if config.useSpaces, let n = Spaces.number(ofWindow: id), n != engine.currentWorkspace { return }
        Windows.focus(w)
    }

    // MARK: - Themes

    private static var themeFile: String {
        return NSString(string: "~/.config/calmtile/theme").expandingTildeInPath
    }

    /// The theme picked at runtime (kept in ~/.config/calmtile/theme) wins over the config file.
    private func applyTheme() {
        let saved = (try? String(contentsOfFile: Controller.themeFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        theme = saved.flatMap { Theme.named($0) } ?? Theme.named(config.theme) ?? Theme.all[0]
        border.color = NSColor(hex: config.borderColor ?? theme.accent) ?? .systemBlue
        launcher.theme = theme
        // Without a colour of its own the backdrop takes the menu bar's, so the filled corners match the strip above.
        backdrop.color = NSColor(hex: config.backdropColor ?? config.menuBarBackground ?? theme.background) ?? .black
        cornerMasks.color = backdrop.color
        stackTabs.background = backdrop.color
        stackTabs.accent = NSColor(hex: theme.accent) ?? .white
        updateBackdrop()
        updateMenuBarStrip()
        bar.configure(background: NSColor(hex: config.barBackground) ?? .black,
                      foreground: NSColor(hex: config.barForeground) ?? .white, height: config.barHeight)
        updateBar()
    }

    private func setTheme(_ name: String) {
        guard let t = Theme.named(name) else { return }
        try? FileManager.default.createDirectory(atPath: (Controller.themeFile as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true)
        try? t.name.write(toFile: Controller.themeFile, atomically: true, encoding: .utf8)
        applyTheme()
        Log.write("theme \(t.name)")
    }

    private func runningApp(_ name: String) -> NSRunningApplication? {
        return NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && !$0.isTerminated && ($0.localizedName == name || $0.bundleIdentifier == name)
        }
    }

    /// `open <App>`: to a window of the app on this workspace, otherwise a new one here. Activating a running app could
    /// switch to the desktop of its windows, also when one of them is here but another one was used last.
    private func openApp(_ name: String) {
        guard name != "Terminal", let running = runningApp(name) else { openNewWindow(name); return }
        let here = engine.windows(in: engine.currentWorkspace).filter { known[$0]?.pid == running.processIdentifier }
        guard let id = here.first(where: { $0 == engine.focused }) ?? here.first else { openNewWindow(name); return }
        engine.setFocused(id)
        focusEngineChoice()
        updateBorder()
    }

    /// `new-window <App>`: a new window on this workspace, every time, without going near the app's other windows.
    /// Not activated until the window is there (`arrived`), since that could switch to the desktop of those.
    private func openNewWindow(_ name: String) {
        guard let running = runningApp(name) else { launch(["-a", name] + (name == "Terminal" ? [NSHomeDirectory()] : []), name); return }
        let pid = running.processIdentifier
        expectWindow(of: pid, for: 3, asked: true)
        if name == "Terminal" {   // Terminal gets a new window when it is handed a folder
            launch(["-g", "-a", name, NSHomeDirectory()], name)
            return
        }
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            if Windows.pressNewWindow(pid: pid) { return }
            DispatchQueue.main.async {
                Log.write("new window of \(name): no menu item on ⌘N, activating it instead")
                self?.launch(["-a", name], name)
            }
        }
    }

    private func launch(_ arguments: [String], _ name: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = arguments
        // A binding with a misspelt app name did nothing and said nothing: `open` fails with a status instead.
        p.terminationHandler = { proc in
            if proc.terminationStatus != 0 { Log.write("open \(name): no application of that name (open exited with \(proc.terminationStatus))") }
        }
        do { try p.run() } catch { Log.write("open \(name): could not run /usr/bin/open") }
    }

    // MARK: - Launcher

    private func launcherItems(appsOnly: Bool = false) -> [LauncherItem] {
        var out = [LauncherItem]()
        if appsOnly { return appItems() }
        func windowItem(_ id: WindowID, _ w: AXWin, detail: String) -> LauncherItem {
            let running = NSRunningApplication(processIdentifier: w.pid)
            let title = Windows.title(of: w.element) ?? ""
            func label(_ app: String) -> String { return title.isEmpty ? app : "\(app) \u{2013} \(title)" }
            return LauncherItem(kind: .window, title: label(Apps.name(of: running) ?? w.bundleID), detail: detail,
                                plainName: running?.localizedName.map(label)) { [weak self] in self?.menuSelect(id) }
        }
        for n in engine.workspaceNumbers {
            for id in engine.windows(in: n) {
                guard let w = known[id] else { continue }
                out.append(windowItem(id, w, detail: "window \u{00B7} workspace \(n)"))
            }
        }
        for id in engine.scratchpadWindows {
            guard let w = known[id] else { continue }
            out.append(windowItem(id, w, detail: "window \u{00B7} scratchpad"))
        }
        out += appItems()
        func act(_ title: String, _ action: Action) {
            out.append(LauncherItem(kind: .action, title: title, detail: "action") { [weak self] in _ = self?.perform(action) })
        }
        act("Toggle scratchpad", .scratchpad)
        act("Send window to scratchpad", .moveToScratchpad)
        act("Toggle floating", .toggleFloat)
        act("Toggle fullscreen", .toggleFullscreen)
        act("Flip split", .toggleSplit)
        act("Balance tiles", .balance)
        act("Next window in the stack", .stackNext)
        act("Close window", .close)
        act("Reload config", .reload)
        act("Pause / resume tiling", .togglePause)
        // The bar covers the menu bar that slides in at the top edge, and with it calmtile's own menu.
        out.append(LauncherItem(kind: .action, title: "Quit calmtile", detail: "action") { NSApp.terminate(nil) })
        act("Next theme", .themeNext)
        for n in 1...config.workspaceCount {
            act("Go to workspace \(n)", .workspace(n))
            act("Move window to workspace \(n)", .moveToWorkspace(n))
        }
        for t in Theme.all { act("Theme: \(t.title)", .theme(t.name)) }
        return out
    }

    private func appItems() -> [LauncherItem] {
        return Apps.installed().map { app in
            LauncherItem(kind: .app, title: app.name, detail: "application", plainName: app.fileName) {
                NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }

    // MARK: - Mouse

    /// ⌘⌥ (configurable) + left drag moves, + right drag resizes. Returns true when the event is consumed.
    private func handleMouse(_ type: CGEventType, _ p: CGPoint, _ flags: CGEventFlags) -> Bool {
        let consumed = mouseStep(type, p, flags)
        hotkeys.dragActive = drag != nil
        return consumed
    }

    private func mouseStep(_ type: CGEventType, _ p: CGPoint, _ flags: CGEventFlags) -> Bool {
        switch type {
        case .leftMouseDown, .rightMouseDown:
            if Log.debug { Log.write("mouse down flags=\(Mods(flags: flags).rawValue) want=\(parseMods(config.mouseModifier)?.rawValue ?? -1) at \(p)") }
            drag = nil   // a stale drag (lost mouse-up) never survives a new click
            guard !paused, let mods = parseMods(config.mouseModifier), Mods(flags: flags) == mods else { return false }
            if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
               config.passthroughApps.contains(front) { return false }
            let hit = Windows.windowID(at: p)
            if Log.debug { Log.write("mouse hit window=\(hit.map { String($0) } ?? "none") known=\(hit.map { known[$0] != nil } ?? false)") }
            guard let id = hit, let w = known[id], let frame = Windows.frame(of: w.element) else { return false }
            if case .hidden? = applied[id] { return false }
            engine.setFocused(id)
            Windows.focus(w)
            drag = Drag(id: id, resize: type == .rightMouseDown, floating: engine.isFloating(id),
                        startCursor: p, startFrame: frame, lastCursor: p)
            if Log.debug { Log.write("mouse \(type == .rightMouseDown ? "resize" : "move") \(id) floating=\(engine.isFloating(id))") }
            return true
        case .leftMouseDragged, .rightMouseDragged:
            guard var d = drag, let w = known[d.id] else { return drag != nil }
            if Log.debug { Log.write("mouse drag at \(p)") }
            let now = CACurrentMediaTime()
            guard now - d.lastApplied >= 0.016 else { return true }   // AX calls are slow; coalesce
            d.lastApplied = now
            if d.resize {
                if d.floating {
                    let size = CGSize(width: max(120, d.startFrame.width + p.x - d.startCursor.x),
                                      height: max(80, d.startFrame.height + p.y - d.startCursor.y))
                    Windows.setSize(w.element, size)
                } else {
                    engine.resizeBy(dx: p.x - d.lastCursor.x, dy: p.y - d.lastCursor.y)
                    applyPlan()
                }
            } else {
                Windows.setPosition(w.element, CGPoint(x: d.startFrame.minX + p.x - d.startCursor.x,
                                                       y: d.startFrame.minY + p.y - d.startCursor.y))
            }
            d.lastCursor = p
            drag = d
            updateBorder()
            return true
        case .leftMouseUp, .rightMouseUp:
            guard let d = drag else { return false }
            drag = nil
            if Log.debug { Log.write("mouse up at \(p)") }
            if let w = known[d.id] {
                if d.floating {
                    if let f = Windows.frame(of: w.element) {
                        engine.noteFloatFrame(d.id, f)
                        applied[d.id] = .frame(f)
                    }
                } else {
                    if d.resize { engine.endResize() } else { engine.drop(d.id, at: p) }
                    applied[d.id] = nil
                    applyPlan()
                }
            }
            updateBorder()
            return true
        default:
            return false
        }
    }

    // MARK: - Hotkeys

    /// Returns true when the key was consumed. `late`: the key tap already let the key through because this thread
    /// was busy; a focus key is then dropped (the app got its arrow key), everything else still runs.
    private func handle(_ action: Action, late: Bool = false) -> Bool {
        Log.write("hotkey \(action)\(late ? " (late)" : "")")
        lastAction = CACurrentMediaTime()
        wake()
        if late, case .focus = action { return false }
        if case .togglePause = action { togglePaused(); return true }
        if paused { return false }
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           config.passthroughApps.contains(front) {
            return false
        }
        switch action {
        case .launcher, .appLauncher:
            let now = CACurrentMediaTime()
            if now - lastLauncherKey < 0.3 { return true }   // the same press, delivered a second time
            lastLauncherKey = now
        default: break
        }
        if launcher.isVisible, !launcher.isTyping {
            // Left on screen without the keyboard: keys go to the app behind it, so the user is working there.
            // Closed, and the key does what it always does (the launcher key opens it afresh).
            launcher.hide(reason: "hotkey while not key")
        }
        if launcher.isVisible {
            // Only the launcher key itself works while it is open (it closes the panel).
            if case .launcher = action { launcher.hide(); return true }
            if case .appLauncher = action { launcher.hide(); return true }
            return false
        }
        return perform(action)
    }

    private func mouseEvent(_ type: CGEventType, _ p: CGPoint) {
        CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type, mouseCursorPosition: p,
                mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    /// macOS offers no way to move a window to another desktop, except dragging it there while the system
    /// shortcut "Switch to Desktop N" (⌃N) fires. So: grab the title bar, press ⌃N (enabled for that moment, see
    /// `Spaces.pressDesktopShortcut`), let go, come back. Moving a window through a private call was tried and
    /// has no effect on macOS 26.
    private func moveFocusedToDesktop(_ n: Int) {
        let from = engine.currentWorkspace
        guard n <= config.workspaceCount, n != from, let id = engine.focused, let w = known[id], let f = Windows.frame(of: w.element) else { return }
        // The system shortcut counts desktops by their position in the Dock's order, not by workspace number.
        guard let position = Spaces.position(of: n), position <= 9 else {
            Log.write("move to desktop \(n): it does not exist yet (go there with the workspace key first)")
            NSSound.beep()
            return
        }
        let grab = CGPoint(x: f.minX + min(80, f.width / 2), y: f.minY + 12)
        let moved = CGPoint(x: grab.x + 6, y: grab.y + 2)
        let saved = CGEvent(source: nil)?.location ?? grab
        hotkeys.suspendMouse = true
        mouseEvent(.leftMouseDown, grab)
        mouseEvent(.leftMouseDragged, moved)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            _ = Spaces.pressDesktopShortcut(position: position)
            DispatchQueue.main.asyncAfter(deadline: .now() + Spaces.keyPressDuration + 0.5) {
                self?.mouseEvent(.leftMouseUp, moved)
                CGWarpMouseCursorPosition(saved)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    self?.hotkeys.suspendMouse = false
                    self?.engine.relocate(id, to: n)
                    Spaces.switchTo(from)
                    self?.engine.switchWorkspace(from)
                    self?.applied = [:]
                    Log.write("moved window to desktop \(n)")
                }
            }
        }
    }

    /// Switch workspace; with `useSpaces` that is the Nth macOS desktop, created on the spot when it does not
    /// exist yet (Hyprland semantics: a workspace exists as soon as you go there).
    private func goTo(_ n: Int) {
        guard n <= config.workspaceCount else { return }   // `desktops`: no desktop beyond the limit is created
        if removingDesktop { pendingWorkspace = n; return }   // runs when the removal is done
        hideBorder()   // the outline marks a window of the workspace being left
        if config.useSpaces {
            // The workspace was left while it showed an app in macOS's full screen (or the key is pressed on its own
            // desktop): back to that Space. Pressed there, the key leads to the desktop itself.
            let now = Spaces.fullscreenState()
            switchSerial += 1
            if let space = fullscreenSpaces.target(workspace: n, fullscreen: now.active, desktop: now.desktop) {
                if let w = fullscreenWindows[space] {
                    // Activating a window on another Space makes macOS go there in one slide.
                    Log.write("workspace \(n): to its full-screen Space, by its window (\(w.bundleID))")
                    Windows.focus(w)
                    fullscreenSpaceSwitched(to: n, space: space, steps: 1, byWindow: true)
                    return
                }
                if let steps = Spaces.switchTo(space: space) {
                    Log.write("workspace \(n): to its full-screen Space, \(steps) to cross")
                    fullscreenSpaceSwitched(to: n, space: space, steps: steps, byWindow: false)
                    return
                }
            }
            fullscreenSpaces.showsDesktop(n)
            coverMenuBar(whileSwitchingTo: n)
            if Spaces.switchTo(n) { desktopSwitched(to: n, after: 0.05); return }
            guard !creatingDesktop else { return }
            creatingDesktop = true
            Log.write("desktop \(n) does not exist: creating it through Mission Control")
            Spaces.createAndSwitch(to: n) { [weak self] ok in
                guard let self = self else { return }
                self.creatingDesktop = false
                if ok {
                    Log.write("created desktop \(n)")
                    self.desktopSwitched(to: n, after: 0.6)   // the overview closes with an animation
                } else {
                    Log.write("could not create desktop \(n): Mission Control did not show its Spaces bar")
                    NSSound.beep()
                }
            }
            return
        }
        engine.switchWorkspace(n)
        updateStatus()
        applyPlan()
        focusEngineChoice()
        updateBorder()
        updateBar()
    }

    /// Like `desktopSwitched`, for a full-screen app's Space: nothing is placed or focused there (focusing a window
    /// of the workspace's desktop would switch to that desktop), the Dock activates the app in full screen itself.
    private func fullscreenSpaceSwitched(to n: Int, space: UInt64, steps: Int, byWindow: Bool) {
        let left = engine.currentWorkspace
        engine.switchWorkspace(n)
        backdrop.hide()
        cornerMasks.hide()
        if left != n { removeIfEmpty(left) }
        // The desktops crossed on the way are not where the user is: nothing looks at them until the last step.
        switchedAt = Date().addingTimeInterval(Double(max(0, steps - 1)) * Spaces.spaceStepInterval)
        updateStatus()
        listAllUntil = switchedAt.addingTimeInterval(1.5)
        applied = [:]
        updateBar()
        checkFullscreenArrival(n, space: space, byWindow: byWindow, serial: switchSerial,
                               after: Double(steps) * Spaces.spaceStepInterval + 1.0, tries: 3)
    }

    /// Did the switch arrive? If focusing the window led nowhere (the app did not answer, the window is another
    /// one by now), the Dock's arrow shortcut is pressed instead. If that fails too, the key leads to the desktop
    /// again so the workspace stays reachable; the tick puts the engine back on the desktop that is shown.
    private func checkFullscreenArrival(_ n: Int, space: UInt64, byWindow: Bool, serial: Int, after delay: TimeInterval, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.switchSerial == serial, Spaces.fullscreenState().active != space else { return }
            if tries > 0, Spaces.shownSpaces().count > 1 {   // the slide is still being drawn
                self.checkFullscreenArrival(n, space: space, byWindow: byWindow, serial: serial, after: 0.4, tries: tries - 1)
                return
            }
            if byWindow {
                self.fullscreenWindows[space] = nil
                if let steps = Spaces.switchTo(space: space) {
                    Log.write("workspace \(n): its window did not lead to the full-screen Space, \(steps) to cross instead")
                    self.fullscreenSpaceSwitched(to: n, space: space, steps: steps, byWindow: false)
                    return
                }
            }
            Log.write("workspace \(n): its full-screen Space was not reached")
            self.fullscreenSpaces.showsDesktop(n)
        }
    }

    /// Note the full-screen app Space the user is on, and whose it is; on a desktop, that the workspace shows its
    /// desktop again. Not while a switch of our own is being drawn, when the active Space is one on the way.
    private func observeFullscreenSpaces() {
        guard config.useSpaces, Date().timeIntervalSince(switchedAt) > 0.8 else { return }
        let now = Spaces.fullscreenState()
        if let home = fullscreenSpaces.observe(fullscreen: now.active, desktop: now.desktop,
                                               workspace: engine.currentWorkspace, living: now.all) {
            Log.write("full-screen Space of workspace \(home)")
        }
        for space in Array(fullscreenWindows.keys) where !now.all.contains(space) { fullscreenWindows[space] = nil }
        if let space = now.active, fullscreenWindows[space] == nil, let w = Windows.focusedFullscreenWindow(),
           Spaces.isWindow(w.id, onlyOn: space) {
            fullscreenWindows[space] = w
        }
    }

    private func desktopSwitched(to n: Int, after delay: TimeInterval) {
        let left = engine.currentWorkspace
        engine.switchWorkspace(n)
        updateBar()
        // The backdrop is one layer on every desktop and does not slide with them: left in place during the switch it
        // showed as a white flash over a desktop without windows. The tick after the switch shows it again.
        backdrop.hide()
        cornerMasks.hide()
        if left != n { removeIfEmpty(left) }
        switchedAt = Date()
        updateStatus()   // with the key press, not when the slide is over
        listAllUntil = switchedAt.addingTimeInterval(1.5)
        applied = [:]
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.applyPlan()
            self?.focusEngineChoice()
        }
    }

    /// `removeEmptyDesktops`: once the switch away from workspace `n` has settled, remove its desktop if nothing
    /// lives there any more, neither a window calmtile manages nor any other (asked of the window server). Not
    /// while Mission Control is open or busy, nor when the user is back on it by then.
    private func removeIfEmpty(_ n: Int) {
        guard config.useSpaces, config.removeEmptyDesktops else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self = self, !self.paused, !self.creatingDesktop, !self.removingDesktop,
                  self.engine.currentWorkspace != n, Spaces.activeNumber() != n, self.engine.windows(in: n).isEmpty,
                  !Windows.overviewOpen(), Spaces.windowCount(onWorkspace: n) == 0 else { return }
            self.removingDesktop = true
            Log.write("desktop \(n) left empty: removing it through Mission Control")
            Spaces.removeDesktop(n) { [weak self] ok in
                guard let self = self else { return }
                self.removingDesktop = false
                Log.write(ok ? "removed empty desktop \(n)" : "could not remove empty desktop \(n)")
                self.listAllUntil = Date().addingTimeInterval(1.5)
                self.requestTick()
                if let next = self.pendingWorkspace {
                    self.pendingWorkspace = nil
                    self.goTo(next)
                }
            }
        }
    }

    private func perform(_ action: Action) -> Bool {
        lastAction = CACurrentMediaTime()
        switch action {
        case .workspace(let n):
            goTo(n)
        case .moveToWorkspace(let n) where config.useSpaces:
            moveFocusedToDesktop(n)
        case .moveToWorkspace(let n):
            engine.moveFocused(toWorkspace: n)
            applyPlan()
            focusEngineChoice()
        case .focus(let d):
            // No neighbour that way: hand the key back (e.g. ⌘← still moves the text cursor).
            guard engine.focus(d) else { return false }
            focusEngineChoice()
            flashBorder()
        case .swap(let d):
            engine.swap(d)
            applyPlan()
            updateBorder()
        case .resize(let d):
            engine.resize(d)
            applyPlan()
            updateBorder()
        case .resizeSmart(let grow):
            engine.resizeSmart(grow: grow)
            applyPlan()
            updateBorder()
        case .toggleFloat:
            engine.toggleFloating()
            applyPlan()
            updateBorder()
        case .toggleWorkspaceFree:
            engine.toggleWorkspaceFree()
            Log.write("workspace \(engine.currentWorkspace) \(engine.isFree(engine.currentWorkspace) ? "free" : "arranged")")
            applyPlan()
            updateBackdrop()
            updateBorder()
            updateStatus()
        case .toggleFullscreen:
            engine.toggleFullscreen()
            applyPlan()
            focusEngineChoice()
            updateBorder()
        case .toggleSplit:
            engine.toggleSplit()
            applyPlan()
            updateBorder()
        case .balance:
            engine.balance()
            applyPlan()
            updateBorder()
        case .stackNext:
            // Not in a stack: hand the key back.
            guard engine.nextInStack() else { return false }
            applyPlan()
            focusEngineChoice()
            updateStackTabs()
            updateBorder()
        case .close:
            if let id = engine.focused, let w = known[id] { Windows.close(w) }
        case .moveWorkspaceToMonitor:
            engine.moveWorkspaceToNextMonitor()
            applied = [:]
            applyPlan()
            focusEngineChoice()
        case .backAndForth:
            goTo(engine.previousWorkspace)
        case .reload:
            reload()
        case .open(let app):
            openApp(app)
        case .newWindow(let app):
            openNewWindow(app)
        case .scratchpad:
            if engine.toggleScratchpad() {
                applyPlan()
                focusEngineChoice()
            } else {
                pendingScratch = Date()
                return perform(.newWindow(config.scratchpadApp))
            }
        case .moveToScratchpad:
            engine.moveFocusedToScratchpad()
            applyPlan()
            focusEngineChoice()
        case .launcher:
            launcher.show()
        case .appLauncher:
            launcher.show(appsOnly: true)
        case .theme(let name):
            setTheme(name)
        case .themeNext:
            setTheme(Theme.after(theme.name).name)
        case .togglePause:
            togglePaused()
        }
        return true
    }

    // MARK: - Menu bar

    private func setUpMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = MenuTarget.shared      // rebuilt every time it opens
        item.menu = menu
        statusItem = item
        MenuTarget.shared.controller = self
        rebuildMenu(menu)
    }

    /// Workspaces with their windows (click to jump there), then the fixed commands.
    fileprivate func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let target = MenuTarget.shared
        for n in engine.workspaceNumbers {
            let ids = engine.windows(in: n).filter { known[$0] != nil }
            if ids.isEmpty && n != engine.currentWorkspace { continue }
            let current = n == engine.currentWorkspace
            let head = NSMenuItem(title: "Workspace \(n)" + (current ? "  \u{2190} here" : ""), action: nil, keyEquivalent: "")
            head.isEnabled = false
            head.attributedTitle = NSAttributedString(string: head.title,
                attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)])
            menu.addItem(head)
            if ids.isEmpty {
                let none = NSMenuItem(title: "no windows", action: nil, keyEquivalent: "")
                none.isEnabled = false
                none.indentationLevel = 1
                menu.addItem(none)
            }
            for id in ids {
                guard let w = known[id] else { continue }
                let app = NSRunningApplication(processIdentifier: w.pid)?.localizedName ?? w.bundleID
                let title = Windows.title(of: w.element) ?? ""
                var text = title.isEmpty ? app : "\(app) \u{2013} \(title)"
                if text.count > 60 { text = String(text.prefix(59)) + "\u{2026}" }
                let entry = NSMenuItem(title: text, action: #selector(MenuTarget.selectWindow(_:)), keyEquivalent: "")
                entry.target = target
                entry.representedObject = Int(id)
                entry.indentationLevel = 1
                if id == engine.focused { entry.state = .on }
                menu.addItem(entry)
            }
        }
        let pad = engine.scratchpadWindows.filter { known[$0] != nil }
        if !pad.isEmpty {
            let head = NSMenuItem(title: "Scratchpad", action: nil, keyEquivalent: "")
            head.isEnabled = false
            head.attributedTitle = NSAttributedString(string: head.title,
                attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)])
            menu.addItem(head)
            for id in pad {
                guard let w = known[id] else { continue }
                let app = NSRunningApplication(processIdentifier: w.pid)?.localizedName ?? w.bundleID
                let title = Windows.title(of: w.element) ?? ""
                var text = title.isEmpty ? app : "\(app) \u{2013} \(title)"
                if text.count > 60 { text = String(text.prefix(59)) + "\u{2026}" }
                let entry = NSMenuItem(title: text, action: #selector(MenuTarget.selectWindow(_:)), keyEquivalent: "")
                entry.target = target
                entry.representedObject = Int(id)
                entry.indentationLevel = 1
                if id == engine.scratchShown { entry.state = .on }
                menu.addItem(entry)
            }
        }
        if !config.systemStatus.isEmpty {
            menu.addItem(NSMenuItem.separator())
            addSystemSection(to: menu)
        }
        menu.addItem(NSMenuItem.separator())
        if secureInput {
            let holder = Spaces.secureInputPID().flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName }
            let hint = NSMenuItem(title: "Hotkeys blocked: secure keyboard entry" + (holder.map { " (\($0))" } ?? ""), action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        menu.addItem(withTitle: "Reload config", action: #selector(MenuTarget.reload), keyEquivalent: "").target = target
        let sp = menu.addItem(withTitle: "Spotlight: applications only", action: #selector(MenuTarget.toggleSpotlight), keyEquivalent: "")
        sp.target = target
        sp.state = spotlightOn ? .on : .off
        let login = menu.addItem(withTitle: "Start at login", action: #selector(MenuTarget.toggleLogin), keyEquivalent: "")
        login.target = target
        login.state = LoginItem.isInstalled ? .on : .off
        menu.addItem(withTitle: "Pause / resume tiling", action: #selector(MenuTarget.pause), keyEquivalent: "").target = target
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit calmtile", action: #selector(MenuTarget.quit), keyEquivalent: "q").target = target
    }

    /// "This Mac": what `systemStatus` shows in the menu bar, in detail.
    private func addSystemSection(to menu: NSMenu) {
        let head = NSMenuItem(title: "This Mac", action: nil, keyEquivalent: "")
        head.isEnabled = false
        head.attributedTitle = NSAttributedString(string: head.title,
            attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)])
        menu.addItem(head)
        for line in systemStats.details() {
            let entry = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            entry.isEnabled = false
            entry.indentationLevel = 1
            menu.addItem(entry)
        }
        let monitor = menu.addItem(withTitle: "Open Activity Monitor", action: #selector(MenuTarget.openActivityMonitor), keyEquivalent: "")
        monitor.target = MenuTarget.shared
        monitor.indentationLevel = 1
    }

    /// A click on the status block: the figures open "This Mac", the workspace calmtile's whole menu.
    private func openStatusMenu(_ part: StatusBlock.Part, at corner: NSPoint) {
        let menu = NSMenu()
        switch part {
        case .system: addSystemSection(to: menu)
        case .workspace: rebuildMenu(menu)
        }
        menu.popUp(positioning: nil, at: corner, in: nil)
    }

    fileprivate func menuSelect(_ id: WindowID) {
        guard known[id] != nil else { return }
        lastAction = CACurrentMediaTime()
        engine.activate(id)
        applyPlan()
        focusEngineChoice()
        updateStackTabs()
        updateBorder()
    }

    fileprivate func menuReload() { reload() }
    fileprivate func menuPause() { togglePaused() }

    private func togglePaused() {
        paused.toggle()
        updateStackTabs()
        updateBackdrop()   // the corner masks go while paused: no tick moves them along with the windows
        updateLauncherKeys()
        updateSpotlight()
        updateGestures()
        updateStatus()
    }

    // MARK: - Spotlight (apps only)

    /// Spotlight is restricted only while tiling is active and the mode is on.
    private func updateSpotlight() {
        if spotlightOn && !paused { SpotlightMode.enableAppsOnly() } else { SpotlightMode.restore() }
    }

    /// The launcher keys also as system hotkeys (they then work during Secure Keyboard Entry), and Spotlight's own
    /// ⌘Space off while calmtile owns that key. Both undone while paused.
    private func updateLauncherKeys() {
        let keys = paused ? [:] : config.table().filter {
            switch $0.value {
            case .launcher, .appLauncher: return true
            default: return false
            }
        }
        if keys[KeyCombo(keyCode: 49, mods: .cmd)] != nil { SpotlightShortcut.disable() } else { SpotlightShortcut.restore() }
        secureKeys.set(keys)
    }

    /// Four-finger gestures are off only while tiling is active and `disableFourFingerGestures` is on.
    private func updateGestures() {
        if config.disableFourFingerGestures && !paused { FourFingerGestures.disable() } else { FourFingerGestures.restore() }
    }

    fileprivate func menuToggleSpotlight() {
        spotlightOn.toggle()
        updateSpotlight()
    }

    /// Restore the system setting however we are asked to stop; a crash is covered by the backup file at next start.
    private var signalSources = [DispatchSourceSignal]()
    private func installTerminationHandlers() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { SpotlightMode.restore(); SpotlightShortcut.restore(); FourFingerGestures.restore(); MenuBarHiding.restore(); exit(0) }
            src.resume()
            signalSources.append(src)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            SpotlightMode.restore()
            SpotlightShortcut.restore()
            FourFingerGestures.restore()
            MenuBarHiding.restore()
        }
    }

    /// Secure Keyboard Entry (Terminal's menu item, password fields, password managers) stops every event tap from
    /// receiving keys; hotkeys silently "do nothing" until it ends. Say so in calmtile's menu and the log (no sign in
    /// the menu bar: it came and went with every password field).
    private func watchSecureInput() {
        let on = IsSecureEventInputEnabled()
        guard on != secureInput else { return }
        secureInput = on
        if on {
            let holder = Spaces.secureInputPID().flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
            Log.write("secure keyboard entry on (\(holder ?? "holder unknown")): no hotkey can be received until it ends")
        } else {
            Log.write("secure keyboard entry off: hotkeys work again")
        }
        updateStatus()
    }

    /// The workspaces for the quiet status block: those that exist (desktops mode), else those in use.
    private func workspaceDots() -> StatusBlock.Dots {
        let cur = engine.currentWorkspace
        let dots = (1...max(cur, config.workspaceCount)).compactMap { n -> StatusBlock.Dots.Dot? in
            let occupied = !engine.windows(in: n).isEmpty
            guard n == cur || (config.useSpaces ? Spaces.exists(n) : occupied) else { return nil }
            return .init(current: n == cur, occupied: occupied)
        }
        return StatusBlock.Dots(dots: dots, free: engine.isFree(cur))
    }

    private func updateStatus() {
        var dotsChanged = false
        if config.menuBarStatusQuiet {
            let dots = workspaceDots()
            dotsChanged = dots != statusBlock.dots
            statusBlock.dots = dots
        }
        // □ instead of ▦ (no grid) while the current workspace is free.
        let title = paused ? "\u{25A6} \u{23F8}"
            : "\(engine.isFree(engine.currentWorkspace) ? "\u{25A1}" : "\u{25A6}") \(engine.currentWorkspace)"
        if statusItem?.button?.title != title {
            statusItem?.button?.title = title
            updateStatusBlock()   // it shows the same text
        } else if dotsChanged {
            updateStatusBlock()
        }
    }

    private func notify(_ text: String) {
        FileHandle.standardError.write((text + "\n").data(using: .utf8)!)
        let alert = NSAlert()
        alert.messageText = "calmtile"
        alert.informativeText = text
        alert.runModal()
    }
}

final class MenuTarget: NSObject, NSMenuDelegate {
    static let shared = MenuTarget()
    weak var controller: Controller?
    func menuNeedsUpdate(_ menu: NSMenu) { controller?.rebuildMenu(menu) }
    @objc func selectWindow(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? Int { controller?.menuSelect(WindowID(id)) }
    }
    @objc func reload() { controller?.menuReload() }
    @objc func pause() { controller?.menuPause() }
    @objc func toggleLogin() { LoginItem.toggle() }
    @objc func toggleSpotlight() { controller?.menuToggleSpotlight() }
    @objc func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
    @objc func quit() { NSApp.terminate(nil) }
}
