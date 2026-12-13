//
//  VitalsDroplet.swift
//  Vitals
//

import Combine
import DroppyKit
import SwiftUI

/// The class Droppy's loader instantiates, named in the bundle's
/// `NSPrincipalClass`. Keep it empty: it runs before the host is ready.
@objc(VitalsPrincipal)
public final class VitalsPrincipal: NSObject, DropletPrincipal {
    public override init() { super.init() }

    @MainActor public func makeDroplet() -> AnyObject { VitalsDroplet() }
}

/// CPU, GPU and memory on the shelf, each with a graph of the last five
/// minutes, and a per-app breakdown one click away.
@MainActor
public final class VitalsDroplet: NSObject, ObservableObject, Droplet {
    /// Must equal `DroppyDropletID` in the bundle's Info.plist and `id` in
    /// droplet.json. The loader refuses the bundle if the three disagree.
    public nonisolated static let id: DropletID = "vitals"

    private var host: DropletHost?
    let monitor = VitalsMonitor()

    /// The metric whose breakdown is open, or nil for the overview. Lives on
    /// the droplet because the widget's height follows it: setting it is the
    /// broadcast that makes Droppy re-read `widgetDescriptors`.
    @Published var selection: VitalsMetric?

    public func activate(host: DropletHost) throws {
        self.host = host
        // Sampling starts now, not when the shelf opens, so every graph is
        // already full the first time anyone looks.
        monitor.start(containerDirectory: host.environment.containerDirectory)
        host.log.info("Vitals activated")
    }

    public func deactivate() {
        monitor.stop()
        selection = nil
        host = nil
    }

    func select(_ metric: VitalsMetric?) {
        guard selection != metric else { return }
        selection = metric
    }
}

// MARK: - Shelf widget

extension VitalsDroplet: ShelfWidgetCompositionProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: "vitals",
                title: "Vitals",
                systemImage: "waveform.path.ecg",
                layoutTraits: ShelfWidgetLayoutTraits(
                    // Content heights, the header row included. The
                    // breakdown is taller than the overview; Droppy springs
                    // the shelf between the two.
                    single: ShelfWidgetModeSize(width: 560, contentHeight: selection == nil ? 150 : 228),
                    split: ShelfWidgetModeSize(width: 230, contentHeight: 108),
                    header: .standard
                ),
                searchKeywords: ["cpu", "gpu", "memory", "ram", "stats", "activity", "usage", "system"]
            )
        ]
    }

    public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
        AnyView(VitalsWidget(droplet: self, monitor: monitor))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? { nil }
}
