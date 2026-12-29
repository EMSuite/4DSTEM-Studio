//
//  ScanRegionRows.swift
//  Role: The scan region's shape and size as inspector rows, wherever a step works on it (Virtual Imaging, the origin fit in Prepare).
//

import DSTEMCore
import ShellInspector
import SwiftUI

struct ScanRegionRows: View {
    @Bindable var appState: AppState

    var body: some View {
        InspectorRow("Shape") {
            Picker("Region shape", selection: $appState.realSpaceShape) {
                // Words, not glyphs: three segments fit, and a bare square or circle names neither the point nor the
                // region it selects (design review 2026-10-21).
                ForEach(RegionShape.allCases) { shape in
                    Text(shape.rawValue)
                        .tag(shape)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("The scan region summed into the diffraction pattern: "
                  + "one position, a rectangle, or a circle.")
        }

        if appState.realSpaceShape != .point, let d = appState.descriptor {
            AdjustmentSlider(
                appState.realSpaceShape == .rectangle ? "Half-width" : "Radius",
                value: Binding(
                    get: { Double(appState.realSpaceRadius) },
                    set: { appState.realSpaceRadius = Float($0) }
                ),
                in: 1...Double(max(2, max(d.rx, d.ry) / 2)),   // a scan of one position too: 1...0 would end the app
                format: .number.precision(.fractionLength(0)),
                unit: "px"
            )
            .accessibilityLabel(appState.realSpaceShape == .rectangle ? "Region half-width in pixels" : "Region radius in pixels")
        }
    }
}
