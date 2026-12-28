import AppKit
import CalmCore

/// What calmtile remembers from one run to the next, in ~/.config/calmtile: the minimum sizes of apps and the arrangement
/// of the windows. Bundle ids, window numbers and sizes only, never a title.
enum Memory {
    private static let folder = NSString(string: "~/.config/calmtile").expandingTildeInPath
    private static let minimumsFile = folder + "/min-sizes.json"
    private static let layoutFile = folder + "/layout.json"

    private struct LayoutFile: Codable {
        /// Window numbers start over with every login of the window server; the owners tell.
        var owners: [WindowID: Int32]
        var layout: SavedLayout
    }

    static func minimums() -> AppMinimums {
        return read(AppMinimums.self, minimumsFile) ?? AppMinimums()
    }

    static func save(_ m: AppMinimums) { write(m, minimumsFile) }

    /// The arrangement of the last run, as far as its windows still exist and belong to the same process.
    static func layout() -> SavedLayout {
        guard let file = read(LayoutFile.self, layoutFile) else { return SavedLayout() }
        let now = owners()
        return file.layout.keeping { now[$0] != nil && now[$0] == file.owners[$0] }
    }

    static func save(_ layout: SavedLayout) {
        let ids = Set(layout.windows)
        write(LayoutFile(owners: owners().filter { ids.contains($0.key) }, layout: layout), layoutFile)
    }

    /// Every window of the login session, on every desktop, with the process it belongs to.
    private static func owners() -> [WindowID: Int32] {
        guard let raw = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID),
              let list = (raw as NSArray) as? [[String: Any]] else { return [:] }
        var out = [WindowID: Int32]()
        for w in list {
            if let id = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int {
                out[WindowID(id)] = Int32(pid)
            }
        }
        return out
    }

    private static func read<T: Decodable>(_ type: T.Type, _ path: String) -> T? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        do { return try JSONDecoder().decode(type, from: data) } catch {
            Log.write("\((path as NSString).lastPathComponent) is not readable, starting without it")
            return nil
        }
    }

    private static func write<T: Encodable>(_ value: T, _ path: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}
