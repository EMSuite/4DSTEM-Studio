//
//  PatternFitOverlay.swift
//  The marks that check a fit on the pattern: the measured disks, and where the lattice, the template or the calibration puts them.
//

import ShellControls
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DiffractoCore
import DiffractoOrientation
import DSTEMCore
import DSTEMSession
#endif

// MARK: - Fit-verification overlay

/// Draws fit-verification overlays on the diffraction pane — measured disks vs
/// the model the app fitted (strain lattice, matched ACOM template, calibrated
/// origin/ellipse). Rendering only; the geometry comes from `FitOverlays` (raw
/// detector px) and is mapped to screen points with the same placement as
/// the disks of the Disks task, so marks stay pixel-accurate at any zoom.
///
/// Visual vocabulary (EMSuiteUI's marks, the same in every task that checks a fit; the claims of a phase map have their own, `ClaimMark`):
///   blue ring         = measured disk, at the probe radius (as the Disks task's)
///   blue dot          = where the fit puts a disk (local lattice point / template
///                       spot, larger for a stronger one), at every such place
///   yellow arrow      = fitted local lattice vector
///   pale broad band   = reference lattice vector, under the fitted one
///   white open cross  = the origin
///   white line        = fitted ellipse
///
/// So a ring with its dot is a disk the fit explains, a ring alone one it does not reach, and a dot alone a disk that was not found. That is
/// what the reader checks here, so both marks are drawn even where they coincide. A ring alone is NOT called unexplained: the strain
/// overlay holds the lattice's points to the second order only, and neither task decides which disks its model explains. Phase mapping
/// does (`PhaseClaimRings`).
struct PatternFitOverlay: View {
    let strain: FitOverlays.StrainOverlay?
    let template: FitOverlays.TemplateOverlay?
    let originPoint: (x: Float, y: Float)?
    let ellipse: [FitOverlays.Marker]
    let measuredPeaks: [BraggPeak]
    /// nil when no probe kernel exists; measured disks are then marked at their centres, not ringed.
    let probeRadius: Float?
    let placement: PatternPlacement
    /// The origin in force is a flagged centre of mass (`CalibrationReadinessReport.originIsFlagged`, #511): the key says so.
    var originFlagged = false

    var body: some View {
        let found = measuredPeaks.map { placement.point($0.x, $0.y) }
        Canvas { context, _ in
            if let strain {
                for vector in [strain.referenceG1, strain.referenceG2] {
                    context.drawReferenceVector(from: placement.point(vector.fromX, vector.fromY), to: placement.point(vector.toX, vector.toY))
                }
            }
            drawEllipse(context)
            context.strokeOnPicture(PatternMarks.outline(at: found, radius: PatternMarks.ring(placement.radius(probeRadius))),
                                    with: SpotMark.found.ink.color, cap: .round)
            if let strain {
                for vector in [strain.localG1, strain.localG2].compactMap(\.self) {
                    context.drawFittedVector(from: placement.point(vector.fromX, vector.fromY), to: placement.point(vector.toX, vector.toY))
                }
                drawPredicted(strain.predicted, weighted: false, context)
                drawOrigin(at: placement.point(strain.originX, strain.originY), context)
            }
            if let template {
                drawPredicted(template.predicted, weighted: true, context)
                drawOrigin(at: placement.point(template.originX, template.originY), context)
            }
            if let originPoint { drawOrigin(at: placement.point(originPoint.x, originPoint.y), context) }
        }
        .pictureMarks()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Fit overlay")
        .accessibilityValue(Self.legendText(
            strain: strain, template: template, originPoint: originPoint, ellipse: ellipse, originFlagged: originFlagged))
    }

    // MARK: - Marks

    /// A template's spots differ in strength and their dots in size with it; a lattice's points are all alike.
    private func drawPredicted(_ markers: [FitOverlays.Marker], weighted: Bool, _ context: GraphicsContext) {
        context.drawSpots(.predicted, at: markers.map { placement.point($0.x, $0.y) }, strengths: weighted ? markers.map { Double($0.weight) } : [])
    }

    private func drawEllipse(_ context: GraphicsContext) {
        guard ellipse.count > 2 else { return }
        let line = Path { $0.addLines(ellipse.map { placement.point($0.x, $0.y) }) }
        context.strokeOnPicture(line, with: PatternMarks.calibrationInk)
    }

    private func drawOrigin(at point: CGPoint, _ context: GraphicsContext) {
        context.drawPoint(at: point, color: PatternMarks.calibrationInk, reach: PatternMarks.originReach)
    }

    // MARK: - Key

    /// The key to what the overlay draws; empty when it draws nothing. Static and pure so the key (`PatternKey`, placed by the pane) and this
    /// overlay's accessibility value say the same.
    static func key(
        strain: FitOverlays.StrainOverlay?,
        template: FitOverlays.TemplateOverlay?,
        originPoint: (x: Float, y: Float)?,
        ellipse: [FitOverlays.Marker],
        originFlagged: Bool = false,
        ringed: Bool = true,
        locale: Locale = .autoupdatingCurrent
    ) -> [PatternKeyEntry] {
        if let strain { return latticeKey(residual: strain.localResidualPixels, ringed: ringed, locale: locale) }
        if let template { return templateKey(reliability: template.reliability, ringed: ringed, locale: locale) }
        var entries: [PatternKeyEntry] = []
        // A flagged centre of mass is not a fitted origin to trust: the key says so, as the Origin & probe row does (#511).
        if originPoint != nil {
            entries.append(PatternKeyEntry(sample: .origin, text: originFlagged ? "origin flagged (centre of mass scattered)" : "fitted origin"))
        }
        if !ellipse.isEmpty { entries.append(PatternKeyEntry(sample: .ellipse, text: "fitted ellipse")) }
        return entries
    }

    private static func measured(ringed: Bool) -> PatternKeyEntry { PatternKeyEntry(sample: ringed ? .disk : .diskCentre, text: "measured disk") }

    private static func latticeKey(residual: Float?, ringed: Bool, locale: Locale) -> [PatternKeyEntry] {
        let reference = PatternKeyEntry(sample: .referenceVector, text: "reference lattice")
        guard let residual else {
            return [measured(ringed: ringed), reference, PatternKeyEntry(sample: .none, text: "no local fit at this position")]
        }
        return [measured(ringed: ringed),
                PatternKeyEntry(sample: .predicted, text: "predicted disk"),
                PatternKeyEntry(sample: .fittedVector, text: "fitted lattice · residual \(Num.sig(Double(residual), 3, locale: locale)) px"),
                reference]
    }

    private static func templateKey(reliability: Float, ringed: Bool, locale: Locale) -> [PatternKeyEntry] {
        [measured(ringed: ringed),
         PatternKeyEntry(sample: .predicted, text: "template · reliability \(Num.fixed(Double(reliability), 2, locale: locale))")]
    }

    /// The most the key says of a task's fit: at a position the fit reached. From the task and not from the position on screen, so the room
    /// the pane keeps for the key is the same at a position without a fit, or without a matching template. Nil while no fit is drawn.
    static func longestKey(_ task: FitOverlayPresentation.Analysis?, ringed: Bool, locale: Locale = .autoupdatingCurrent) -> [PatternKeyEntry] {
        switch task {
        case .strain: latticeKey(residual: 0.0888, ringed: ringed, locale: locale)
        case .acom: templateKey(reliability: 0.88, ringed: ringed, locale: locale)
        case .other, nil: []
        }
    }

    /// The key in words.
    static func legendText(
        strain: FitOverlays.StrainOverlay?,
        template: FitOverlays.TemplateOverlay?,
        originPoint: (x: Float, y: Float)?,
        ellipse: [FitOverlays.Marker],
        originFlagged: Bool = false,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        PatternKeyEntry.spoken(key(
            strain: strain, template: template, originPoint: originPoint, ellipse: ellipse, originFlagged: originFlagged, locale: locale))
    }
}
