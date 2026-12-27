import AppKit

/// Sets macOS's menu bar preferences, the same switches as System Settings > Control Centre: the menu bar hides
/// while the screen is mirrored (`hideMenuBarWhenMirrored`), and the one over apps in full screen is off while
/// calmtile runs (`hideMenuBarInFullscreen`). The user's own values are put back afterwards. System settings, so
/// the originals are saved first in ~/.config/calmtile/menubar-backup.plist and restored at the next start after
/// a crash. Which keys change when is `MenuBarSettings` (CalmCore).
enum MenuBarHiding {
    private static let keys = [MenuBarSettings.hideKey, MenuBarSettings.fullscreenKey]

    static var backupPath: String {
        return NSString(string: "~/.config/calmtile/menubar-backup.plist").expandingTildeInPath
    }

    static var hasBackup: Bool { return FileManager.default.fileExists(atPath: backupPath) }

    /// calmtile has set the menu bar to hide. A running app is not told that the usable area grew when the menu bar
    /// is set to hide (only the other way round), so `Screens.monitors` takes the full height while this is set.
    private(set) static var active = loadBackup()?.index(forKey: MenuBarSettings.hideKey) != nil

    private static func read(_ key: String) -> Bool? {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return (CFPreferencesCopyAppValue(key as CFString, kCFPreferencesAnyApplication) as? NSNumber)?.boolValue
    }

    private static func write(_ values: [String: Bool?]) {
        for (key, value) in values {
            CFPreferencesSetAppValue(key as CFString, value.map { $0 as CFPropertyList }, kCFPreferencesAnyApplication)
        }
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        // What System Settings sends, one for each key: running apps pick the new values up at once. Without the
        // second, an app already running kept its black menu bar in full screen until it was restarted.
        for name in ["AppleInterfaceMenuBarHidingChangedNotification", "AppleInterfaceFullScreenMenuBarVisibilityChangedNotification"] {
            DistributedNotificationCenter.default().postNotificationName(NSNotification.Name(name), object: nil,
                                                                         userInfo: nil, deliverImmediately: true)
        }
    }

    /// The backup: key -> the user's own value (nil: the key was not set). Empty without a backup file, nil when
    /// the file cannot be read. On disk: the values that were set, and "changed" with every key calmtile wrote.
    private static func loadBackup() -> [String: Bool?]? {
        guard hasBackup else { return [:] }
        guard let data = FileManager.default.contents(atPath: backupPath),
              let plist = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              let changed = plist["changed"] as? [String] else { return nil }
        var saved = [String: Bool?]()
        for key in changed where keys.contains(key) { saved.updateValue(plist[key] as? Bool, forKey: key) }
        return saved
    }

    private static func storeBackup(_ saved: [String: Bool?]) -> Bool {
        if saved.isEmpty {
            try? FileManager.default.removeItem(atPath: backupPath)
            return true
        }
        var plist: [String: Any] = ["changed": saved.keys.sorted()]
        for (key, value) in saved { if let value { plist[key] = value } }
        do {
            try FileManager.default.createDirectory(atPath: (backupPath as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: URL(fileURLWithPath: backupPath), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Bring the preferences to what is wanted now. `hideBar`: the menu bar hides, also in full screen (while
    /// mirrored). `hideInFullscreen`: only the menu bar over apps in full screen goes. Settings that are already so
    /// are the user's and left alone. Idempotent.
    static func apply(hideBar: Bool, hideInFullscreen: Bool) {
        guard let saved = loadBackup() else {
            Log.write("menu bar: backup unreadable, kept at \(backupPath)")
            return
        }
        var current = [String: Bool]()
        for key in keys { if let v = read(key) { current[key] = v } }
        let step = MenuBarSettings.step(wanted: MenuBarSettings.wanted(hideBar: hideBar, hideInFullscreen: hideInFullscreen),
                                        current: current, saved: saved)
        active = step.saved.index(forKey: MenuBarSettings.hideKey) != nil
        guard step.write.count > 0 else { return }
        // The user's values are on disk before a preference changes, and stay there until it is put back.
        guard storeBackup(saved.merging(step.saved) { old, _ in old }) else {
            Log.write("menu bar: cannot write backup, leaving it alone")
            active = saved.index(forKey: MenuBarSettings.hideKey) != nil
            return
        }
        write(step.write)
        _ = storeBackup(step.saved)
        let had = { (key: String) in saved.index(forKey: key) != nil }
        let has = { (key: String) in step.saved.index(forKey: key) != nil }
        if has(MenuBarSettings.hideKey) && !had(MenuBarSettings.hideKey) {
            Log.write("menu bar: hidden while mirrored")
        } else if had(MenuBarSettings.hideKey) && !has(MenuBarSettings.hideKey) || step.saved.isEmpty {
            Log.write("menu bar: restored")
        } else if has(MenuBarSettings.fullscreenKey) && !had(MenuBarSettings.fullscreenKey) {
            Log.write("menu bar: off in full screen")
        }
    }

    /// Put the original values back and drop the backup.
    static func restore() {
        apply(hideBar: false, hideInFullscreen: false)
    }
}
