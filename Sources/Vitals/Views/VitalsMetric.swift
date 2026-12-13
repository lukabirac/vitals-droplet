//
//  VitalsMetric.swift
//  Vitals
//

import AppKit
import DroppyKit
import SwiftUI

enum VitalsMetric: String, CaseIterable, Identifiable, Sendable {
    case cpu, gpu, memory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        }
    }

    var systemImage: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "square.3.layers.3d"
        case .memory: "memorychip"
        }
    }

    /// One hue per metric, the same on every graph, tile and list.
    var tint: Color {
        switch self {
        case .cpu: Color(red: 1.00, green: 0.42, blue: 0.40)
        case .gpu: Color(red: 0.38, green: 0.70, blue: 1.00)
        case .memory: Color(red: 0.35, green: 0.86, blue: 0.76)
        }
    }

    func value(of point: HistoryPoint) -> Double? {
        switch self {
        case .cpu: point.cpu
        case .gpu: point.gpu
        case .memory: point.mem
        }
    }

    /// The breakdown's heading.
    var listTitle: String {
        switch self {
        case .cpu: "Apps using CPU"
        case .gpu: "Apps using GPU"
        case .memory: "Apps by memory"
        }
    }

    /// Apps worth listing, highest first.
    func ranked(_ apps: [AppUsage]) -> [AppUsage] {
        switch self {
        case .cpu:
            apps.filter { $0.cpu >= 0.1 }.sorted { $0.cpu > $1.cpu }
        case .gpu:
            apps.filter { $0.gpu >= 0.1 }.sorted { $0.gpu > $1.gpu }
        case .memory:
            apps.filter { $0.memory > 0 }.sorted { $0.memory > $1.memory }
        }
    }

    func formattedValue(of app: AppUsage) -> String {
        switch self {
        case .cpu: VitalsFormat.percent(app.cpu / 100, decimals: 1)
        case .gpu: VitalsFormat.percent(app.gpu / 100, decimals: 1)
        case .memory: VitalsFormat.bytes(app.memory)
        }
    }
}

enum VitalsFormat {
    static func percent(_ fraction: Double?, decimals: Int = 0) -> String {
        guard let fraction, fraction.isFinite else { return "–" }
        return String(format: "%.\(decimals)f%%", fraction * 100)
    }

    /// Activity Monitor's units: binary, "6.62 GB", "632.1 MB".
    static func bytes(_ value: UInt64) -> String {
        let gib = Double(value) / 1_073_741_824
        if gib >= 1 { return String(format: "%.2f GB", gib) }
        let mib = Double(value) / 1_048_576
        if mib >= 1 { return String(format: "%.1f MB", mib) }
        return String(format: "%.0f KB", Double(value) / 1024)
    }

    /// "12.6 of 16 GB".
    static func bytesOf(_ used: UInt64, _ total: UInt64) -> String {
        let usedGiB = Double(used) / 1_073_741_824
        let totalGiB = Double(total) / 1_073_741_824
        let totalText = totalGiB.rounded() == totalGiB ? String(format: "%.0f", totalGiB) : String(format: "%.1f", totalGiB)
        return String(format: "%.1f of %@ GB", usedGiB, totalText)
    }
}

/// App icons, looked up once per path.
@MainActor
enum AppIconCache {
    private static var icons: [String: NSImage] = [:]
    private static let generic: NSImage = NSWorkspace.shared.icon(for: .unixExecutable)

    static func icon(for path: String?) -> NSImage {
        guard let path else { return generic }
        if let cached = icons[path] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        if icons.count > 400 { icons.removeAll() }
        icons[path] = icon
        return icon
    }
}

/// The mount's look, with the solo numbers outside a mount (previews).
struct WidgetLook {
    let metrics: DroppyWidgetMetrics
    let foreground: Color
    let usesAdaptiveForegrounds: Bool

    init(_ layout: ShelfWidgetLayout?) {
        metrics = layout?.metrics ?? .single
        foreground = layout?.foreground ?? .white
        usesAdaptiveForegrounds = layout?.usesAdaptiveForegrounds ?? false
    }

    var secondaryForeground: Color { foreground.opacity(0.82) }
}
