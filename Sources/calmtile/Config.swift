import AppKit
import CoreGraphics
import Foundation
import CalmCore

struct Mods: OptionSet, Hashable {
    let rawValue: Int
    static let cmd = Mods(rawValue: 1)
    static let alt = Mods(rawValue: 2)
    static let ctrl = Mods(rawValue: 4)
    static let shift = Mods(rawValue: 8)

    init(rawValue: Int) { self.rawValue = rawValue }

    init(flags: CGEventFlags) {
        var m = Mods()
        if flags.contains(.maskCommand) { m.insert(.cmd) }
        if flags.contains(.maskAlternate) { m.insert(.alt) }
        if flags.contains(.maskControl) { m.insert(.ctrl) }
        if flags.contains(.maskShift) { m.insert(.shift) }
        self = m
    }
}

struct KeyCombo: Hashable {
    let keyCode: Int64
    let mods: Mods
}

enum Action {
    case workspace(Int)
    case moveToWorkspace(Int)
    case focus(Direction)
    case swap(Direction)
    case resize(Direction)
    case resizeSmart(grow: Bool)
    case toggleFloat
    case toggleWorkspaceFree
    case toggleFullscreen
    case toggleSplit
    case balance
    case stackNext
    case close
    case backAndForth
    case moveWorkspaceToMonitor
    case reload
    case togglePause
    case open(String)
    case newWindow(String)
    case launcher
    case appLauncher
    case scratchpad
    case moveToScratchpad
    case theme(String)
    case themeNext

    static func parse(_ s: String) -> Action? {
        let parts = s.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        guard let cmd = parts.first else { return nil }
        let arg = parts.count > 1 ? parts[1] : ""
        switch cmd {
        case "workspace": return Int(arg).map { .workspace($0) }
        case "move-to-workspace": return Int(arg).map { .moveToWorkspace($0) }
        case "focus": return Direction(rawValue: arg).map { .focus($0) }
        case "swap": return Direction(rawValue: arg).map { .swap($0) }
        case "resize": return Direction(rawValue: arg).map { .resize($0) }
        case "resize-grow": return .resizeSmart(grow: true)
        case "resize-shrink": return .resizeSmart(grow: false)
        case "toggle-float": return .toggleFloat
        case "toggle-workspace-float": return .toggleWorkspaceFree
        case "toggle-fullscreen": return .toggleFullscreen
        case "toggle-split": return .toggleSplit
        case "balance": return .balance
        case "stack-next": return .stackNext
        case "close": return .close
        case "back-and-forth": return .backAndForth
        case "move-workspace-to-monitor": return .moveWorkspaceToMonitor
        case "reload": return .reload
        case "pause": return .togglePause
        case "launcher": return .launcher
        case "app-launcher": return .appLauncher
        case "scratchpad": return .scratchpad
        case "move-to-scratchpad": return .moveToScratchpad
        case "theme": return arg.isEmpty ? nil : .theme(arg)
        case "theme-next": return .themeNext
        case "open": return arg.isEmpty ? nil : .open(arg)
        case "new-window": return arg.isEmpty ? nil : .newWindow(arg)
        default: return nil
        }
    }
}

/// Physical (ANSI) key codes, so bindings behave the same on German and US layouts.
let keyCodes: [String: Int64] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
    "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
    "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "equal": 24, "9": 25, "7": 26,
    "minus": 27, "8": 28, "0": 29, "rightbracket": 30, "o": 31, "u": 32, "leftbracket": 33,
    "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "quote": 39, "k": 40, "semicolon": 41,
    "backslash": 42, "comma": 43, "slash": 44, "n": 45, "m": 46, "period": 47, "tab": 48,
    "space": 49, "backtick": 50, "delete": 51, "escape": 53,
    "left": 123, "right": 124, "down": 125, "up": 126,
]

/// "cmd-alt" -> [.cmd, .alt]; nil for an empty or unknown string.
func parseMods(_ s: String) -> Mods? {
    var mods = Mods()
    for part in s.lowercased().split(separator: "-").map(String.init) {
        switch part {
        case "cmd", "super": mods.insert(.cmd)
        case "alt", "opt", "option": mods.insert(.alt)
        case "ctrl", "control": mods.insert(.ctrl)
        case "shift": mods.insert(.shift)
        default: return nil
        }
    }
    return mods.isEmpty ? nil : mods
}

func parseCombo(_ s: String) -> KeyCombo? {
    var mods = Mods()
    var key: Int64?
    for part in s.lowercased().split(separator: "-").map(String.init) {
        switch part {
        case "cmd", "super": mods.insert(.cmd)
        case "alt", "opt", "option": mods.insert(.alt)
        case "ctrl", "control": mods.insert(.ctrl)
        case "shift": mods.insert(.shift)
        default:
            guard let code = keyCodes[part] else { return nil }
            key = code
        }
    }
    guard let k = key, !mods.isEmpty else { return nil }   // bare keys are never grabbed
    return KeyCombo(keyCode: k, mods: mods)
}

struct Config {
    var gap: CGFloat = 4
    var outerGap: CGFloat = 6
    /// Workspaces 1...mainWorkspaces live on the main display, the rest on the second one.
    var mainWorkspaces = 5
    /// Apps whose windows float instead of tiling.
    var floatApps: [String] = [
        "com.apple.systempreferences", "com.apple.calculator", "com.apple.ActivityMonitor",
        "com.apple.archiveutility", "com.apple.PreferencePanes.Preview",
    ]
    /// Apps whose windows cannot be resized but still tile, at their own size: the neighbours make room instead of
    /// the window floating over them (the iOS Simulator).
    var tileFixedApps: [String] = ["com.apple.iphonesimulator"]
    /// Windows of these apps float when their title contains one of the words (secondary windows that are
    /// standard windows: playlists, inspectors, DevTools). Matching is case-insensitive; titles are never logged.
    var floatTitles: [String: [String]] = [
        "org.videolan.vlc": ["Playlist", "Wiedergabeliste", "Media Information", "Medieninformation", "Inspector", "Inspektor", "Controller", "Equalizer", "Effects", "Effekte", "Messages", "Nachrichten"],
        "com.google.Chrome": ["DevTools", "Developer Tools"],
    ]
    /// Apps whose windows are never touched at all (system alert helpers).
    var ignoreApps: [String] = [
        "com.apple.LocalAuthentication.UIAgent", "com.apple.accessibility.universalAccessAuthWarn",
        "com.apple.SecurityAgent", "com.apple.UserNotificationCenter", "com.apple.coreservices.uiagent",
        "com.apple.AuthenticationServices.Helper",
    ]
    /// While one of these apps is frontmost, no hotkey is intercepted (password manager: never touch its input).
    var passthroughApps: [String] = ["com.dashlane.dashlanephonefinal"]
    /// Outline around the focused window; borderWidth 0 turns it off.
    var borderWidth: CGFloat = 3
    var borderRadius: CGFloat = 12
    /// A layer in the theme's background colour under all windows: macOS's rounded window corners then show a dark
    /// seam instead of the wallpaper.
    var backdrop = false
    /// nil: `menuBarBackground` when set, otherwise the theme's background colour.
    var backdropColor: String?
    /// Radius in points of the black corners laid over each tile's corners (for apps that paint their own corner
    /// instead of leaving it see-through); 0: off. Only with `backdrop`.
    var cornerMasks: CGFloat = 0
    /// "#rrggbb": a solid colour behind the menu bar instead of the wallpaper showing through. nil: off.
    var menuBarBackground: String?
    /// calmtile's own status block (workspace, battery, day and time) over the menu bar's status items.
    var menuBarStatus = false
    /// The status block shows only the workspaces as dots, day and time; battery and `systemStatus` when one runs short.
    var menuBarStatusQuiet = false
    /// How busy the Mac is, in the status block and in calmtile's menu: "cpu", "gpu", "memory", "disk". Empty: off.
    var systemStatus: [SystemLoad.Item] = []
    /// A fixed bar along the top of the main display (Omarchy's Waybar): workspaces, day and time, battery.
    /// The tiles start below it.
    var bar = false
    /// The bar goes while the screen is mirrored (a projector showing the same picture); the tiles take its room.
    var hideBarWhenMirrored = true
    /// macOS's menu bar is set to hide while the screen is mirrored, and put back afterwards.
    var hideMenuBarWhenMirrored = true
    /// macOS's "show menu bar in full screen" is off while calmtile runs, and put back on quit: an app in macOS's
    /// own full screen (a video in a browser) then has no black menu bar at the top.
    var hideMenuBarInFullscreen = true
    var barBackground = "#000000"
    var barForeground = "#ffffff"
    var barHeight: CGFloat = 26
    /// Seconds the outline shows when a focus key (⌘← and so on) moves the focus; nothing else shows it.
    /// 0: it stays on the focused window all the time instead.
    var borderFlash: Double = 0.6
    /// nil: use the theme's accent colour.
    var borderColor: String?
    var theme = "catppuccin"
    /// Opened and captured when the scratchpad is toggled while empty (a drop-down terminal).
    var scratchpadApp = "Terminal"
    /// Hold these keys and drag: left button moves, right button resizes. "" turns the mouse off.
    var mouseModifier = "cmd-alt"
    /// Workspace N is the Nth macOS desktop (Space): `⌘N` switches desktops, nothing is parked in a corner.
    var useSpaces = false
    /// Desktops mode: a desktop left without any window is removed (Hyprland: an empty workspace disappears),
    /// through Mission Control, which shows for about a second. `⌘N` creates it again when needed.
    var removeEmptyDesktops = false
    /// Desktops mode: only workspaces 1...desktops exist. `⌘N` and `⌘⌥N` above it are not taken, so the key reaches
    /// the app (⌘6 picks a browser's sixth tab), and no desktop beyond it is created. 1 to 9.
    var desktops = 5
    /// The workspaces the keys and the launcher offer: `desktops` in desktops mode, otherwise all nine.
    var workspaceCount: Int { return useSpaces ? desktops : 9 }
    /// A managed window that enters macOS's own fullscreen is taken out of it again (and tiled), except for the apps
    /// in `fullscreenApps`. Off: native fullscreen windows are left alone.
    var exitFullscreen = true
    /// Browsers and players by default: a video's fullscreen is native fullscreen too, and looks the same as the green
    /// button from outside, so taking the window out would end every video the moment it starts.
    var fullscreenApps: [String] = [
        "com.anthropic.claudefordesktop",
        "com.apple.Safari", "com.google.Chrome", "com.google.Chrome.canary", "org.chromium.Chromium",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
        "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "org.videolan.vlc", "com.colliderli.iina", "com.apple.QuickTimePlayerX", "com.apple.TV",
    ]
    /// A tile is never split below this size; the new window goes to a workspace with room instead.
    var minTileWidth: CGFloat = 420
    var minTileHeight: CGFloat = 280
    /// A window without room for a tile of its own shares the focused one's, with tabs above, instead of making the
    /// others smaller (desktops mode) or opening on another workspace (parked mode).
    var stackWhenFull = false
    /// Spotlight lists applications only while calmtile runs (original categories restored on quit/pause).
    var spotlightAppsOnly = false
    /// The trackpad's four-finger gestures are off while calmtile runs (original values restored on quit/pause).
    var disableFourFingerGestures = false
    var bindings: [String: String] = Config.defaultBindings

    static var defaultBindings: [String: String] = {
        var b = [String: String]()
        for n in 1...9 {
            b["cmd-\(n)"] = "workspace \(n)"
            b["cmd-alt-\(n)"] = "move-to-workspace \(n)"
        }
        for (name, dir) in [("left", "left"), ("right", "right"), ("up", "up"), ("down", "down")] {
            b["ctrl-alt-\(name)"] = "focus \(dir)"
            b["cmd-\(name)"] = "focus \(dir)"   // Omarchy: Super+arrows
            b["ctrl-alt-shift-\(name)"] = "swap \(dir)"
            b["ctrl-alt-cmd-\(name)"] = "resize \(dir)"
        }
        for (k, dir) in [("h", "left"), ("l", "right"), ("k", "up"), ("j", "down")] {
            b["ctrl-alt-\(k)"] = "focus \(dir)"
        }
        // AeroSpace parity (the Option-based keys of ~/.config/aerospace/aerospace.toml)
        for name in ["left", "right", "up", "down"] {
            b["alt-\(name)"] = "focus \(name)"
            b["alt-shift-\(name)"] = "swap \(name)"
        }
        b["alt-h"] = "focus left"
        b["alt-k"] = "focus up"
        b["alt-j"] = "toggle-split"
        b["alt-w"] = "close"
        b["alt-f"] = "toggle-fullscreen"
        b["alt-v"] = "toggle-float"
        b["alt-tab"] = "back-and-forth"
        b["alt-shift-tab"] = "move-workspace-to-monitor"
        b["alt-minus"] = "resize-shrink"
        b["alt-equal"] = "resize-grow"
        b["ctrl-alt-f"] = "toggle-fullscreen"
        b["ctrl-alt-t"] = "toggle-float"
        b["ctrl-cmd-l"] = "toggle-workspace-float"   // Omarchy 4.5: Super+L, a floating workspace
        b["ctrl-alt-s"] = "toggle-split"
        b["ctrl-alt-b"] = "balance"
        b["ctrl-alt-n"] = "stack-next"
        b["ctrl-alt-w"] = "close"
        b["ctrl-alt-tab"] = "back-and-forth"
        b["ctrl-alt-r"] = "reload"
        b["ctrl-alt-p"] = "pause"
        b["cmd-return"] = "open Terminal"
        b["cmd-shift-return"] = "new-window Google Chrome"
        b["ctrl-alt-return"] = "open Terminal"
        b["ctrl-alt-space"] = "launcher"
        b["cmd-space"] = "app-launcher"   // own Spotlight: applications only (takes ⌘Space from Spotlight)
        b["ctrl-alt-q"] = "scratchpad"
        b["ctrl-alt-shift-q"] = "move-to-scratchpad"
        b["ctrl-alt-shift-space"] = "theme-next"
        return b
    }()

    static var path: String {
        return NSString(string: "~/.config/calmtile/config.json").expandingTildeInPath
    }

    /// Every key the config file may hold, with a test for its value and how to name that type in a message.
    private static let keyTypes: [String: ((Any) -> Bool, String)] = {
        let number: ((Any) -> Bool, String) = ({ $0 is NSNumber && CFGetTypeID($0 as CFTypeRef) != CFBooleanGetTypeID() }, "a number")
        let flag: ((Any) -> Bool, String) = ({ $0 is NSNumber && CFGetTypeID($0 as CFTypeRef) == CFBooleanGetTypeID() }, "true or false")
        let text: ((Any) -> Bool, String) = ({ $0 is String }, "a string")
        let list: ((Any) -> Bool, String) = ({ $0 is [String] }, "a list of strings")
        var t = [String: ((Any) -> Bool, String)]()
        for k in ["gap", "outerGap", "mainWorkspaces", "desktops", "minTileWidth", "minTileHeight", "borderWidth", "borderRadius", "borderFlash", "barHeight", "cornerMasks"] { t[k] = number }
        for k in ["useSpaces", "removeEmptyDesktops", "spotlightAppsOnly", "disableFourFingerGestures", "exitFullscreen", "backdrop", "bar", "hideBarWhenMirrored", "hideMenuBarWhenMirrored", "hideMenuBarInFullscreen", "menuBarStatus", "menuBarStatusQuiet", "stackWhenFull"] { t[k] = flag }
        for k in ["borderColor", "backdropColor", "menuBarBackground", "barBackground", "barForeground", "theme", "scratchpadApp", "mouseModifier"] { t[k] = text }
        for k in ["floatApps", "tileFixedApps", "ignoreApps", "passthroughApps", "fullscreenApps", "systemStatus"] { t[k] = list }
        t["floatTitles"] = ({ $0 is [String: [String]] }, "an object of lists of strings")
        t["bindings"] = ({ $0 is [String: String] }, "an object of strings")
        return t
    }()

    /// Defaults, overridden by ~/.config/calmtile/config.json. A binding set to "" removes the default.
    static func load() -> (Config, [String]) {
        var cfg = Config()
        var problems = [String]()
        if let data = FileManager.default.contents(atPath: path) {
            guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return (cfg, ["config.json is not a JSON object - using defaults"])
            }
            // A key that is misspelt or has a value of the wrong type was skipped without a word, so a typo looked
            // like a setting that does nothing. Only the keys that pass are read below (JSON's 1 would otherwise
            // pass for true).
            var obj = [String: Any]()
            for (k, v) in raw.sorted(by: { $0.key < $1.key }) {
                guard let (fits, kind) = Config.keyTypes[k] else { problems.append("unknown key: \(k)"); continue }
                if fits(v) { obj[k] = v } else { problems.append("\(k) must be \(kind) - ignored") }
            }
            if let v = obj["minTileWidth"] as? Double { cfg.minTileWidth = CGFloat(v) }
            if let v = obj["minTileHeight"] as? Double { cfg.minTileHeight = CGFloat(v) }
            if let v = obj["useSpaces"] as? Bool { cfg.useSpaces = v }
            if let v = obj["backdrop"] as? Bool { cfg.backdrop = v }
            if let v = obj["bar"] as? Bool { cfg.bar = v }
            if let v = obj["hideBarWhenMirrored"] as? Bool { cfg.hideBarWhenMirrored = v }
            if let v = obj["hideMenuBarWhenMirrored"] as? Bool { cfg.hideMenuBarWhenMirrored = v }
            if let v = obj["hideMenuBarInFullscreen"] as? Bool { cfg.hideMenuBarInFullscreen = v }
            if let v = obj["menuBarStatus"] as? Bool { cfg.menuBarStatus = v }
            if let v = obj["menuBarStatusQuiet"] as? Bool { cfg.menuBarStatusQuiet = v }
            if let v = obj["stackWhenFull"] as? Bool { cfg.stackWhenFull = v }
            if let v = obj["systemStatus"] as? [String] {
                for name in v where SystemLoad.Item(rawValue: name) == nil {
                    problems.append("unknown entry in systemStatus: \(name) (\(SystemLoad.Item.allCases.map { $0.rawValue }.joined(separator: ", ")))")
                }
                cfg.systemStatus = SystemLoad.Item.allCases.filter { v.contains($0.rawValue) }
            }
            for (key, path) in [("barBackground", \Config.barBackground), ("barForeground", \Config.barForeground)] {
                guard let v = obj[key] as? String else { continue }
                if NSColor(hex: v) == nil { problems.append("\(key) must look like #rrggbb: \(v)") } else { cfg[keyPath: path] = v }
            }
            if let v = obj["cornerMasks"] as? Double {
                if (0...40).contains(v) { cfg.cornerMasks = CGFloat(v) } else { problems.append("cornerMasks must be 0 to 40: \(v)") }
            }
            if let v = obj["barHeight"] as? Double {
                if (16...60).contains(v) { cfg.barHeight = CGFloat(v) } else { problems.append("barHeight must be 16 to 60: \(v)") }
            }
            if let v = obj["removeEmptyDesktops"] as? Bool { cfg.removeEmptyDesktops = v }
            if let v = obj["gap"] as? Double { cfg.gap = CGFloat(v) }
            if let v = obj["outerGap"] as? Double { cfg.outerGap = CGFloat(v) }
            if let v = obj["borderWidth"] as? Double { cfg.borderWidth = CGFloat(v) }
            if let v = obj["borderRadius"] as? Double { cfg.borderRadius = CGFloat(v) }
            if let v = obj["borderFlash"] as? Double { cfg.borderFlash = max(0, v) }
            if let v = obj["borderColor"] as? String {
                if NSColor(hex: v) == nil { problems.append("borderColor must look like #rrggbb: \(v)") } else { cfg.borderColor = v }
            }
            if let v = obj["backdropColor"] as? String {
                if NSColor(hex: v) == nil { problems.append("backdropColor must look like #rrggbb: \(v)") } else { cfg.backdropColor = v }
            }
            if let v = obj["menuBarBackground"] as? String {
                if NSColor(hex: v) == nil { problems.append("menuBarBackground must look like #rrggbb: \(v)") } else { cfg.menuBarBackground = v }
            }
            if let v = obj["scratchpadApp"] as? String, !v.isEmpty { cfg.scratchpadApp = v }
            if let v = obj["theme"] as? String {
                if Theme.named(v) == nil { problems.append("unknown theme: \(v) (\(Theme.all.map { $0.name }.joined(separator: ", ")))") } else { cfg.theme = v }
            }
            if let v = obj["mouseModifier"] as? String {
                if !v.isEmpty && parseMods(v) == nil { problems.append("unknown mouseModifier: \(v)") } else { cfg.mouseModifier = v }
            }
            if let v = obj["spotlightAppsOnly"] as? Bool { cfg.spotlightAppsOnly = v }
            if let v = obj["disableFourFingerGestures"] as? Bool { cfg.disableFourFingerGestures = v }
            if let v = obj["exitFullscreen"] as? Bool { cfg.exitFullscreen = v }
            if let v = obj["fullscreenApps"] as? [String] { cfg.fullscreenApps = v }
            if let v = obj["mainWorkspaces"] as? Int { cfg.mainWorkspaces = v }
            if let v = obj["desktops"] as? Int {
                if (1...9).contains(v) { cfg.desktops = v } else { problems.append("desktops must be 1 to 9: \(v)") }
            }
            if let v = obj["floatApps"] as? [String] { cfg.floatApps = v }
            if let v = obj["tileFixedApps"] as? [String] { cfg.tileFixedApps = v }
            if let v = obj["floatTitles"] as? [String: [String]] { cfg.floatTitles = v }
            if let v = obj["ignoreApps"] as? [String] { cfg.ignoreApps = v }
            if let v = obj["passthroughApps"] as? [String] { cfg.passthroughApps = v }
            if let v = obj["bindings"] as? [String: String] {
                for (k, a) in v {
                    if a.isEmpty { cfg.bindings[k] = nil } else { cfg.bindings[k] = a }
                }
            }
        }
        for (k, a) in cfg.bindings {
            if parseCombo(k) == nil { problems.append("unknown key combination: \(k)") }
            if Action.parse(a) == nil { problems.append("unknown action for \(k): \(a)") }
        }
        return (cfg, problems)
    }

    func table() -> [KeyCombo: Action] {
        var t = [KeyCombo: Action]()
        for (k, a) in bindings {
            guard let c = parseCombo(k), let act = Action.parse(a) else { continue }
            switch act {
            case .workspace(let n), .moveToWorkspace(let n): if n > workspaceCount { continue }
            default: break
            }
            t[c] = act
        }
        return t
    }

    func json() -> String {
        var obj: [String: Any] = [
            "mouseModifier": mouseModifier, "gap": Double(gap), "outerGap": Double(outerGap), "mainWorkspaces": mainWorkspaces, "useSpaces": useSpaces, "removeEmptyDesktops": removeEmptyDesktops, "desktops": desktops,
            "minTileWidth": Double(minTileWidth), "minTileHeight": Double(minTileHeight),
            "borderWidth": Double(borderWidth), "borderRadius": Double(borderRadius), "borderFlash": borderFlash, "backdrop": backdrop, "cornerMasks": Double(cornerMasks), "bar": bar, "hideBarWhenMirrored": hideBarWhenMirrored, "hideMenuBarWhenMirrored": hideMenuBarWhenMirrored, "hideMenuBarInFullscreen": hideMenuBarInFullscreen, "menuBarStatus": menuBarStatus, "menuBarStatusQuiet": menuBarStatusQuiet, "stackWhenFull": stackWhenFull, "systemStatus": systemStatus.map { $0.rawValue }, "barBackground": barBackground, "barForeground": barForeground, "barHeight": Double(barHeight), "theme": theme, "scratchpadApp": scratchpadApp,
            "spotlightAppsOnly": spotlightAppsOnly, "disableFourFingerGestures": disableFourFingerGestures, "exitFullscreen": exitFullscreen, "fullscreenApps": fullscreenApps, "floatApps": floatApps, "tileFixedApps": tileFixedApps, "floatTitles": floatTitles, "ignoreApps": ignoreApps, "passthroughApps": passthroughApps, "bindings": bindings,
        ]
        if let c = borderColor { obj["borderColor"] = c }
        if let c = menuBarBackground { obj["menuBarBackground"] = c }
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
