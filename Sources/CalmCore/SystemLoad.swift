/// The figures behind `systemStatus` (how busy the Mac is), worked out from the kernel's raw counters.
public enum SystemLoad {
    /// How a figure is drawn: as it is, in a warning colour, or in the colour for something that needs attention now.
    public enum Level: Equatable { case normal, warning, critical }

    /// What `systemStatus` may list, in the order it is drawn.
    public enum Item: String, CaseIterable { case cpu, gpu, memory, disk }

    /// The processor's tick counters since boot, over all cores. They are 32 bits wide and wrap around.
    public struct Ticks: Equatable {
        public var user, system, idle, nice: UInt32
        public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
            self.user = user
            self.system = system
            self.idle = idle
            self.nice = nice
        }
    }

    /// Share of all cores in use between two readings, 0 to 1; nil when no time has passed.
    public static func cpuUsage(from a: Ticks, to b: Ticks) -> Double? {
        let idle = Double(b.idle &- a.idle)
        let busy = Double(b.user &- a.user) + Double(b.system &- a.system) + Double(b.nice &- a.nice)
        return busy + idle > 0 ? busy / (busy + idle) : nil
    }

    /// Activity Monitor's "Memory Used": the apps' own memory, wired and compressed memory, without file caches.
    public static func memoryUsed(internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64,
                                  compressorPages: UInt64, pageSize: UInt64) -> UInt64 {
        let app = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        return (app + wiredPages + compressorPages) * pageSize
    }

    public static func cpuLevel(_ usage: Double) -> Level { return usage >= 0.9 ? .warning : .normal }

    /// The busiest graphics processor, 0 to 1, from the drivers' percentages; nil when none reports one.
    public static func gpuUsage(percentages: [Int]) -> Double? {
        return percentages.max().map { Double(min(100, max(0, $0))) / 100 }
    }

    public static func gpuLevel(_ usage: Double) -> Level { return usage >= 0.9 ? .warning : .normal }

    /// From the kernel's memory pressure (1 normal, 2 warning, 4 critical), not from the share in use: macOS fills
    /// the memory on purpose, so a high share alone says nothing.
    public static func memoryLevel(pressure: Int) -> Level {
        return pressure >= 4 ? .critical : pressure >= 2 ? .warning : .normal
    }

    /// The battery warns from 20 %, as macOS does; nothing to do while it charges.
    public static func batteryLevel(percent: Int, charging: Bool) -> Level {
        return charging ? .normal : percent <= 10 ? .critical : percent <= 20 ? .warning : .normal
    }

    public static func diskLevel(free: Int64, total: Int64) -> Level {
        guard total > 0 else { return .normal }
        let share = Double(free) / Double(total)
        return share < 0.05 ? .critical : share < 0.1 ? .warning : .normal
    }
}
