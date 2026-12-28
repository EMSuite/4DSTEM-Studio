import XCTest
import DSTEMCore
import DSTEMSession
import DiffractoCore
import DiffractoGeometry
import DiffractoOrientation
@testable import FourDSTEMStudio

/// mac4DSTEM#210: the distortion fitted on the matrix's spots, turned into the values Prepare's ellipse correction and Q pixel
/// scale take. The fit itself is DiffractoKit's and is tested there (`MatrixSpotDistortionTests`); what is tested here is
/// the conversion: the ellipse the app is given must make the stretched pattern round again, in the app's own correction
/// (`Calibration.ellipseCorrectedOffset`, py4DSTEM's a, b, theta in its row-first frame), at the Q scale the fit names.
final class SpotDistortionTests: XCTestCase {

    /// A stretch of `ratio` along the direction `axisDegrees` from x (columns) towards y (rows), times `scale`.
    private func stretched(_ g: SIMD2<Double>, ratio: Double, axisDegrees: Double, scale: Double) -> SIMD2<Double> {
        let a = axisDegrees * .pi / 180, c = cos(a), s = sin(a)
        let along = g.x * c + g.y * s, across = -g.x * s + g.y * c
        return SIMD2(scale * (ratio * along * c - across * s), scale * (ratio * along * s + across * c))
    }

    /// Al on [001], turned 12 degrees: the four 200 and four 220 spots, stretched by 1.0506 at 166.3 degrees and 0.6 % too
    /// large (the numbers of the SPED scan of Zenodo 10.5281/zenodo.2652906), as pixels on a 66 px detector at 0.026 1/Å.
    func testTheFittedEllipseMakesTheStretchedPatternRoundAtTheFittedScale() throws {
        let q = 0.026, ratio = 1.0506, axis = 166.3, scale = 1.0064 / ratio.squareRoot()
        let first = 2 / 4.0495
        var ideal: [SIMD2<Double>] = []
        for k in 0..<4 {
            let angle = (12 + 90 * Double(k)) * .pi / 180
            ideal.append(SIMD2(first * cos(angle), first * sin(angle)))
            ideal.append(SIMD2(first * 2.0.squareRoot() * cos(angle + .pi / 4), first * 2.0.squareRoot() * sin(angle + .pi / 4)))
        }
        let measured = ideal.map { stretched($0, ratio: ratio, axisDegrees: axis, scale: scale) }
        // The kit's fit of exactly this pattern, eight positions of it.
        let origin: Float = 33
        let peaks = ([SIMD2<Double>(0, 0)] + measured).map { SIMD2(Double(origin) + $0.x / q, Double(origin) + $0.y / q) }
        let m = ZoneAxisFrame.matrix(detectorBasis: ZoneAxisFrame.detectorBasis(zoneAxis: SIMD3(0, 0, 1)), inPlaneAngle: Float(12 * Double.pi / 180))
        let al = try PhaseOrientationCandidate(name: "Al", crystal: CrystalPresets.aluminum, kMax: 0.83)
        let field = MatrixOrientationField(width: 8, height: 1, results: [OrientationResult](repeating: .empty, count: 8),
                                           orientations: Array(repeating: m, count: 8))
        let kit = try XCTUnwrap(PhaseVectorMatcher.matrixSpotDistortion(scan: [[SIMD2<Double>]](repeating: peaks, count: 8), field: field,
                                                                        reflections: al.reflections, originX: origin, originY: origin,
                                                                        invAngstromPerPixel: q, maximumVectorInvAngstrom: 0.83))
        let fit = try XCTUnwrap(SpotDistortionFit(kit, invAngstromPerPixel: q, firstShellInvAngstrom: first, positionCount: 8))
        XCTAssertEqual(fit.stretchRatio, ratio, accuracy: 0.0005)
        XCTAssertEqual(fit.axisDegrees, axis, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(fit.ellipseA, fit.ellipseB)
        XCTAssertEqual(fit.ellipseA / fit.ellipseB, ratio, accuracy: 0.0005)
        XCTAssertLessThan(fit.residualPixels, 0.001)
        XCTAssertGreaterThan(fit.residualWithoutStretchPixels, 0.3)
        XCTAssertTrue(fit.isCredible)

        // Spots that do not lie on one stretched lattice: half the positions stretched along x, half along y, by 8 %. The
        // fit leaves more than half a pixel over, and such a fit is not offered.
        let alongX = ([SIMD2<Double>(0, 0)] + ideal.map { stretched($0, ratio: 1.08, axisDegrees: 0, scale: 1) }).map { SIMD2(Double(origin) + $0.x / q, Double(origin) + $0.y / q) }
        let alongY = ([SIMD2<Double>(0, 0)] + ideal.map { stretched($0, ratio: 1.08, axisDegrees: 90, scale: 1) }).map { SIMD2(Double(origin) + $0.x / q, Double(origin) + $0.y / q) }
        let mixedScan = [[SIMD2<Double>]](repeating: alongX, count: 4) + [[SIMD2<Double>]](repeating: alongY, count: 4)
        let mixedKit = try XCTUnwrap(PhaseVectorMatcher.matrixSpotDistortion(scan: mixedScan, field: field, reflections: al.reflections, originX: origin, originY: origin,
                                                                             invAngstromPerPixel: q, maximumVectorInvAngstrom: 0.83))
        let mixed = try XCTUnwrap(SpotDistortionFit(mixedKit, invAngstromPerPixel: q, firstShellInvAngstrom: first, positionCount: 8))
        XCTAssertGreaterThan(mixed.residualPixels, SpotDistortionFit.largestResidualOfferedPixels, "fixture: the mixed pattern must not fit one stretch")
        XCTAssertFalse(mixed.isCredible)

        // The app's own correction with these values: every spot comes back to its true length at the fitted scale.
        var calibration = Calibration()
        calibration.ellipseA = fit.ellipseA
        calibration.ellipseB = fit.ellipseB
        calibration.ellipseTheta = fit.ellipseThetaDegrees * .pi / 180
        XCTAssertTrue(calibration.hasEllipse)
        for (g, u) in zip(ideal, measured) {
            let corrected = calibration.ellipseCorrectedOffset(dx: Float(u.x / q), dy: Float(u.y / q))
            let length = (Double(corrected.x) * Double(corrected.x) + Double(corrected.y) * Double(corrected.y)).squareRoot() * fit.invAngstromPerPixel
            XCTAssertEqual(length, (g.x * g.x + g.y * g.y).squareRoot(), accuracy: 0.0006,
                           "a spot of the corrected pattern is not at its true length (ellipse a \(fit.ellipseA), b \(fit.ellipseB), theta \(fit.ellipseThetaDegrees))")
        }
        // One way of naming the fit: the line when it is applied carries the stretch and the direction it was offered with
        // (it read "θ 103.8°", py4DSTEM's ellipse angle from the other axis, beside the offer's "at 166°").
        let us = Locale(identifier: "en_US")
        XCTAssertTrue(fit.summary(locale: us).hasPrefix(fit.stretchText(locale: us) + " · residual"), fit.summary(locale: us))
        XCTAssertTrue(fit.appliedLine(locale: us).hasPrefix("Distortion applied · stretch " + fit.stretchText(locale: us) + " · Q "), fit.appliedLine(locale: us))
        XCTAssertFalse(fit.appliedLine(locale: us).contains("θ"), "the applied line speaks of the ellipse angle again")

        // The session takes the values as a typed ellipse would be taken.
        XCTAssertNil(CalibrationSession().applyManualEllipse(a: fit.ellipseA, b: fit.ellipseB, thetaDegrees: fit.ellipseThetaDegrees))
    }

    /// A spot pattern has no ring: the ring fit's refusal names the fit from the spots, and fits the status bar's one line
    /// (the kit's three-line sentence was cut before it said what to do). Any other refusal stays the kit's.
    func testTheRingFitsRefusalOnSpotsPointsToTheFitFromSpots() {
        let refusal = AppState.ellipseRefusal(EllipseCalibration.FitError.insufficientAngularCoverage(8))
        let text = refusal.localizedDescription
        XCTAssertTrue(text.contains("8 of 36"), text)
        XCTAssertTrue(text.contains("Fit Distortion from Spots"), text)
        XCTAssertLessThanOrEqual(("Error: " + text).count, 115, "longer than the status bar shows at the default window width: \(text)")
        XCTAssertEqual(AppState.ellipseRefusal(EllipseCalibration.FitError.insufficientSignal).localizedDescription,
                       EllipseCalibration.FitError.insufficientSignal.localizedDescription)
    }

    /// mac4DSTEM#312: Phase mapping lists the matrix (Al) and then a precipitate, and the Orientation task's crystal is the
    /// precipitate, as Add Phase › From CIF used to leave it. The fit must measure Al's spots, say so, and recover the planted
    /// stretch. Planted: Al [001] turned 12°, stretched 1.0506 at 166.3° (the AA6060 scan's numbers), at every position of an
    /// 8 x 8 demo crop at 0.03 Å⁻¹/px (Al's 200 and 220 on the detector). Red before the fix: the fit took the last phase's
    /// crystal (β″) for the matrix. Break it by returning `resolvedACOMModel` from `spotDistortionModel`.
    @MainActor
    func testTheFitUsesPhaseMappingsMatrixNotTheLastAddedPhase() async throws {
        let state = AppState()
        var spec = LoadSpecification()
        spec.scanCrop = AxisCrop(yOffset: 0, xOffset: 0, height: 8, width: 8)
        await state.openDemoFixture(specification: spec)
        let d = try XCTUnwrap(state.descriptor, state.statusText)
        let q = 0.03
        state.calibrationSession.calibration.qPixelSize = q
        state.calibrationSession.calibration.qPixelUnits = "Å⁻¹"
        state.calibrationSession.calibration.ellipseA = nil
        state.calibrationSession.calibration.ellipseB = nil
        state.calibrationSession.calibration.ellipseTheta = nil
        state.calibrationSession.calibration.rotationRad = 0
        state.navigation.analysisMode = .disks
        _ = await state.runDiskDetection()   // the step the staleness check reads; its peaks are replaced below
        let detected = try XCTUnwrap(state.resultPresentation.braggVectors, state.statusText)
        let origin = state.calibratedBraggVectors(detected, descriptor: d).origin.point
        XCTAssertEqual(state.acomScaleSemantics.invAngstromPerPixel, q, accuracy: 1e-9, "precondition: the planted Q scale")

        let ratio = 1.0506, axis = 166.3, scale = 1 / ratio.squareRoot()
        let first = 2 / 4.0495
        var spots: [SIMD2<Double>] = []
        for k in 0..<4 {
            let angle = (12 + 90 * Double(k)) * .pi / 180
            spots.append(SIMD2(first * cos(angle), first * sin(angle)))
            spots.append(SIMD2(first * 2.0.squareRoot() * cos(angle + .pi / 4), first * 2.0.squareRoot() * sin(angle + .pi / 4)))
        }
        let peaks = [BraggPeak(x: origin.x, y: origin.y, intensity: 10)] + spots.map {
            let u = stretched($0, ratio: ratio, axisDegrees: axis, scale: scale)
            return BraggPeak(x: origin.x + Float(u.x / q), y: origin.y + Float(u.y / q), intensity: 1)
        }
        state.resultPresentation.setBraggVectors(BraggVectors(scanWidth: d.rx, scanHeight: d.ry,
                                                              peaks: [[BraggPeak]](repeating: peaks, count: d.rx * d.ry)))

        let al = try XCTUnwrap(CrystalModelLibrary.model(id: "al_fcc"))
        let beta = CrystalModel(id: "preset_betaDoublePrime", displayName: "betaDoublePrime",
                                structure: CrystalPresets.betaDoublePrime, symmetry: .monoclinic, source: .builtIn)
        state.addPhaseMappingSlot(al)
        state.addPhaseMappingSlot(beta)
        state.acomSession.importedCrystalModels.append(beta)
        state.acomSession.modelSelection = .imported(beta.id)
        XCTAssertEqual(state.phaseMapping.phases.first(where: \.isMatrix)?.model.id, al.id, "precondition: the first phase is the matrix")

        XCTAssertEqual(state.spotDistortionModel?.id, al.id)
        XCTAssertNil(state.spotDistortionBlocker)
        await state.fitDistortionFromSpots()
        let fit = try XCTUnwrap(state.spotDistortion.pending, state.statusText)
        XCTAssertTrue(state.statusText.contains("(\(al.displayName))"), "the status line names the matrix: \(state.statusText)")
        XCTAssertFalse(state.statusText.contains(beta.displayName), state.statusText)
        XCTAssertEqual(fit.stretchRatio, ratio, accuracy: 0.005, "the planted stretch")

        // With no phase list the Orientation task's crystal is the one used.
        state.phaseMapping.phases = []
        XCTAssertEqual(state.spotDistortionModel?.id, beta.id)

        // #575: applying it writes the scale as every other Q route does, so the record holds it. Red before: no Q node.
        state.applySpotDistortion()
        XCTAssertEqual(state.calibrationSession.calibration.qPixelSize, fit.invAngstromPerPixel)
        XCTAssertEqual(state.calibrationSession.provenance.qScale, .measuredInApp)
        let node = try XCTUnwrap(state.replay.lineage.activeNodes().last { $0.kind == "calibration_q" })
        XCTAssertEqual(node.parameters["q_pixel_size"], String(fit.invAngstromPerPixel))
        XCTAssertEqual(node.parameters["method"], "spot_distortion")
        XCTAssertTrue(state.replay.lineage.activeNodes().contains { $0.kind == "calibration_ellipse" })
    }

    /// mac4DSTEM#312: a CIF added as a phase joins the imported list and leaves the Orientation task's crystal as it was;
    /// imported for the Orientation task it is still selected there.
    @MainActor
    func testAddingAPhaseFromACIFLeavesTheOrientationCrystal() throws {
        let state = AppState()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gold-\(UUID().uuidString).cif")
        try """
        data_gold
        _cell_length_a 4.078
        _cell_length_b 4.078
        _cell_length_c 4.078
        _cell_angle_alpha 90
        _cell_angle_beta 90
        _cell_angle_gamma 90
        loop_
        _atom_site_label
        _atom_site_type_symbol
        _atom_site_fract_x
        _atom_site_fract_y
        _atom_site_fract_z
        Au1 Au 0.0 0.0 0.0
        Au2 Au 0.5 0.5 0.0
        Au3 Au 0.5 0.0 0.5
        Au4 Au 0.0 0.5 0.5
        """.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = try XCTUnwrap(state.importCrystalModel(from: url, selectsForOrientation: false))
        XCTAssertEqual(state.acomSession.importedCrystalModels.map(\.id), [model.id])
        XCTAssertEqual(state.acomSession.modelSelection, .none, "adding a phase chose the Orientation task's crystal")
        _ = try XCTUnwrap(state.importCrystalModel(from: url))
        XCTAssertEqual(state.acomSession.modelSelection, .imported(model.id))
    }

    /// Without disks, a crystal or a Q scale the action says why, and holds nothing.
    @MainActor
    func testWithoutItsInputsTheFitSaysWhatIsMissing() async throws {
        let state = AppState()
        await state.openDemoFixture(calibrated: true)
        XCTAssertEqual(state.spotDistortionBlocker, "Needs Detect All Disks first.")
        await state.fitDistortionFromSpots()
        XCTAssertNil(state.spotDistortion.pending)
        XCTAssertTrue(state.statusText.contains("Detect All Disks"), state.statusText)
    }
}
