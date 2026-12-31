import Darwin
import Foundation
import IOKit
import CalmCore

/// Reads how busy the Mac is every few seconds for `systemStatus`: processor, graphics, memory, disk space. Runs
/// only while something is listed there. Nothing is logged or stored.
final class SystemStats {
    struct Reading: Equatable {
        /// 0 to 1; nil until two readings exist.
        var cpu: Double?
        /// 0 to 1; nil when the graphics driver reports nothing.
        var gpu: Double?
        var memoryUsed: UInt64 = 0
        var memoryPressure = 1
        /// Free space as Finder counts it (what macOS can purge included) and the size of the volume; nil until read.
        var diskFree: Int64?
        var diskTotal: Int64?

        var memoryShare: Double { return Double(memoryUsed) / Double(SystemStats.memoryTotal) }
    }

    static let memoryTotal = ProcessInfo.processInfo.physicalMemory
    static let interval: TimeInterval = 5
    private static let diskInterval: TimeInterval = 60

    private(set) var reading = Reading()
    var onChange: ((Reading) -> Void)?
    private var timer: Timer?
    private var lastTicks: SystemLoad.Ticks?
    private var diskReadAt = Date.distantPast
    /// `mach_host_self` hands out a new port reference on every call, so it is asked once.
    private let host = mach_host_self()

    func setRunning(_ on: Bool) {
        guard on != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        lastTicks = nil
        guard on else { return }
        read()
        let t = Timer(timeInterval: SystemStats.interval, repeats: true) { [weak self] _ in self?.read() }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)   // goes on while a menu is open
        timer = t
    }

    private func read() {
        var r = reading
        if let now = ticks() {
            if let before = lastTicks { r.cpu = SystemLoad.cpuUsage(from: before, to: now) ?? r.cpu }
            lastTicks = now
        }
        r.gpu = SystemLoad.gpuUsage(percentages: gpuPercentages())
        if let used = memoryUsed() { r.memoryUsed = used }
        r.memoryPressure = SystemStats.sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1
        publish(r)
        if Date().timeIntervalSince(diskReadAt) >= SystemStats.diskInterval {
            diskReadAt = Date()
            readDisk()
        }
    }

    private func publish(_ r: Reading) {
        guard r != reading else { return }
        reading = r
        onChange?(r)
    }

    /// Off the main thread: macOS asks another process how much of the space it could purge.
    private func readDisk() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let home = URL(fileURLWithPath: NSHomeDirectory())
            guard let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
                  let free = v.volumeAvailableCapacityForImportantUsage, let total = v.volumeTotalCapacity else { return }
            DispatchQueue.main.async {
                guard let self = self else { return }
                var r = self.reading
                r.diskFree = free
                r.diskTotal = Int64(total)
                self.publish(r)
            }
        }
    }

    private func ticks() -> SystemLoad.Ticks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks   // CPU_STATE_USER, _SYSTEM, _IDLE, _NICE
        return SystemLoad.Ticks(user: t.0, system: t.1, idle: t.2, nice: t.3)
    }

    /// "Device Utilization %" of every graphics processor, as its driver publishes it in the I/O registry.
    private func gpuPercentages() -> [Int] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var out = [Int]()
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any]
            if let share = stats?["Device Utilization %"] as? Int { out.append(share) }
        }
        return out
    }

    private func memoryUsed() -> UInt64? {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return nil }
        return SystemLoad.memoryUsed(internalPages: UInt64(info.internal_page_count), purgeablePages: UInt64(info.purgeable_count),
                                     wiredPages: UInt64(info.wire_count), compressorPages: UInt64(info.compressor_page_count),
                                     pageSize: UInt64(getpagesize()))
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }

    // MARK: - Text

    private static let percentFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .percent
        f.locale = Locale.current
        return f
    }()
    static func percent(_ share: Double) -> String {
        return percentFormatter.string(from: NSNumber(value: share)) ?? "\(Int((share * 100).rounded()))%"
    }
    private static func bytes(_ n: Int64, _ style: ByteCountFormatter.CountStyle) -> String {
        return ByteCountFormatter.string(fromByteCount: n, countStyle: style)
    }
    /// "46 GB", without decimals: the menu bar has little room.
    static func shortDisk(_ n: Int64) -> String { return "\(Int((Double(n) / 1e9).rounded())) GB" }

    /// The lines for calmtile's menu, read when it opens.
    func details() -> [String] {
        let r = reading
        var out = [String]()
        var loads = [Double](repeating: 0, count: 3)
        let load = getloadavg(&loads, 3) > 0 ? String(format: "load %.1f on %d cores", locale: Locale.current, loads[0], ProcessInfo.processInfo.activeProcessorCount) : nil
        out.append((["CPU: " + (r.cpu.map(SystemStats.percent) ?? "\u{2026}")] + [load].compactMap { $0 }).joined(separator: ", "))
        if let gpu = r.gpu { out.append("GPU: " + SystemStats.percent(gpu)) }
        let pressure: String
        switch SystemLoad.memoryLevel(pressure: r.memoryPressure) {
        case .normal: pressure = "normal"
        case .warning: pressure = "high"
        case .critical: pressure = "critical"
        }
        out.append("Memory: \(SystemStats.bytes(Int64(r.memoryUsed), .memory)) of \(SystemStats.bytes(Int64(SystemStats.memoryTotal), .memory)), pressure \(pressure)")
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            out.append("Swap: \(SystemStats.bytes(Int64(swap.xsu_used), .memory))")
        }
        if let free = r.diskFree, let total = r.diskTotal {
            out.append("Disk: \(SystemStats.bytes(free, .file)) free of \(SystemStats.bytes(total, .file))")
        }
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: out.append("Temperature: normal")
        case .fair: out.append("Temperature: slightly raised")
        case .serious: out.append("Temperature: high, macOS slows down")
        case .critical: out.append("Temperature: critical")
        @unknown default: break
        }
        return out
    }
}
