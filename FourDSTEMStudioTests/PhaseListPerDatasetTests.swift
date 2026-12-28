import XCTest
import DiffractoCore
import DiffractoOrientation
import DSTEMCore
import DSTEMSession
import ShellEDXModel
import SpectroCore
import SpectroEDX
@testable import FourDSTEMStudio

/// mac4DSTEM#294: every dataset is individual. The phase list of one file (its phases and their excitation slabs) did not
/// go when the next file opened, and Map Phases then refused the doubled matrix once the new file's phases were added.
@MainActor
final class PhaseListPerDatasetTests: XCTestCase {

    /// Two datasets in sequence: the second starts with an empty phase list, and adding its matrix makes a list that runs.
    /// Red before the fix: the first file's Al and β″ (with its slab) were still listed. Break it by deleting the line
    /// that empties `phaseMapping.phases` in `activate`.
    func testASecondDatasetStartsWithAnEmptyPhaseList() async throws {
        let state = AppState()
        await state.openDemoFixture()
        XCTAssertNotNil(state.descriptor, state.statusText)
        let al = try XCTUnwrap(CrystalModelLibrary.model(id: "al_fcc"))
        let beta = CrystalModel(id: "preset_betaDoublePrime", displayName: "betaDoublePrime",
                                structure: CrystalPresets.betaDoublePrime, symmetry: .monoclinic, source: .builtIn)
        state.addPhaseMappingSlot(al)
        state.addPhaseMappingSlot(beta)
        XCTAssertEqual(state.phaseMapping.phases.count, 2, "precondition")

        await state.openDemoFixture(calibrated: false)
        XCTAssertNotNil(state.descriptor, state.statusText)
        XCTAssertEqual(state.phaseMapping.phases.map(\.model.id), [], "the first dataset's phases carried over")

        state.addPhaseMappingSlot(al)
        XCTAssertEqual(state.phaseMapping.phases.filter(\.isMatrix).map(\.model.id), [al.id], "one matrix, the new one")
    }
}

/// #538: the analysis settings of one dataset ran on the next one (AA6060 mapped with Thronsen A's settings; a carried
/// defocus reconstructs wrongly with no warning). One rule, `AppState.resetAnalysisSettingsIfNewDataset`: another dataset
/// starts at the defaults, the same one keeps its settings, and a session file's settings win over the reset.
@MainActor
final class AnalysisSettingsPerDatasetTests: XCTestCase {
    private var keep: [AppState] = []

    /// Another dataset than the demo, at another path.
    private func openOther(in state: AppState) async {
        let source = VoltageFixtureSource(voltage: 200)
        let load = state.beginDatasetLoading("Opening the other dataset…")
        await state.activate(descriptor: VoltageFixtureSource.descriptor, reader: source, runInitialAnalysis: false)
        state.finishDatasetLoading(owner: load)
        XCTAssertEqual(state.descriptor?.filePath, VoltageFixtureSource.descriptor.filePath, state.statusText)
    }

    /// Every family off its defaults.
    private func setEverySetting(of state: AppState) {
        state.calibrationSession.originFitFunction = .parabola
        state.calibrationSession.originFitScope = .selectedRegion
        state.calibrationSession.originMethod = .friedel
        state.calibrationSession.probeRadiusSource = .meanPattern
        state.learnedDetection.detectorClass = .learned
        state.learnedDetection.threshold = 0.9
        state.strain.referenceMode = .selectedRegion
        state.strain.basisMode = .manual
        state.strain.g1X = 7; state.strain.g1Y = 1; state.strain.g2X = 2; state.strain.g2Y = 8
        state.acomSession.quality = .best
        state.acomSession.refinesInPlaneAngle = true
        state.acomSession.exploratoryScale = 0.02
        state.acomSession.customZ = 13
        state.acomSession.customStructure = .simpleCubic
        state.acomSession.customLatticeA = 3.1
        state.acomSession.reliabilityThreshold = 0.25
        state.diffractionGroups.settings.groups = 3
        state.phaseMapping.reference.kMaxInvAngstrom = 0.7
        state.phaseMapping.matching.classificationRule = .knownVariants
        state.phaseMapping.orientationSource = .typedZones
        state.phaseMapping.grainsReliableAbove += 5
        state.phaseMapping.orientationPhase = 2
        state.precipitateClassification.minimumObjectAreaPx = 12
        state.assignPrecipitateThickness(ThicknessEntry(nanometres: 120, sigmaNanometres: 15, source: "CBED fringes"))
        state.assignPrecipitateVariantSettings(VariantSettings())
        state.phaseContrast.parallaxKDEUpsampleFactor = 3
        state.phaseContrast.parallaxDepthPlaneCount = 5
        state.phaseContrast.parallaxQLowpassInvAngstrom = 0.8
        state.ptychography.iterations = 42
        state.ptychography.defocusAngstrom = -600
        state.ptychography.c12aAngstrom = 10
        state.ptychography.c12bAngstrom = -12
    }

    /// Each family of `state` compared with `expected`'s, by name; the differing ones are returned.
    private func differences(_ state: AppState, from expected: AppState) -> [String] {
        func calibration(_ s: AppState) -> [String] {
            let c = s.calibrationSession
            return ["\(c.originFitFunction)", "\(c.originFitScope)", "\(c.originMethod)", "\(c.probeRadiusSource)"]
        }
        func strain(_ s: AppState) -> [String] {
            let p = s.strain
            return ["\(p.referenceMode)", "\(p.basisMode)", "\(p.g1X)", "\(p.g1Y)", "\(p.g2X)", "\(p.g2Y)"]
        }
        func acom(_ s: AppState) -> [String] {
            let a = s.acomSession
            return ["\(a.quality)", "\(a.refinesInPlaneAngle)", "\(a.exploratoryScale)", "\(a.customZ)",
                    "\(a.customStructure)", "\(a.customLatticeA)", "\(String(describing: a.reliabilityThreshold))"]
        }
        func phases(_ s: AppState) -> [String] {
            let p = s.phaseMapping
            return ["\(p.orientationSource)", "\(p.grainsReliableAbove)", "\(String(describing: p.orientationPhase))"]
        }
        var out: [String] = []
        if calibration(state) != calibration(expected) { out.append("origin and probe") }
        if state.learnedDetection.detectorClass != expected.learnedDetection.detectorClass
            || state.learnedDetection.threshold != expected.learnedDetection.threshold { out.append("disk detector") }
        if strain(state) != strain(expected) { out.append("strain") }
        if acom(state) != acom(expected) { out.append("ACOM") }
        if state.diffractionGroups.settings != expected.diffractionGroups.settings { out.append("diffraction groups") }
        if state.phaseMapping.reference != expected.phaseMapping.reference { out.append("phase reference") }
        if state.phaseMapping.matching != expected.phaseMapping.matching { out.append("phase matching") }
        if phases(state) != phases(expected) { out.append("phase mapping") }
        if state.precipitateClassification.minimumObjectAreaPx != expected.precipitateClassification.minimumObjectAreaPx {
            out.append("minimum object size")
        }
        if state.precipitateThickness != expected.precipitateThickness { out.append("precipitate thickness") }
        if state.precipitateVariantSettings != expected.precipitateVariantSettings { out.append("precipitate variants") }
        if state.phaseContrast.parallaxSubpixelSettings != expected.phaseContrast.parallaxSubpixelSettings
            || state.phaseContrast.parallaxCorrectionSettings != expected.phaseContrast.parallaxCorrectionSettings
            || state.phaseContrast.parallaxDepthSettings != expected.phaseContrast.parallaxDepthSettings { out.append("parallax") }
        if state.ptychography.replaySettings != expected.ptychography.replaySettings { out.append("ptychography") }
        return out
    }

    private let everyFamily = ["origin and probe", "disk detector", "strain", "ACOM", "diffraction groups", "phase reference",
                               "phase matching", "phase mapping", "minimum object size", "precipitate thickness",
                               "precipitate variants", "parallax", "ptychography"]

    /// Mutation: the `resetAnalysisSettingsIfNewDataset` call dropped from `activate` (every family carries over), or one
    /// owner dropped from it (that family is named).
    func testAnotherDatasetStartsWithEverySettingAtItsDefault() async {
        let state = AppState(), fresh = AppState()
        keep += [state, fresh]
        await openOther(in: state)
        setEverySetting(of: state)
        XCTAssertEqual(differences(state, from: fresh), everyFamily, "precondition: every family is off its default")

        await state.openDemoFixture()
        XCTAssertEqual(state.descriptor?.filePath, DemoFourDDataSource.descriptor.filePath, state.statusText)
        XCTAssertEqual(differences(state, from: fresh), [], "carried over from the previous dataset")
    }

    /// The same dataset opened again (a promote, a reopen) keeps what the user set.
    /// Mutation: the path comparison dropped (a reset on every activation).
    func testAReopenOfTheSameDatasetKeepsTheSettings() async {
        let state = AppState(), expected = AppState()
        keep += [state, expected]
        await state.openDemoFixture()
        setEverySetting(of: state)
        setEverySetting(of: expected)
        await state.openDemoFixture()
        XCTAssertEqual(differences(state, from: expected), [])
    }

    /// A cancelled open clears the descriptor, not the settings: the next dataset must still reset them.
    /// Mutation: the comparison made against `descriptor` with nil read as "nothing was open".
    func testACancelledOpenDoesNotHideTheChangeOfDataset() async {
        let state = AppState(), fresh = AppState()
        keep += [state, fresh]
        await state.openDemoFixture()
        setEverySetting(of: state)
        await state.discardPartialLoad()
        XCTAssertNil(state.descriptor, "precondition")
        await openOther(in: state)
        XCTAssertEqual(differences(state, from: fresh), [])
    }

    /// The new dataset's own session file wins over the reset, and only for what it records.
    /// Mutation: the reset moved after `loadSessionSnapshot` in `activate`.
    func testTheSessionOfTheNewDatasetWinsOverTheReset() async throws {
        let suite = "mac4dstem.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnalysisSettingsPerDataset-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sidecar = directory.appendingPathComponent("demo.mac4dstem.h5")

        var reference = PhaseReferenceSettings()
        reference.kMaxInvAngstrom = 1.2
        var matching = PhaseVectorSettings()
        matching.minimumMatchedVectors += 2
        let al = try XCTUnwrap(CrystalModelLibrary.model(id: "al_fcc"))
        let setup = PhaseSetupRecord(phases: [PhaseMappingSlot(model: al, isMatrix: true, u: 0, v: 0, w: 1)],
                                     reference: reference, matching: matching, cifSources: [:], orientationSource: .typedZones)
        let writer = AppState()
        writer.recordLineageRun(kind: "phase_mapping", parameters: [
            "phases": "Al", PhaseSetupRecord.lineageKey: try XCTUnwrap(setup.jsonString),
        ])
        let lineage = writer.replay.lineage
        let demo = DemoFourDDataSource.descriptor
        try BraggVectorEMDWriter.mergeCalibration(
            PixelCalibration(), qWidth: demo.qx, qHeight: demo.qy, to: sidecar, loadSpecification: .fullExtent,
            replayRecord: SessionReplayRecord(steps: lineage.projection().steps, lineage: lineage))

        let locator = SessionSidecarLocator(defaults: defaults)
        let state = AppState(sessionSidecar: locator)
        keep += [writer, state]
        await openOther(in: state)
        setEverySetting(of: state)
        locator.adopt(sidecar, for: demo)
        await state.openDemoFixture()

        XCTAssertEqual(state.phaseMapping.phases.map(\.model.id), ["al_fcc"], state.activityLog.messages.joined(separator: "\n"))
        XCTAssertEqual(state.phaseMapping.reference, reference)
        XCTAssertEqual(state.phaseMapping.matching, matching)
        XCTAssertEqual(state.phaseMapping.orientationSource, .typedZones)
        XCTAssertEqual(state.ptychography.defocusAngstrom, 0, "the session records no defocus, so the default stands")
    }

    /// The EDS room's typed thickness is the specimen's: another file starts without it, the same file and the k-factor
    /// uncertainty keep. Mutation: the `dropThicknessOfAnotherFile` call dropped from `attachSpectrumImage`.
    func testAnotherSpectrumImageStartsWithoutTheTypedThickness() {
        func image(_ path: String) -> LoadedSpectrumImage {
            let demo = DemoSpectrumImageSource.make()
            var metadata = demo.metadata
            metadata.filePath = path
            return LoadedSpectrumImage(image: demo.image, metadata: metadata, energyAxis: demo.energyAxis)
        }
        let state = AppState()
        keep.append(state)
        state.attachSpectrumImage(image("/synthetic/a.emd"))
        state.edx.changeMethod {
            $0.thickness = QuantificationMethod.Thickness(nanometres: 80, sigmaNanometres: 8)
            $0.sigmaK = 0.1
        }
        state.attachSpectrumImage(image("/synthetic/a.emd"))
        XCTAssertEqual(state.edx.method.thickness?.nanometres, 80, "the same file keeps it")

        state.detachSpectrumImage()   // what another cube's open does before its own image is attached
        state.attachSpectrumImage(image("/synthetic/b.emd"))
        XCTAssertNil(state.edx.method.thickness, "the previous specimen's thickness")
        XCTAssertEqual(state.edx.method.sigmaK, 0.1, "the microscope's k-factor uncertainty stays")
        state.detachSpectrumImage()
    }
}
