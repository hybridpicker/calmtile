/// macOS's two menu bar preferences that calmtile overrides, and the bookkeeping of the user's own values: which
/// keys to write now and what the backup holds afterwards. No AppKit; `MenuBarHiding` reads and writes.
public enum MenuBarSettings {
    /// "Automatically hide and show the menu bar"; true hides it.
    public static let hideKey = "_HIHideMenuBar"
    /// "Show menu bar in full screen"; true keeps a black menu bar over an app in full screen (a video, a
    /// presentation).
    public static let fullscreenKey = "AppleMenuBarVisibleInFullscreen"

    /// The values calmtile wants now. `hideBar`: the menu bar hides everywhere (while mirrored), which takes the
    /// full-screen one with it. `hideInFullscreen`: only the one over apps in full screen goes.
    public static func wanted(hideBar: Bool, hideInFullscreen: Bool) -> [String: Bool] {
        var w = [String: Bool]()
        if hideBar { w[hideKey] = true }
        if hideBar || hideInFullscreen { w[fullscreenKey] = false }
        return w
    }

    public struct Step: Equatable {
        /// Preferences to set; nil removes the key (it was not set before).
        public var write: [String: Bool?]
        /// The backup afterwards: key -> the user's own value, nil when the key was not set.
        public var saved: [String: Bool?]
    }

    /// From what is wanted, what the preferences say and what the backup already holds. A key that already has the
    /// wanted value is the user's own and left alone; a key in the backup is ours and not written twice; a key no
    /// longer wanted gets the user's value back and leaves the backup.
    public static func step(wanted: [String: Bool], current: [String: Bool], saved: [String: Bool?]) -> Step {
        var write = [String: Bool?]()
        var out = saved
        for (key, value) in wanted where saved.index(forKey: key) == nil && current[key] != value {
            out.updateValue(current[key], forKey: key)
            write.updateValue(value, forKey: key)
        }
        for (key, original) in saved where wanted[key] == nil {
            write.updateValue(original, forKey: key)
            out.removeValue(forKey: key)
        }
        return Step(write: write, saved: out)
    }
}
