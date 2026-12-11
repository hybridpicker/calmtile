import AppKit

/// Hides macOS's menu bar while the screen is mirrored (`hideMenuBarWhenMirrored`), the same switch as System
/// Settings > Control Centre > "Automatically hide and show the menu bar", and puts the user's own value back
/// afterwards. A system setting, so the original is saved first in ~/.config/calmtile/menubar-backup.plist; a backup
/// that exists is never overwritten and is restored at the next start after a crash.
enum MenuBarHiding {
    private static let key = "_HIHideMenuBar" as CFString

    static var backupPath: String {
        return NSString(string: "~/.config/calmtile/menubar-backup.plist").expandingTildeInPath
    }

    static var hasBackup: Bool { return FileManager.default.fileExists(atPath: backupPath) }

    /// calmtile has hidden the menu bar. A running app is not told that the usable area grew when the menu bar is
    /// set to hide (only the other way round), so `Screens.monitors` takes the full height while this is set.
    private(set) static var active = hasBackup

    private static func current() -> Bool? {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return (CFPreferencesCopyAppValue(key, kCFPreferencesAnyApplication) as? NSNumber)?.boolValue
    }

    private static func set(_ value: Bool?) {
        CFPreferencesSetAppValue(key, value.map { $0 as CFPropertyList }, kCFPreferencesAnyApplication)
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        // What System Settings sends: the window server picks the new value up at once.
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name("AppleInterfaceMenuBarHidingChangedNotification"), object: nil, userInfo: nil,
            deliverImmediately: true)
    }

    /// Hide the menu bar unless it already hides (then it is the user's choice and left alone). Idempotent.
    static func hide() {
        guard !hasBackup else { active = true; return }
        let original = current()
        guard original != true else { return }
        // "set": whether the key existed; an unset key is removed again on restore.
        let saved: [String: Any] = original.map { ["set": true, "value": $0] } ?? ["set": false]
        do {
            try FileManager.default.createDirectory(atPath: (backupPath as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: saved, format: .xml, options: 0)
            try data.write(to: URL(fileURLWithPath: backupPath), options: .atomic)
        } catch {
            Log.write("menu bar: cannot write backup, leaving it alone")
            return
        }
        set(true)
        active = true
        Log.write("menu bar: hidden while mirrored")
    }

    /// Put the original value back and drop the backup.
    static func restore() {
        guard hasBackup else { return }
        guard let data = FileManager.default.contents(atPath: backupPath),
              let saved = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any] else {
            Log.write("menu bar: backup unreadable, kept at \(backupPath)")
            return
        }
        set((saved["set"] as? Bool) == true ? (saved["value"] as? Bool ?? false) : nil)
        try? FileManager.default.removeItem(atPath: backupPath)
        active = false
        Log.write("menu bar: restored")
    }
}
