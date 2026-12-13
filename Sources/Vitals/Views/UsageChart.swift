//
//  UsageChart.swift
//  Vitals
//
//  The history graph: a line over a translucent area, laid out by time
//  across the whole window and anchored at the newest sample, so a full
//  history fills the graph edge to edge. A gap in the history (Droppy was
//  not running) stays a gap instead of a straight line across it.
//

import DroppyKit
import SwiftUI

struct UsageChart: View {
    let points: [HistoryPoint]
    let metric: VitalsMetric
    var showsGuides = true
    var lineWidth: CGFloat = 1.5

    @Environment(\.dropletWidgetLayout) private var layout

    var body: some View {
        let ink = WidgetLook(layout).foreground
        let tint = metric.tint
        Canvas { context, size in
            let window = VitalsMonitor.window
            let area = size.width * size.height
            guard area > 4 else { return }
            let inset = lineWidth / 2
            let height = size.height - lineWidth

            if showsGuides {
                var guides = Path()
                guides.move(to: CGPoint(x: 0, y: inset))
                guides.addLine(to: CGPoint(x: size.width, y: inset))
                guides.move(to: CGPoint(x: 0, y: inset + height / 2))
                guides.addLine(to: CGPoint(x: size.width, y: inset + height / 2))
                context.stroke(guides, with: .color(ink.opacity(0.12)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
            }

            // The floor.
            var floor = Path()
            floor.move(to: CGPoint(x: 0, y: size.height - 0.25))
            floor.addLine(to: CGPoint(x: size.width, y: size.height - 0.25))
            context.stroke(floor, with: .color(ink.opacity(0.14)), lineWidth: 0.5)

            guard let newest = points.last?.t else { return }
            let start = newest - window
            let gapLimit = VitalsMonitor.interval * 3.5

            var segments: [[CGPoint]] = []
            var current: [CGPoint] = []
            var previousTime: TimeInterval?
            for point in points {
                guard let raw = metric.value(of: point) else {
                    if !current.isEmpty { segments.append(current); current = [] }
                    previousTime = nil
                    continue
                }
                if let previousTime, point.t - previousTime > gapLimit, !current.isEmpty {
                    segments.append(current)
                    current = []
                }
                previousTime = point.t
                let x = CGFloat((point.t - start) / window) * size.width
                let value = CGFloat(min(max(raw, 0), 1))
                current.append(CGPoint(x: x, y: inset + height * (1 - value)))
            }
            if !current.isEmpty { segments.append(current) }

            for segment in segments {
                guard let first = segment.first, let last = segment.last else { continue }
                var line = Path()
                line.move(to: first)
                for point in segment.dropFirst() { line.addLine(to: point) }

                var area = line
                area.addLine(to: CGPoint(x: last.x, y: size.height))
                area.addLine(to: CGPoint(x: first.x, y: size.height))
                area.closeSubpath()

                context.fill(area, with: .color(tint.opacity(0.22)))
                context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("\(metric.title) history"))
        .accessibilityValue(Text(VitalsFormat.percent(points.last.flatMap(metric.value(of:)))))
    }
}
