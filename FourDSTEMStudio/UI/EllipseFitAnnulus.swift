import ShellControls
import SwiftUI
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

/// The annulus Fit Ellipse samples, drawn on the diffraction pattern while its section in Prepare is open (UI audit 2026-10-14,
/// "Fit annulus never drawn"). Before, the two radii were numbers with nothing to put them against: a reader could not see
/// whether the ring sat inside them, which is what the fit needs ("The annulus must contain a ring with broad angular
/// coverage").
///
/// **Where it is centred is the fit's own centre, not a choice made here.** `AppState.calibrateEllipse` hands
/// `EllipseCalibration` the aperture centre (`centerQX = aperture.centerY`, the row; `centerQY = aperture.centerX`, the column)
/// and the two radii, and the fit samples the pixels with `inner < r <= outer` from it. The circles are those radii around that
/// centre, in the same raw detector pixels (`PeakOverlayGeometry`'s pixel-centre convention), so the pixels between them are the
/// pixels the fit sees. `EllipseFitAnnulusTests` pins the aperture-centre claim against `AppState+Calibration.swift` and the frame
/// against a synthetic ring fitted the way the app fits it.
nonisolated enum EllipseFitAnnulus {
    /// The key `PrepareSettings` remembers its "Ellipse correction" section under (`@SceneStorage`): the pane reads the same
    /// key, so "open" has one owner and no new state.
    static let sectionStorageKey = "prepare.settings.ellipseCorrection.isExpanded"

    /// Where the circles go, in view points inside the pattern's (unzoomed) box.
    struct Metrics: Equatable {
        var center: CGPoint
        var inner: CGFloat
        var outer: CGFloat
    }

    /// nil for a radius that is not a number or is negative, or an outer radius of nothing.
    static func metrics(
        centerX: Float, centerY: Float, inner: Double, outer: Double,
        patternWidth: Int, patternHeight: Int, box: CGSize
    ) -> Metrics? {
        guard inner.isFinite, outer.isFinite, inner >= 0, outer > 0,
              patternWidth > 0, patternHeight > 0, box.width > 0, box.height > 0 else { return nil }
        // View points per detector pixel along a radius: the mean of the axis scales, as the aperture's own outline.
        let scale = (box.width / CGFloat(patternWidth) + box.height / CGFloat(patternHeight)) / 2
        return Metrics(
            center: PeakOverlayGeometry.center(
                x: centerX, y: centerY, patternWidth: patternWidth, patternHeight: patternHeight, box: box),
            inner: CGFloat(inner) * scale, outer: CGFloat(outer) * scale)
    }

    /// Drawn in Prepare only, while the section is open and the inspector that holds it is on screen.
    static func isShown(workspace: WorkspaceArea, sectionIsOpen: Bool, inspectorIsVisible: Bool) -> Bool {
        workspace == .prepare && sectionIsOpen && inspectorIsVisible
    }

    static func spoken(centerX: Float, centerY: Float, inner: Double, outer: Double) -> String {
        let number = { (value: Double) in CalibrationUnitConversion.displayNumber(value, digits: 4) }
        return "Inner radius \(number(inner)) pixels, outer radius \(number(outer)) pixels, centred at x \(number(Double(centerX))), y \(number(Double(centerY)))"
    }
}

/// Two dashed circles, laid out in screen points so they stay as thin at any zoom. Dashed: this is where the fit looks, not what it found,
/// which is the solid ellipse (`PatternFitOverlay`). At full strength, not as faint as a guide, while the reader sets the two radii. The
/// outer circle's dashes are long and the inner's short so they tell apart. Their centre has no cross: beside the fitted origin's it was a
/// second one a few pixels away, with nothing to say which is which.
struct EllipseFitAnnulusOverlay: View {
    let metrics: EllipseFitAnnulus.Metrics
    let placement: PatternPlacement
    let spoken: String

    static let outerDash: [CGFloat] = [8, 4]
    static let innerDash: [CGFloat] = [3, 3]

    var body: some View {
        let middle = placement.placed(metrics.center)
        Canvas { context, _ in
            for (radius, dash) in [(metrics.outer, Self.outerDash), (metrics.inner, Self.innerDash)] {
                context.strokeOnPicture(PatternMarks.outline(at: [middle], radius: radius * placement.zoom),
                                        with: .white.opacity(PatternMarks.editedOpacity), dash: dash)
            }
        }
        .pictureMarks()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Ellipse fit annulus")
        .accessibilityValue(spoken)
        .accessibilityIdentifier("pattern.ellipseFitAnnulus")
    }
}
