//
//  AppState+PatternDisplay.swift
//  The diffraction pattern on screen: the selected scan position or region, reading its pattern, and the live aperture edit.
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

    /// mrad labelling needs both a physical Q calibration and the voltage.
    var patternScaleMradAvailable: Bool { dpcMilliradiansPerDetectorPixel != nil }

    var displayedPattern: DiffractionPattern? {
        // A real-space region ROI drives the CBED with the summed pattern —
        // but only in Current mode (R20, owner 2026-09-01): Mean and Max are
        // whole-scan statistics, and a region sum silently replacing them
        // while their tab stayed selected was wrong. Point already behaved
        // this way; Rectangle/Circle now match it.
        if patternDisplayMode == .current,
           realSpaceShape != .point, let vd = resultPresentation.virtualDiffractionPattern { return vd }
        switch patternDisplayMode {
        case .current: return currentPattern
        case .mean: return meanPattern ?? currentPattern
        case .max: return maxPattern ?? currentPattern
        }
    }

    var patternMinMax: (Float, Float)? { displayedPattern?.minMax }

    func selectScan(x: Int, y: Int) {
        if navigation.analysisMode == .acom, acomSession.scope == .selectedRegion {
            acomSession.regionSelectionActive = true
        }
        selectedScan = ScanPos(x: x, y: y)
        persistRecoveryPosition()
        Task { await loadCurrentPattern() }
    }

    func loadCurrentPattern() async {
        guard descriptor != nil, let fourD = datasetSession.fourD else { return }

        do {
            let epoch = datasetSession.epoch
            let scan = selectedScan
            let pattern = try await fourD.pattern(ry: scan.y, rx: scan.x)
            guard epoch == datasetSession.epoch else { return }
            currentPattern = pattern
            currentPatternScan = scan
            patternVersion &+= 1
            showReadout(OpeningAnalysis.patternReadout(selectedScan))   // a readout, not an event
            await detectCurrentPattern()
        } catch {
            present(error)
        }
    }

    /// Live aperture edit during a drag: store, then recompute the real-space
    /// image continuously (coalesced, quiet — no status/busy churn).
    func updateAperture(_ newAperture: Aperture) {
        activePane = .diffraction
        // Placing a virtual detector never changes the calibration (#348, as py4DSTEM and pyxem keep the two apart): a dark-field
        // detector on a spot used to become the beam centre. A centre by hand is set in Prepare (`setManualOrigin`).
        aperture = newAperture
        scheduleLiveVirtualDetector()
    }

    /// Boolean scan mask sharing the point/rectangle/circle semantics of the
    /// visible real-space ROI. Used as the unstrained strain reference.
    /// Derived from the same DetectorShape as virtual diffraction so both
    /// consumers select the identical pixel set (the previous hand-written
    /// circle predicate diverged from the ROI by half a pixel).
    func realSpaceRegionMask(_ d: DatasetDescriptor) -> [Bool] {
        let shape = DetectorShape.realSpaceRegion(
            shape: realSpaceShape, radius: realSpaceRadius, scanX: selectedScan.x, scanY: selectedScan.y)
        return VirtualDetector.makeMask(shape: shape, qy: d.ry, qx: d.rx).map { $0 != 0 }
    }
}
