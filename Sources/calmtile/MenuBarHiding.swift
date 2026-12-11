import AppKit

/// Hides macOS's menu bar while the screen is mirrored (`hideMenuBarWhenMirrored`), the same switch as System
/// Settings > Control Centre > "Automatically hide and show the menu bar", and puts the user's own value back
/// afterwards. A system setting, so the original is saved first in ~/.config/calmtile/menubar-backup.plist; a backup
/// that exists is never overwritten and is restored at the next start after a crash.
enum MenuBarHiding {
    /// (key, value while mirrored): "Automatically hide and show the menu bar", and "Show menu bar in full screen",
    /// which otherwise keeps a black menu bar over an app in full screen (Chrome, a presentation).
    private static let targets: [(key: String, hidden: Bool)] = [("_HIHideMenuBar", true), ("AppleMenuBarVisibleInFullscreen", false)]

    static var backupPath: String {
        return NSString(string: "~/.config/calmtile/menubar-backup.plist").expandingTildeInPath
    }

    static var hasBackup: Bool { return FileManager.default.fileExists(atPath: backupPath) }

    /// calmtile has hidden the menu bar. A running app is not told that the usable area grew when the menu bar is
    /// set to hide (only the other way round), so `Screens.monitors` takes the full height while this is set.
    private(set) static var active = hasBackup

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

    /// Hide the menu bar, also in full screen. Settings that are already so are the user's and left alone. Idempotent.
    static func hide() {
        guard !hasBackup else { active = true; return }
        let change = targets.filter { read($0.key) != $0.hidden }
        guard !change.isEmpty else { return }
        // key -> original value; a key that was not set is left out and removed again on restore.
        var saved = [String: Any]()
        for t in change { if let v = read(t.key) { saved[t.key] = v } }
        saved["changed"] = change.map { $0.key }
        do {
            try FileManager.default.createDirectory(atPath: (backupPath as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: saved, format: .xml, options: 0)
            try data.write(to: URL(fileURLWithPath: backupPath), options: .atomic)
        } catch {
            Log.write("menu bar: cannot write backup, leaving it alone")
            return
        }
        write(Dictionary(uniqueKeysWithValues: change.map { ($0.key, Optional($0.hidden)) }))
        active = true
        Log.write("menu bar: hidden while mirrored")
    }

    /// Put the original values back and drop the backup.
    static func restore() {
        guard hasBackup else { return }
        guard let data = FileManager.default.contents(atPath: backupPath),
              let saved = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              let changed = saved["changed"] as? [String] else {
            Log.write("menu bar: backup unreadable, kept at \(backupPath)")
            return
        }
        write(Dictionary(uniqueKeysWithValues: changed.map { ($0, saved[$0] as? Bool) }))
        try? FileManager.default.removeItem(atPath: backupPath)
        active = false
        Log.write("menu bar: restored")
    }
}
