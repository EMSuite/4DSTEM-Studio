//
//  AppState+ACOMSummary.swift
//  What the orientation settings say before a run: positions, templates and time expected, the phase and the scale in use, and
//  the choice of the displayed orientation map. The run is in `AppState+ACOM.swift`.
//

import DiffractoOrientation
import Foundation
import ShellLayout
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// `acomWorkPositionCount` and its dependents need `descriptor` (rx/ry),
    /// which only AppState holds, so they stay here as orchestration over
    /// `ACOMSession`'s moved `scanSelection`/`estimatedDuration` (seam 2,
    /// the archived notes) rather than becoming forwarders — see the
    /// "seam 2 additions" note atop `Session/ACOMSession.swift`.
    var acomWorkPositionCount: Int {
        guard let descriptor else { return 0 }
        return acomSession.scanSelection(selectedX: selectedScan.x, selectedY: selectedScan.y)
            .positionCount(width: descriptor.rx, height: descriptor.ry)
    }

    /// The library size for the selected phase: the preset's count, 4x for a monoclinic phase. One
    /// source for the Work row, the estimate and the plan.
    var acomTemplateCount: Int {
        acomSession.quality.templateCount(for: resolvedACOMModel?.symmetry ?? .cubic)
    }

    var acomWorkSummary: String {
        "\(acomWorkPositionCount.formatted(.number.grouping(.never))) positions × \(acomTemplateCount) templates"
    }

    var acomEstimatedDuration: TimeInterval? {
        acomSession.estimatedDuration(
            forPositions: acomWorkPositionCount, symmetry: resolvedACOMModel?.symmetry ?? .cubic)
    }

    /// What a full-scan run would cost, using the same throughput the panel
    /// already shows for the current scope — deliberately not a second
    /// estimator, so the suggestion cannot disagree with the "Expected" row.
    var acomFullScanEstimatedDuration: TimeInterval? {
        guard let descriptor else { return nil }
        return acomSession.estimatedDuration(
            forPositions: ACOMScanSelection.full.positionCount(
                width: descriptor.rx, height: descriptor.ry
            ),
            symmetry: resolvedACOMModel?.symmetry ?? .cubic   // the Work row's library (#411)
        )
    }

    /// A full scan this cheap is offered as one click instead of leaving the
    /// user on a 32×32 preview. Measured motivation: sim_Au's full 84×100 scan
    /// against 200 templates ran in 0.7 s while the panel estimated ~2 s.
    /// 5 s is the ceiling because the run is already cancellable and reports
    /// progress, so the cost of accepting is bounded and visible; and the
    /// estimate is only offered at all once it is grounded (a measured
    /// throughput, or the CPU baseline), never on an unmeasured GPU guess.
    /// Only offered from `.preview` — a user who deliberately chose a region
    /// is not second-guessed.
    var acomFullScanSuggestion: String? {
        guard acomSession.scope == .preview,
              let seconds = acomFullScanEstimatedDuration,
              seconds <= 5
        else { return nil }
        return seconds < 1
            ? "Run the full scan instead — under 1 s"
            : "Run the full scan instead — about \(Int(seconds.rounded())) s"
    }

    var acomEstimatedDurationText: String {
        guard let seconds = acomEstimatedDuration else {
            return "Run a preview to measure"
        }
        if seconds < 1 { return "under 1 s" }
        let total = Int(seconds.rounded(.up))
        return total >= 60
            ? String(format: "about %d:%02d", total / 60, total % 60)
            : "about \(total) s"
    }

    /// The explicitly selected complete phase model — never a filename- or
    /// dataset-derived fallback.
    var resolvedACOMModel: CrystalModel? {
        let model: CrystalModel?
        switch acomSession.modelSelection {
        case .none:
            model = nil
        case .library(let id):
            model = CrystalModelLibrary.model(id: id)
        case .customCubic:
            model = CrystalModelLibrary.customCubic(
                structure: acomSession.customStructure,
                latticeA: acomSession.customLatticeA,
                atomicNumber: acomSession.customZ
            )
        case .imported(let id):
            model = acomSession.importedCrystalModels.first { $0.id == id }
        }
        guard let model, model.isUsable, model.supportsOrientationMapping else { return nil }
        return model
    }

    var acomScaleSemantics: ACOMScaleSemantics {
        if let value = calibrationSession.calibration.qPixelSize {
            let wavelength = calibrationSession.acceleratingVoltage.flatMap {
                DPC.electronWavelengthAngstrom(voltageKV: $0)
            }
            if let physical = CalibrationUnitConversion.reciprocalInvAngstromPerPixel(
                value: value, units: calibrationSession.calibration.qPixelUnits,
                wavelengthAngstrom: wavelength
            ) {
                return ACOMScaleSemantics(
                    invAngstromPerPixel: physical,
                    provenance: ACOMQScaleProvenance(calibrationSession.provenance.qScale)
                )
            }
        }
        return ACOMScaleSemantics(
            invAngstromPerPixel: acomSession.exploratoryScale,
            provenance: .exploratory
        )
    }

    var acomScale: Double { acomScaleSemantics.invAngstromPerPixel }

    var acomInterpretationLabel: String {
        acomScaleSemantics.provenance.isPhysical
            ? "Physical matching"
            : "Exploratory matching"
    }

    /// The picker's setter. Distinguishes a human choice from the programmatic
    /// default below, which `didSet` alone cannot.
    func selectACOMDisplay(_ mode: ACOMDisplayMode) {
        acomSession.displayIsUserChosen = true
        acomSession.display = mode
    }

    /// py4DSTEM's `plot_orientation_maps` leads with the IPF coloring, and it
    /// is the map a user following the tutorial came for; Reliability is the
    /// quality check, one click away. Promoted only when the crystal actually
    /// has a symmetry to color by — `.identity` has no fundamental zone, so an
    /// IPF key there would be a fabricated legend.
    /// Widened from `private` (seam 2, the archived notes):
    /// `App/AppState+ACOM.swift`'s `runACOM` calls it from outside this file.
    func promoteIPFZDisplayIfDefault(for map: OrientationMap) {
        guard !acomSession.displayIsUserChosen,
              acomSession.display == .reliability,
              map.symmetry != .identity
        else { return }
        acomSession.display = .ipfZ
    }
}
