//
//  SystemReadings.swift
//  Vitals
//
//  The machine-wide counters: CPU ticks per core, the GPU's own utilisation
//  from the IORegistry, and the VM statistics Activity Monitor's Memory tab
//  is built from. Every read here is a cheap syscall or a single registry
//  property, so the background history can afford them on every tick.
//

import Darwin
import Foundation
import IOKit

// MARK: - Values

/// One point of the cached history. Small and Codable so the last window
/// survives a relaunch of Droppy and every graph opens full.
struct HistoryPoint: Codable, Sendable, Equatable {
    /// Seconds since the reference date.
    var t: TimeInterval
    /// Total CPU load, 0...1.
    var cpu: Double
    /// GPU device utilisation, 0...1, or nil when the GPU did not answer.
    var gpu: Double?
    /// Memory used (app + wired + compressed) over physical memory, 0...1.
    var mem: Double
}

/// Everything the detail pages show about the machine right now.
struct SystemDetail: Sendable, Equatable {
    // CPU
    var cpuUser: Double = 0
    var cpuSystem: Double = 0
    /// Load per logical core, 0...1, in the kernel's order.
    var coreLoads: [Double] = []
    var performanceCores = 0
    var efficiencyCores = 0

    // GPU
    var gpuDevice: Double?
    var gpuRenderer: Double?
    var gpuTiler: Double?
    var gpuName: String?

    // Memory, bytes
    var memTotal: UInt64 = 0
    var memUsed: UInt64 = 0
    var appMemory: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cachedFiles: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    /// The kernel's own pressure level: 1 normal, 2 warning, 4 critical.
    var pressureLevel: Int = 1
}

// MARK: - CPU

/// Per-core tick counters, diffed between two reads.
struct CPUTicks {
    /// user, system, idle, nice per core.
    var cores: [(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)]

    static func read() -> CPUTicks? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return nil }
        defer {
            let size = vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), size)
        }
        var cores: [(UInt64, UInt64, UInt64, UInt64)] = []
        cores.reserveCapacity(Int(cpuCount))
        for core in 0..<Int(cpuCount) {
            let base = core * Int(CPU_STATE_MAX)
            // The counters are 32-bit and wrap; read them unsigned.
            let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let system = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            cores.append((user, system, idle, nice))
        }
        return CPUTicks(cores: cores)
    }

    /// Load since `previous`: total, user share, system share and per core.
    func load(since previous: CPUTicks) -> (total: Double, user: Double, system: Double, cores: [Double]) {
        guard previous.cores.count == cores.count else { return (0, 0, 0, []) }
        var totalBusy: UInt64 = 0, totalAll: UInt64 = 0, totalUser: UInt64 = 0, totalSystem: UInt64 = 0
        var perCore: [Double] = []
        perCore.reserveCapacity(cores.count)
        for (now, before) in zip(cores, previous.cores) {
            let user = Self.delta(now.user, before.user) + Self.delta(now.nice, before.nice)
            let system = Self.delta(now.system, before.system)
            let idle = Self.delta(now.idle, before.idle)
            let all = user + system + idle
            perCore.append(all == 0 ? 0 : Double(user + system) / Double(all))
            totalBusy += user + system
            totalUser += user
            totalSystem += system
            totalAll += all
        }
        guard totalAll > 0 else { return (0, 0, 0, perCore) }
        let all = Double(totalAll)
        return (Double(totalBusy) / all, Double(totalUser) / all, Double(totalSystem) / all, perCore)
    }

    private static func delta(_ now: UInt64, _ before: UInt64) -> UInt64 {
        now >= before ? now - before : (now + (1 << 32)) - before
    }
}

enum CoreLayout {
    /// Performance and efficiency core counts. Apple silicon numbers the
    /// efficiency cluster first, so the first `efficiency` cores in the
    /// kernel's order are the efficiency ones.
    static let counts: (performance: Int, efficiency: Int) = {
        let performance = sysctlInt("hw.perflevel0.logicalcpu") ?? 0
        let efficiency = sysctlInt("hw.perflevel1.logicalcpu") ?? 0
        if performance + efficiency == 0 {
            return (sysctlInt("hw.logicalcpu") ?? ProcessInfo.processInfo.activeProcessorCount, 0)
        }
        return (performance, efficiency)
    }()
}

// MARK: - GPU

struct GPUReading {
    var device: Double?
    var renderer: Double?
    var tiler: Double?
    var name: String?

    /// The first accelerator that publishes performance statistics.
    static func read() -> GPUReading {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return GPUReading()
        }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let stats = property(service, "PerformanceStatistics") as? [String: Any] else { continue }
            var reading = GPUReading()
            reading.device = percent(stats["Device Utilization %"])
            reading.renderer = percent(stats["Renderer Utilization %"])
            reading.tiler = percent(stats["Tiler Utilization %"])
            if let model = property(service, "model") as? String {
                reading.name = model
            } else {
                var nameBuffer = [CChar](repeating: 0, count: 128)
                if IORegistryEntryGetName(service, &nameBuffer) == KERN_SUCCESS {
                    reading.name = String(cString: nameBuffer)
                }
            }
            if reading.device != nil { return reading }
        }
        return GPUReading()
    }

    private static func percent(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber else { return nil }
        return min(max(number.doubleValue / 100, 0), 1)
    }
}

/// Reads one registry property, or nil.
func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

// MARK: - Memory

struct MemoryReading {
    var total: UInt64 = 0
    var used: UInt64 = 0
    var appMemory: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cachedFiles: UInt64 = 0
    var swapUsed: UInt64 = 0
    var swapTotal: UInt64 = 0
    var pressureLevel: Int = 1

    static let physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory

    static let pageSize: UInt64 = {
        var size: vm_size_t = 0
        if host_page_size(mach_host_self(), &size) == KERN_SUCCESS, size > 0 { return UInt64(size) }
        return 16_384
    }()

    /// Activity Monitor's arithmetic: Memory Used is app memory (anonymous
    /// pages less purgeable ones) plus wired plus compressed; Cached Files is
    /// file-backed plus purgeable pages.
    static func read() -> MemoryReading {
        var reading = MemoryReading(total: physicalMemory)
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            let page = pageSize
            let anonymous = UInt64(stats.internal_page_count)
            let purgeable = UInt64(stats.purgeable_count)
            reading.appMemory = (anonymous > purgeable ? anonymous - purgeable : 0) * page
            reading.wired = UInt64(stats.wire_count) * page
            reading.compressed = UInt64(stats.compressor_page_count) * page
            reading.cachedFiles = (UInt64(stats.external_page_count) + purgeable) * page
            reading.used = min(reading.appMemory + reading.wired + reading.compressed, reading.total)
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            reading.swapUsed = swap.xsu_used
            reading.swapTotal = swap.xsu_total
        }
        reading.pressureLevel = sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1
        return reading
    }
}

// MARK: - sysctl

func sysctlInt(_ name: String) -> Int? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else {
        var value64: Int64 = 0
        var size64 = MemoryLayout<Int64>.size
        guard sysctlbyname(name, &value64, &size64, nil, 0) == 0 else { return nil }
        return Int(value64)
    }
    return Int(value)
}
