//
//  VitalsMonitor.swift
//  Vitals
//
//  Keeps the history every graph draws. Sampling starts when the droplet
//  activates, not when the shelf opens, and the last window is written to
//  the droplet's container so the graphs are full even right after Droppy
//  relaunches. The per-app breakdown, the only costly read, runs only while
//  a Vitals widget is on screen.
//

import Combine
import Foundation

@MainActor
final class VitalsMonitor: ObservableObject {
    /// Seconds between samples.
    nonisolated static let interval: TimeInterval = 2
    /// How much history each graph shows.
    nonisolated static let window: TimeInterval = 5 * 60

    @Published private(set) var history: [HistoryPoint] = []
    @Published private(set) var detail = SystemDetail()
    @Published private(set) var processes: ProcessSnapshot?

    private let engine = SamplerEngine()
    private var historyURL: URL?
    private var isRunning = false
    private var processWatchers = 0
    private var ticksSinceSave = 0

    // MARK: Lifecycle

    func start(containerDirectory: URL) {
        guard !isRunning else { return }
        isRunning = true
        let url = containerDirectory.appendingPathComponent("history.json")
        historyURL = url

        engine.loadHistory(from: url) { [weak self] saved in
            Task { @MainActor in self?.merge(saved: saved) }
        }
        engine.start(interval: Self.interval) { [weak self] point, detail in
            Task { @MainActor in self?.receive(point, detail) }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        engine.stopProcesses()
        engine.stop()
        processWatchers = 0
        save()
    }

    // MARK: The breakdown, only while visible

    /// A widget came on screen. Balanced by `endWatchingProcesses()`.
    func beginWatchingProcesses() {
        processWatchers += 1
        guard processWatchers == 1, isRunning else { return }
        engine.startProcesses(interval: Self.interval) { [weak self] snapshot in
            Task { @MainActor in
                guard let self, self.processWatchers > 0 else { return }
                self.processes = snapshot
            }
        }
    }

    func endWatchingProcesses() {
        processWatchers = max(processWatchers - 1, 0)
        guard processWatchers == 0 else { return }
        engine.stopProcesses()
    }

    // MARK: Samples

    var latest: HistoryPoint? { history.last }

    private func receive(_ point: HistoryPoint, _ detail: SystemDetail) {
        guard isRunning else { return }
        var next = history
        next.append(point)
        let cutoff = point.t - Self.window - Self.interval
        if let firstKept = next.firstIndex(where: { $0.t >= cutoff }), firstKept > 0 {
            next.removeFirst(firstKept)
        }
        history = next
        if self.detail != detail { self.detail = detail }

        ticksSinceSave += 1
        if ticksSinceSave >= 15 { save() }
    }

    /// Saved points go in front of anything sampled since launch.
    private func merge(saved: [HistoryPoint]) {
        let now = Date().timeIntervalSinceReferenceDate
        let firstLive = history.first?.t ?? .infinity
        let older = saved.filter { $0.t >= now - Self.window - Self.interval && $0.t < firstLive }
        guard !older.isEmpty else { return }
        history = older + history
    }

    private func save() {
        ticksSinceSave = 0
        guard let historyURL, !history.isEmpty else { return }
        engine.saveHistory(history, to: historyURL)
    }
}

// MARK: - Engine

/// Owns the timers and every reader. Everything it holds is touched only on
/// its own serial queue, never on the main actor or Swift's cooperative pool.
final class SamplerEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.vitals.sampler", qos: .utility)
    private var systemTimer: DispatchSourceTimer?
    private var processTimer: DispatchSourceTimer?
    private var lastTicks: CPUTicks?
    private let processReader = ProcessReader()

    func start(interval: TimeInterval, onSample: @escaping @Sendable (HistoryPoint, SystemDetail) -> Void) {
        queue.async { [self] in
            systemTimer?.cancel()
            lastTicks = CPUTicks.read()
            let timer = DispatchSource.makeTimerSource(queue: queue)
            // The first sample half a second in, so a fresh history starts at once.
            timer.schedule(deadline: .now() + 0.5, repeating: interval, leeway: .milliseconds(250))
            timer.setEventHandler { [weak self] in
                guard let self, let sample = self.sampleSystem() else { return }
                onSample(sample.0, sample.1)
            }
            systemTimer = timer
            timer.resume()
        }
    }

    func stop() {
        queue.async { [self] in
            systemTimer?.cancel()
            systemTimer = nil
            lastTicks = nil
        }
    }

    func startProcesses(interval: TimeInterval, onSnapshot: @escaping @Sendable (ProcessSnapshot) -> Void) {
        queue.async { [self] in
            processTimer?.cancel()
            processReader.reset()
            // Memory is exact on the first read; CPU and GPU need a second
            // one, so it comes after a short baseline.
            onSnapshot(processReader.read())
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.6, repeating: interval, leeway: .milliseconds(250))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                onSnapshot(self.processReader.read())
            }
            processTimer = timer
            timer.resume()
        }
    }

    func stopProcesses() {
        queue.async { [self] in
            processTimer?.cancel()
            processTimer = nil
            processReader.reset()
        }
    }

    // MARK: Persistence, on the queue

    func loadHistory(from url: URL, completion: @escaping @Sendable ([HistoryPoint]) -> Void) {
        queue.async {
            guard let data = try? Data(contentsOf: url),
                  let points = try? JSONDecoder().decode([HistoryPoint].self, from: data) else { return }
            completion(points)
        }
    }

    func saveHistory(_ points: [HistoryPoint], to url: URL) {
        queue.async {
            guard let data = try? JSONEncoder().encode(points) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: One system sample

    private func sampleSystem() -> (HistoryPoint, SystemDetail)? {
        guard let ticks = CPUTicks.read() else { return nil }
        defer { lastTicks = ticks }
        guard let previous = lastTicks else { return nil }
        let cpu = ticks.load(since: previous)
        let gpu = GPUReading.read()
        let memory = MemoryReading.read()
        let cores = CoreLayout.counts

        var detail = SystemDetail()
        detail.cpuUser = cpu.user
        detail.cpuSystem = cpu.system
        detail.coreLoads = cpu.cores
        detail.performanceCores = cores.performance
        detail.efficiencyCores = cores.efficiency
        detail.gpuDevice = gpu.device
        detail.gpuRenderer = gpu.renderer
        detail.gpuTiler = gpu.tiler
        detail.gpuName = gpu.name
        detail.memTotal = memory.total
        detail.memUsed = memory.used
        detail.appMemory = memory.appMemory
        detail.wired = memory.wired
        detail.compressed = memory.compressed
        detail.cachedFiles = memory.cachedFiles
        detail.swapUsed = memory.swapUsed
        detail.swapTotal = memory.swapTotal
        detail.pressureLevel = memory.pressureLevel

        let point = HistoryPoint(
            t: Date().timeIntervalSinceReferenceDate,
            cpu: min(max(cpu.total, 0), 1),
            gpu: gpu.device,
            mem: memory.total > 0 ? Double(memory.used) / Double(memory.total) : 0
        )
        return (point, detail)
    }
}
