/// Whether calmtile's bar (`bar`) is shown, from the config and the displays. While the screen is mirrored (a
/// projector showing the same picture) the bar goes with `hideBarWhenMirrored`, and the tiles take its room.
public enum BarVisibility {
    public static func shown(enabled: Bool, hideWhenMirrored: Bool, mirrored: Bool) -> Bool {
        return enabled && !(hideWhenMirrored && mirrored)
    }

    /// The strip behind the menu bar (`menuBarBackground`) and the status block (`menuBarStatus`) go with the bar
    /// while mirrored: they are the black strip at the top just as much.
    public static func menuBarExtrasShown(hideWhenMirrored: Bool, mirrored: Bool) -> Bool {
        return !(hideWhenMirrored && mirrored)
    }

    /// macOS's own menu bar is set to hide while mirrored (`hideMenuBarWhenMirrored`), and given back otherwise.
    public static func hidesMenuBar(enabled: Bool, mirrored: Bool) -> Bool {
        return enabled && mirrored
    }
}
