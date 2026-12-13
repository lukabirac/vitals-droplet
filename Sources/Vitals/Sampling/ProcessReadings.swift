//
//  ProcessReadings.swift
//  Vitals
//
//  Per-app usage, the way Activity Monitor groups it: every process inside an
//  .app bundle (renderers, helpers, XPC services) counts toward that app.
//  This is the expensive read, so it only runs while a Vitals widget is on
//  screen.
//

import AppKit
import Darwin
import Foundation
import IOKit

/// One app (or bare process) in the breakdown.
struct AppUsage: Sendable, Identifiable, Equatable {
    /// The bundle path for an app, the executable path (or name) otherwise.
    var id: String
    var name: String
    /// What NSWorkspace draws the icon for, or nil for a generic one.
    var iconPath: String?
    /// Percent of one core, Activity Monitor's convention (can pass 100).
    var cpu: Double
    /// Percent of the GPU's time.
    var gpu: Double
    /// Physical footprint, bytes.
    var memory: UInt64
    /// The app bundle the group belongs to, when it is an app.
    var appBundle: String?
    /// This user's processes in the group, the ones Vitals may stop.
    var pids: [pid_t] = []
    /// Whether the row offers Quit: never Droppy itself, loginwindow or a
    /// system daemon.
    var canQuit = false

    /// Restart is for apps: quit, then open the bundle again.
    var canRestart: Bool { canQuit && appBundle != nil }
}

struct ProcessSnapshot: Sendable, Equatable {
    var apps: [AppUsage]
    var date: Date
    /// False on the first read after a start: CPU and GPU need two reads.
    var hasDeltas: Bool
}

/// Who a process counts toward.
private struct ProcessIdentity {
    var key: String
    var name: String
    var icon: String?
    var appBundle: String?
    /// Stopping it from the notch is off the table (system daemons, the
    /// login session, Droppy itself).
    var isProtected: Bool
}

/// Diffs per-process CPU and GPU time between reads. Confined to the
/// sampler's queue.
final class ProcessReader {
    private var lastCPU: [pid_t: UInt64] = [:]
    private var lastGPU: [pid_t: UInt64] = [:]
    private var lastRead: UInt64?
    private var identityCache: [String: ProcessIdentity] = [:]

    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(max(info.numer, 1)), UInt64(max(info.denom, 1)))
    }()

    func reset() {
        lastCPU.removeAll()
        lastGPU.removeAll()
        lastRead = nil
    }

    /// Reads every process. The first read after a reset has no CPU or GPU
    /// deltas yet; memory is exact from the first.
    func read() -> ProcessSnapshot {
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = lastRead.map { Double(now &- $0) } ?? 0
        lastRead = now

        let gpuTimes = Self.gpuTimes()
        var groups: [String: AppUsage] = [:]
        var nextCPU: [pid_t: UInt64] = [:]
        var nextGPU: [pid_t: UInt64] = [:]
        var nextCache: [String: ProcessIdentity] = [:]
        var appsByName: [String: String]?
        let ownPID = getpid()

        for pid in Self.allPIDs() where pid > 0 {
            var cpuPercent = 0.0
            var footprint: UInt64 = 0
            var readable = false

            var info = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            if status == 0 {
                readable = true
                footprint = info.ri_phys_footprint
                let cpuNanos = (info.ri_user_time &+ info.ri_system_time) &* Self.timebase.numer / Self.timebase.denom
                nextCPU[pid] = cpuNanos
                if elapsed > 0, let before = lastCPU[pid], cpuNanos >= before {
                    cpuPercent = Double(cpuNanos - before) / elapsed * 100
                }
            }

            var gpuPercent = 0.0
            if let gpuNanos = gpuTimes[pid] {
                nextGPU[pid] = gpuNanos
                if elapsed > 0, let before = lastGPU[pid], gpuNanos >= before {
                    gpuPercent = min(Double(gpuNanos - before) / elapsed * 100, 100)
                }
            }

            // Processes we can neither read nor saw on the GPU say nothing.
            guard readable || gpuTimes[pid] != nil else { continue }

            let path = Self.path(of: pid)
            let cacheKey = "\(pid)|\(path ?? "")"
            let identity: ProcessIdentity
            if let cached = identityCache[cacheKey] {
                identity = cached
            } else {
                identity = Self.identify(pid: pid, path: path) {
                    if appsByName == nil { appsByName = Self.runningAppsByName() }
                    return appsByName ?? [:]
                }
            }
            nextCache[cacheKey] = identity

            var group = groups[identity.key] ?? AppUsage(
                id: identity.key, name: identity.name, iconPath: identity.icon,
                cpu: 0, gpu: 0, memory: 0, appBundle: identity.appBundle,
                canQuit: !identity.isProtected
            )
            group.cpu += cpuPercent
            group.gpu += gpuPercent
            group.memory += footprint
            if readable { group.pids.append(pid) }
            if pid == ownPID || identity.isProtected { group.canQuit = false }
            groups[identity.key] = group
        }

        lastCPU = nextCPU
        lastGPU = nextGPU
        // Only processes still alive stay cached, so a reused pid is looked up afresh.
        identityCache = nextCache
        let apps = groups.values.map { app -> AppUsage in
            var app = app
            if app.pids.isEmpty { app.canQuit = false }
            return app
        }
        return ProcessSnapshot(apps: apps, date: Date(), hasDeltas: elapsed > 0)
    }

    // MARK: Identity

    private static func identify(pid: pid_t, path: String?, appsByName: () -> [String: String]) -> ProcessIdentity {
        if let path, let bundle = outermostApp(in: path) {
            return appIdentity(bundle)
        }

        // An XPC helper with no app around it (WebKit's web content, GPU
        // and networking processes above all) is named by LaunchServices
        // after the app it works for: "Artemis Web Content". That name is
        // public, so the helper is counted toward its app.
        if let display = NSRunningApplication(processIdentifier: pid)?.localizedName, !display.isEmpty {
            if let owner = ownerName(fromHelperName: display) {
                if let bundle = appsByName()[owner] {
                    return appIdentity(bundle)
                }
                return ProcessIdentity(key: "owner:\(owner)", name: owner, icon: nil, appBundle: nil, isProtected: true)
            }
            if let path, path.contains(".xpc/") || path.contains("/XPCServices/") {
                return ProcessIdentity(key: "lsname:\(display)", name: display, icon: nil, appBundle: nil, isProtected: true)
            }
        }

        if let path {
            let name = (path as NSString).lastPathComponent
            return ProcessIdentity(key: path, name: name, icon: path, appBundle: nil, isProtected: isSystemPath(path))
        }
        let name = processName(of: pid) ?? "Process \(pid)"
        return ProcessIdentity(key: "name:\(name)", name: name, icon: nil, appBundle: nil, isProtected: true)
    }

    private static func appIdentity(_ bundle: String) -> ProcessIdentity {
        let display = FileManager.default.displayName(atPath: bundle)
        let name = display.hasSuffix(".app") ? String(display.dropLast(4)) : display
        let file = (bundle as NSString).lastPathComponent
        return ProcessIdentity(key: bundle, name: name, icon: bundle, appBundle: bundle,
                               isProtected: protectedApps.contains(file))
    }

    /// Apps whose Quit button would end the session or leave the Mac broken.
    private static let protectedApps: Set<String> = ["loginwindow.app"]

    /// "Artemis Web Content (Prewarmed)" → "Artemis". Web extensions keep
    /// their own name, since any browser could be hosting them.
    private static func ownerName(fromHelperName name: String) -> String? {
        let suffixes = [" Web Content", " Graphics and Media", " Networking", " Web Inspector"]
        for suffix in suffixes {
            if let range = name.range(of: suffix) {
                let owner = String(name[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                return owner.isEmpty ? nil : owner
            }
        }
        return nil
    }

    /// Running apps by the name they show, to their bundle path.
    private static func runningAppsByName() -> [String: String] {
        var result: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let name = app.localizedName, let path = app.bundleURL?.path, path.hasSuffix(".app") else { continue }
            if result[name] == nil || app.activationPolicy == .regular { result[name] = path }
        }
        return result
    }

    private static func isSystemPath(_ path: String) -> Bool {
        ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/Apple/", "/private/"].contains { path.hasPrefix($0) }
    }

    /// `/Applications/Aside.app/Contents/Frameworks/…/Helper.app/…` → `/Applications/Aside.app`.
    private static func outermostApp(in path: String) -> String? {
        guard let range = path.range(of: ".app/") else {
            return path.hasSuffix(".app") ? path : nil
        }
        return String(path[..<range.lowerBound]) + ".app"
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func processName(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func allPIDs() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard count > 0 else { return [] }
        return Array(pids.prefix(Int(count)))
    }

    // MARK: GPU time per process

    /// Accumulated GPU nanoseconds per pid, from the accelerator's user
    /// clients in the IORegistry (`IOUserClientCreator` and `AppUsage`).
    private static func gpuTimes() -> [pid_t: UInt64] {
        var result: [pid_t: UInt64] = [:]
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return result
        }
        defer { IOObjectRelease(iterator) }
        var accelerator = IOIteratorNext(iterator)
        while accelerator != 0 {
            var children: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children) == KERN_SUCCESS {
                var child = IOIteratorNext(children)
                while child != 0 {
                    if let creator = property(child, "IOUserClientCreator") as? String,
                       let pid = pidFromCreator(creator),
                       let usage = property(child, "AppUsage") as? [[String: Any]] {
                        var total: UInt64 = 0
                        for entry in usage {
                            if let time = entry["accumulatedGPUTime"] as? NSNumber {
                                total &+= time.uint64Value
                            }
                        }
                        if total > 0 { result[pid, default: 0] &+= total }
                    }
                    IOObjectRelease(child)
                    child = IOIteratorNext(children)
                }
                IOObjectRelease(children)
            }
            IOObjectRelease(accelerator)
            accelerator = IOIteratorNext(iterator)
        }
        return result
    }

    /// `"pid 426, WindowServer"` → 426.
    private static func pidFromCreator(_ creator: String) -> pid_t? {
        guard creator.hasPrefix("pid ") else { return nil }
        let digits = creator.dropFirst(4).prefix { $0.isNumber }
        return pid_t(digits)
    }
}
