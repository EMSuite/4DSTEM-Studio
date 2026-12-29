//
//  AppState+FitOverlays.swift
//  What the diffraction pane draws over the pattern to check a fit: strain, template, origin, ellipse and the origin's outliers.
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

    // MARK: - Fit-verification overlays (diffraction pane)

    /// A value over a snapshot (`Session/FitOverlayPresentation.swift`, C5's
    /// first extraction): gating and the reopen boundary are pinned there.
    var fitOverlays: FitOverlayPresentation {
        FitOverlayPresentation(
            enabled: showFitOverlay,
            analysis: navigation.analysisMode == .strain ? .strain
                : navigation.analysisMode == .acom ? .acom : .other,
            inPrepare: navigation.workspaceArea == .prepare,
            showsCurrentPattern: patternDisplayMode == .current,
            pointSelection: realSpaceShape == .point,
            descriptor: descriptor, selectedX: selectedScan.x, selectedY: selectedScan.y,
            calibration: calibrationSession.calibration,
            ellipseFit: calibrationSession.lastEllipseFit,
            braggVectors: resultPresentation.braggVectors, strainMap: strain.map,
            orientationPlan: acomSession.hasOrientationPlan ? acomSession.orientationPlan : nil,   // the flag is the observed one
            orientationMap: acomSession.orientationMap,
            hasOrientationMap: acomSession.hasOrientationMap,
            // The scale the map was matched at: a Q edit keeps a stale map, and its
            // templates must not be redrawn at a scale they were never matched at.
            invAngstromPerPixel: acomSession.lastRunSemantics?.scale.invAngstromPerPixel ?? acomScale
        )
    }

    /// `fitOverlays.originTrim` — same gate (the Fit overlay toggle, Prepare, a
    /// descriptor), same overlay — but computed once per input change rather
    /// than once per read.
    var originTrimOverlay: FitOverlays.OriginTrimOverlay? {
        guard showFitOverlay, navigation.workspaceArea == .prepare,
              let d = descriptor else { return nil }
        return originTrimCache.overlay(
            origins: calibrationSession.calibration.origin, scanWidth: d.rx, scanHeight: d.ry)
    }
}
