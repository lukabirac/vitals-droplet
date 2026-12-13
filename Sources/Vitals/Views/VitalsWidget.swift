//
//  VitalsWidget.swift
//  Vitals
//
//  Alone on the shelf: three tiles, CPU, GPU and memory, each with its graph.
//  Click one and the widget opens its breakdown: the graph larger, what sits
//  behind the number, and the apps responsible. In a row there is room for
//  three lines with a small graph each, and the top three apps behind one.
//

import DroppyKit
import SwiftUI

struct VitalsWidget: View {
    @ObservedObject var droplet: VitalsDroplet
    @ObservedObject var monitor: VitalsMonitor
    @Environment(\.dropletWidgetIsVisible) private var isVisible

    var body: some View {
        DropletWidgetComposition {
            if let metric = droplet.selection {
                SingleDetail(metric: metric, droplet: droplet, monitor: monitor)
                    .transition(DroppyTransition.element)
            } else {
                SingleOverview(droplet: droplet, monitor: monitor)
                    .transition(DroppyTransition.element)
            }
        } split: {
            if let metric = droplet.selection {
                SplitDetail(metric: metric, droplet: droplet, monitor: monitor)
                    .transition(DroppyTransition.element)
            } else {
                SplitOverview(droplet: droplet, monitor: monitor)
                    .transition(DroppyTransition.element)
            }
        }
        // The per-app read is the costly one: it runs only while the widget
        // is on a shelf someone can see, and stops the moment it is not.
        .task(id: isVisible) {
            guard isVisible else { return }
            monitor.beginWatchingProcesses()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
            }
            monitor.endWatchingProcesses()
            // The next open starts on the overview.
            droplet.select(nil)
        }
    }
}

// MARK: - Overview, alone

private struct SingleOverview: View {
    let droplet: VitalsDroplet
    @ObservedObject var monitor: VitalsMonitor
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        let metrics = WidgetLook(layout).metrics
        ShelfWidgetScaffold("Vitals", systemImage: "waveform.path.ecg") {
            HStack(spacing: metrics.controlSpacing) {
                ForEach(VitalsMetric.allCases) { metric in
                    MetricTile(metric: metric, monitor: monitor) {
                        withAnimation(DroppyAnimation.state) { droplet.select(metric) }
                    }
                }
            }
        }
    }
}

private struct MetricTile: View {
    let metric: VitalsMetric
    @ObservedObject var monitor: VitalsMonitor
    let action: () -> Void

    @Environment(\.dropletWidgetLayout) private var layout
    @State private var isHovered = false

    var body: some View {
        let resolved = WidgetLook(layout)
        let metrics = resolved.metrics
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: DroppySpacing.xs) {
                Image(systemName: metric.systemImage)
                    .font(metrics.font(.caption))
                    .foregroundStyle(metric.tint)
                Text(metric.title)
                    .droppyWidgetText(.secondary)
                Spacer(minLength: DroppySpacing.xs)
                Text(VitalsFormat.percent(monitor.latest.flatMap(metric.value(of:))))
                    .font(metrics.font(.title))
                    .monospacedDigit()
                    .foregroundStyle(metric.tint)
                    .contentTransition(.numericText())
            }
            Text(subtitle)
                .droppyWidgetText(.caption)
                .lineLimit(1)
            UsageChart(points: monitor.history, metric: metric)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, DroppySpacing.xs)
        }
        .padding(DroppySpacing.smd)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous)
                .fill(isHovered ? AdaptiveColors.notchSurfaceCardHoverFill : AdaptiveColors.notchSurfaceCardFill)
        }
        .contentShape(RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous))
        .onHover { hovering in
            withAnimation(DroppyAnimation.hover) { isHovered = hovering }
        }
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Shows what is using the \(metric.title)"))
    }

    private var subtitle: String {
        let detail = monitor.detail
        switch metric {
        case .cpu:
            if detail.efficiencyCores > 0 {
                return "\(detail.performanceCores)P · \(detail.efficiencyCores)E cores"
            }
            return "\(detail.coreLoads.count) cores"
        case .gpu:
            return "Renderer \(VitalsFormat.percent(detail.gpuRenderer))"
        case .memory:
            return VitalsFormat.bytesOf(detail.memUsed, detail.memTotal)
        }
    }
}

// MARK: - Breakdown, alone

private struct SingleDetail: View {
    let metric: VitalsMetric
    let droplet: VitalsDroplet
    @ObservedObject var monitor: VitalsMonitor
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        let resolved = WidgetLook(layout)
        let metrics = resolved.metrics
        ShelfWidgetScaffold("Vitals", systemImage: "waveform.path.ecg") {
            Button("Back to overview", systemImage: "xmark") {
                withAnimation(DroppyAnimation.state) { droplet.select(nil) }
            }
            .labelStyle(.iconOnly)
            .help("Back to overview")
        } content: {
            VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
                HStack(spacing: DroppyWashChoiceButtonStyle.spacing) {
                    ForEach(VitalsMetric.allCases) { choice in
                        Button(choice.title) {
                            withAnimation(DroppyAnimation.state) { droplet.select(choice) }
                        }
                        .buttonStyle(DroppyWashChoiceButtonStyle(
                            isSelected: choice == metric,
                            accent: choice.tint,
                            usesAdaptiveForegrounds: resolved.usesAdaptiveForegrounds
                        ))
                    }
                    Spacer(minLength: DroppySpacing.sm)
                    Text("Last 5 minutes")
                        .droppyWidgetText(.caption)
                }

                HStack(alignment: .top, spacing: DroppySpacing.lg) {
                    MetricSummary(metric: metric, monitor: monitor)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    AppList(metric: metric, monitor: monitor, limit: nil)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
    }
}

/// The left half of a breakdown: the figure, the graph and what sits behind
/// the number.
private struct MetricSummary: View {
    let metric: VitalsMetric
    @ObservedObject var monitor: VitalsMonitor
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        let metrics = WidgetLook(layout).metrics
        let detail = monitor.detail
        VStack(alignment: .leading, spacing: DroppySpacing.xsm) {
            HStack(alignment: .firstTextBaseline, spacing: DroppySpacing.sm) {
                Text(VitalsFormat.percent(monitor.latest.flatMap(metric.value(of:))))
                    .font(metrics.font(.figure))
                    .monospacedDigit()
                    .foregroundStyle(metric.tint)
                    .contentTransition(.numericText())
                Text(caption(detail))
                    .droppyWidgetText(.caption)
                    .lineLimit(1)
            }
            UsageChart(points: monitor.history, metric: metric, lineWidth: 1.75)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Group {
                switch metric {
                case .cpu: CoreBars(detail: detail, tint: metric.tint)
                case .gpu: GPUStats(detail: detail)
                case .memory: MemoryStats(detail: detail)
                }
            }
            .padding(.top, metrics.rowSpacing / 2)
        }
    }

    private func caption(_ detail: SystemDetail) -> String {
        switch metric {
        case .cpu:
            "User \(VitalsFormat.percent(detail.cpuUser)) · System \(VitalsFormat.percent(detail.cpuSystem))"
        case .gpu:
            "Device utilisation"
        case .memory:
            VitalsFormat.bytesOf(detail.memUsed, detail.memTotal)
        }
    }
}

/// One bar per core, performance cores first, like Activity Monitor's CPU
/// load window.
private struct CoreBars: View {
    let detail: SystemDetail
    let tint: Color
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        let ink = WidgetLook(layout).foreground
        let efficiency = min(detail.efficiencyCores, detail.coreLoads.count)
        let efficiencyLoads = Array(detail.coreLoads.prefix(efficiency))
        let performanceLoads = Array(detail.coreLoads.dropFirst(efficiency))
        HStack(alignment: .bottom, spacing: DroppySpacing.md) {
            if !performanceLoads.isEmpty {
                cluster(performanceLoads, label: efficiency > 0 ? "Performance ×\(performanceLoads.count)" : "Cores ×\(performanceLoads.count)", ink: ink)
                    .layoutPriority(Double(performanceLoads.count))
            }
            if !efficiencyLoads.isEmpty {
                cluster(efficiencyLoads, label: "Efficiency ×\(efficiencyLoads.count)", ink: ink)
                    .layoutPriority(Double(efficiencyLoads.count))
            }
        }
    }

    private func cluster(_ loads: [Double], label: String, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: DroppySpacing.xs) {
            HStack(alignment: .bottom, spacing: DroppySpacing.xs - 1) {
                ForEach(Array(loads.enumerated()), id: \.offset) { _, load in
                    GeometryReader { proxy in
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: DroppyRadius.micro, style: .continuous)
                                .fill(ink.opacity(0.10))
                            RoundedRectangle(cornerRadius: DroppyRadius.micro, style: .continuous)
                                .fill(tint.opacity(0.35 + 0.65 * min(max(load, 0), 1)))
                                .frame(height: max(proxy.size.height * CGFloat(min(max(load, 0), 1)), 1.5))
                        }
                    }
                    .frame(minWidth: 4, maxWidth: 14)
                }
            }
            .frame(height: 22)
            Text(label)
                .droppyWidgetText(.caption)
                .lineLimit(1)
                .fixedSize()
        }
        .animation(DroppyAnimation.state, value: loads)
    }
}

private struct GPUStats: View {
    let detail: SystemDetail

    var body: some View {
        StatGrid(items: [
            ("Renderer", VitalsFormat.percent(detail.gpuRenderer), nil),
            ("Tiler", VitalsFormat.percent(detail.gpuTiler), nil),
        ])
    }
}

private struct MemoryStats: View {
    let detail: SystemDetail

    var body: some View {
        StatGrid(items: [
            ("Pressure", pressureText, pressureColor),
            ("Compressed", VitalsFormat.bytes(detail.compressed), nil),
            ("Cached files", VitalsFormat.bytes(detail.cachedFiles), nil),
            ("Swap used", VitalsFormat.bytes(detail.swapUsed), nil),
        ])
    }

    private var pressureText: String {
        switch detail.pressureLevel {
        case 4: "Critical"
        case 2: "Warning"
        default: "Normal"
        }
    }

    private var pressureColor: Color {
        switch detail.pressureLevel {
        case 4: Color(red: 1.0, green: 0.36, blue: 0.36)
        case 2: Color(red: 1.0, green: 0.78, blue: 0.30)
        default: Color(red: 0.36, green: 0.86, blue: 0.45)
        }
    }
}

/// Two columns of label and value, the value trailing in monospaced digits.
private struct StatGrid: View {
    let items: [(String, String, Color?)]
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        let metrics = WidgetLook(layout).metrics
        Grid(alignment: .leading, horizontalSpacing: DroppySpacing.lg, verticalSpacing: DroppySpacing.xs) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { index in
                GridRow {
                    cell(items[index], metrics: metrics)
                    if index + 1 < items.count {
                        cell(items[index + 1], metrics: metrics)
                    } else {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    }
                }
            }
        }
    }

    private func cell(_ item: (String, String, Color?), metrics: DroppyWidgetMetrics) -> some View {
        HStack(spacing: DroppySpacing.xs) {
            Text(item.0)
                .droppyWidgetText(.caption)
                .lineLimit(1)
            Spacer(minLength: DroppySpacing.xs)
            if let color = item.2 {
                Circle().fill(color).frame(width: 6, height: 6)
            }
            Text(item.1)
                .font(metrics.font(.secondary))
                .monospacedDigit()
                .foregroundStyle(item.2 ?? WidgetLook(layout).foreground)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - The app list

private struct AppList: View {
    let metric: VitalsMetric
    @ObservedObject var monitor: VitalsMonitor
    /// The rows to show, or nil for all of them in a scrolling list with
    /// Quit and Restart on each row.
    let limit: Int?
    @Environment(\.dropletWidgetLayout) private var layout
    /// Rows waiting on a quit or a restart, with what to say meanwhile.
    @State private var pending: [String: String] = [:]

    var body: some View {
        let resolved = WidgetLook(layout)
        let metrics = resolved.metrics
        let apps = monitor.processes.map { metric.ranked($0.apps) } ?? []
        VStack(alignment: .leading, spacing: DroppySpacing.xs) {
            if limit == nil {
                // In line with the rows, which inset for their hover wash.
                Text(metric.listTitle)
                    .droppyWidgetText(.caption)
                    .padding(.leading, DroppySpacing.xsm)
            }
            if monitor.processes == nil || (metric != .memory && monitor.processes?.hasDeltas == false) {
                placeholder("Measuring…")
            } else if apps.isEmpty {
                placeholder(metric == .memory ? "Nothing to list" : "Nothing busy right now")
            } else if let limit {
                VStack(spacing: metrics.rowSpacing) {
                    ForEach(apps.prefix(limit)) { app in
                        AppRow(app: app, metric: metric, allowsControls: false, pendingLabel: nil, onQuit: {}, onRestart: {})
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(apps.prefix(40)) { app in
                            AppRow(
                                app: app,
                                metric: metric,
                                allowsControls: true,
                                pendingLabel: pending[app.id],
                                onQuit: { quit(app) },
                                onRestart: { restart(app) }
                            )
                        }
                    }
                }
                .scrollIndicators(.never)
                .droppyScrollEdgeFade(.vertical)
            }
        }
        .animation(DroppyAnimation.listChange, value: apps.map(\.id))
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .droppyWidgetText(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func quit(_ app: AppUsage) {
        guard ProcessControl.quit(app) else { return }
        let id = app.id
        withAnimation(DroppyAnimation.state) { pending[id] = "Quitting…" }
        // An app that asks to save, or refuses, comes back to normal.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(12))
            withAnimation(DroppyAnimation.state) { _ = pending.removeValue(forKey: id) }
        }
    }

    private func restart(_ app: AppUsage) {
        let id = app.id
        withAnimation(DroppyAnimation.state) { pending[id] = "Restarting…" }
        // Not tied to the view: the relaunch happens even if the shelf closes.
        Task { @MainActor in
            await ProcessControl.restart(app)
            withAnimation(DroppyAnimation.state) { _ = pending.removeValue(forKey: id) }
        }
    }
}

private struct AppRow: View {
    let app: AppUsage
    let metric: VitalsMetric
    let allowsControls: Bool
    let pendingLabel: String?
    let onQuit: () -> Void
    let onRestart: () -> Void

    @Environment(\.dropletWidgetLayout) private var layout
    @State private var isHovered = false

    var body: some View {
        let resolved = WidgetLook(layout)
        let metrics = resolved.metrics
        let iconSize = metrics.bodyTextSize + 4
        let showsControls = allowsControls && isHovered && app.canQuit && pendingLabel == nil
        HStack(spacing: DroppySpacing.sm) {
            Image(nsImage: AppIconCache.icon(for: app.iconPath))
                .resizable()
                .interpolation(.high)
                .frame(width: iconSize, height: iconSize)
            Text(app.name)
                .font(metrics.font(.body))
                .foregroundStyle(resolved.foreground)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: DroppySpacing.sm)
            ZStack(alignment: .trailing) {
                Text(pendingLabel ?? metric.formattedValue(of: app))
                    .font(metrics.font(pendingLabel == nil ? .body : .caption))
                    .monospacedDigit()
                    .foregroundStyle(resolved.secondaryForeground)
                    .lineLimit(1)
                    .opacity(showsControls ? 0 : 1)
                if allowsControls && app.canQuit {
                    controls(resolved)
                        .opacity(showsControls ? 1 : 0)
                        .allowsHitTesting(showsControls)
                }
            }
        }
        .padding(.horizontal, allowsControls ? DroppySpacing.xsm : 0)
        .frame(maxWidth: .infinity)
        .frame(height: allowsControls ? DroppyWashSize.row + 2 : iconSize + 3)
        .background {
            if allowsControls {
                RoundedRectangle(cornerRadius: DroppyRadius.small, style: .continuous)
                    .fill(isHovered && app.canQuit ? AdaptiveColors.notchSurfaceCardFill : Color.clear)
            }
        }
        .opacity(pendingLabel == nil ? 1 : 0.55)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(DroppyAnimation.hoverQuick) { isHovered = hovering }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("\(app.name), \(metric.formattedValue(of: app))"))
    }

    private func controls(_ look: WidgetLook) -> some View {
        HStack(spacing: DroppySpacing.xs) {
            if app.canRestart {
                Button(action: onRestart) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(DroppyWashCircleButtonStyle(
                    diameter: DroppyWashSize.row,
                    tone: .neutral,
                    usesAdaptiveForegrounds: look.usesAdaptiveForegrounds
                ))
                .help("Restart \(app.name)")
                .accessibilityLabel(Text("Restart \(app.name)"))
            }
            Button(action: onQuit) {
                Image(systemName: "xmark")
            }
            .buttonStyle(DroppyWashCircleButtonStyle(
                diameter: DroppyWashSize.row,
                tone: .neutral,
                usesAdaptiveForegrounds: look.usesAdaptiveForegrounds
            ))
            .help(app.appBundle == nil ? "Stop \(app.name)" : "Quit \(app.name)")
            .accessibilityLabel(Text(app.appBundle == nil ? "Stop \(app.name)" : "Quit \(app.name)"))
        }
    }
}

// MARK: - In a row

private struct SplitOverview: View {
    let droplet: VitalsDroplet
    @ObservedObject var monitor: VitalsMonitor
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        let metrics = WidgetLook(layout).metrics
        ShelfWidgetScaffold("Vitals", systemImage: "waveform.path.ecg") {
            // Each row takes an equal share of whatever height the row of
            // widgets gives, so the three lines spread out and the graphs grow.
            VStack(spacing: metrics.rowSpacing) {
                ForEach(VitalsMetric.allCases) { metric in
                    SplitRow(metric: metric, monitor: monitor)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(DroppyAnimation.state) { droplet.select(metric) }
                        }
                        .accessibilityAddTraits(.isButton)
                }
            }
        }
    }
}

private struct SplitRow: View {
    let metric: VitalsMetric
    @ObservedObject var monitor: VitalsMonitor
    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        let metrics = WidgetLook(layout).metrics
        HStack(spacing: DroppySpacing.sm) {
            // Every label as wide as the widest, so the three graphs line up.
            ZStack(alignment: .leading) {
                Text(VitalsMetric.memory.title).hidden()
                Text(metric.title)
            }
            .droppyWidgetText(.secondary)
            .lineLimit(1)
            .fixedSize()
            UsageChart(points: monitor.history, metric: metric, showsGuides: false, lineWidth: 1.25)
                .frame(maxWidth: .infinity)
                .frame(minHeight: metrics.bodyTextSize + 4, maxHeight: .infinity)
            Text(VitalsFormat.percent(monitor.latest.flatMap(metric.value(of:))))
                .font(metrics.font(.body))
                .monospacedDigit()
                .foregroundStyle(metric.tint)
                .lineLimit(1)
                .frame(minWidth: metrics.bodyTextSize * 3, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SplitDetail: View {
    let metric: VitalsMetric
    let droplet: VitalsDroplet
    @ObservedObject var monitor: VitalsMonitor

    var body: some View {
        ShelfWidgetScaffold(metric.title, systemImage: metric.systemImage) {
            Button("Back to overview", systemImage: "xmark") {
                withAnimation(DroppyAnimation.state) { droplet.select(nil) }
            }
            .labelStyle(.iconOnly)
            .help("Back to overview")
        } content: {
            AppList(metric: metric, monitor: monitor, limit: 3)
        }
    }
}
