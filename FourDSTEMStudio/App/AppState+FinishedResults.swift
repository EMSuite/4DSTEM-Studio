//
//  AppState+FinishedResults.swift
//  Role: Gathers the list of finished results (`FinishedResult`) from the maps the window holds, the session file's
//        inventory and the lineage; draws one's small picture; opens one. Nothing is stored here and nothing is computed
//        again: a result opens through its room's own show function, or as the picture the file holds.
//

import DiffractoOrientation
import Foundation
import ShellMetal
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Every finished result of the session, newest first.
    var finishedResults: [FinishedResult] {
        FinishedResultList.results(held: heldResults, saved: sessionInventory.results, lineage: replay.lineage,
                                   inForce: FinishedResultList.InForce(
                                       strainFrame: strainFrameProvenance, dpcFrame: dpcFrameProvenance,
                                       scanStep: calibrationSession.calibration.rPixelSize,
                                       scanStepUnits: calibrationSession.calibration.rPixelUnits,
                                       imagingConditionsDiffer: { [unowned self] in imagingConditionsDiffer(from: $0) }))
    }

    /// The maps the window holds, in the order of the rooms.
    private var heldResults: [FinishedResultList.Held] {
        var held: [FinishedResultList.Held] = []
        func add(_ mode: AnalysisMode, _ caption: String, extent: FinishedResult.Extent = .wholeScan, isStale: Bool = false) {
            let producer = mode.replayKind.flatMap(lineageProducer(ofKind:))
            let recorded = producer?.parameters
                ?? ProductWorkflow.recordedReplayStep(for: mode, in: replay.record.steps)?.parameters
            var changed: [String] = []
            if let recorded, let now = settingsReplaySignature(for: mode) {
                changed = now.keys.filter { recorded[$0] != now[$0] }.sorted()
            }
            if isStale { changed.append("settings") }
            held.append(.init(mode: mode, caption: caption, extent: extent, step: producer?.id, changedSettings: changed,
                              // Groups and phases are not in the linear record, so its silence says nothing about them.
                              isInRecipe: recorded != nil || settingsReplaySignature(for: mode) == nil))
        }
        // The image made by itself when a file opens is no result: it records no run, and nobody asked for it.
        if let image = resultPresentation.heldVirtualImage, image.epoch == datasetSession.epoch,
           let step = lineageNode(named: image.product.provenance["lineage_step"], kind: "virtual_detector")?.id {
            held.append(.init(mode: .virtualDetector, caption: image.product.displayName, extent: .wholeScan, step: step))
        }
        if let groups = diffractionGroups.result {
            add(.diffractionGroups, DiffractionGroupsProduct.groupMapDisplayName(groups: groups.groupCount),
                isStale: diffractionGroups.isStale)
        }
        if strain.map != nil { add(.strain, "Strain · \(strain.component.rawValue)") }
        if acomSession.hasOrientationMap {
            add(.acom, "Orientation · \(ACOMDisplayMode.ipfZ.rawValue)", extent: .init(acomSession.lastRunScope ?? .fullScan))
        }
        if let map = phaseMapping.map {
            let isRegion = phaseMapping.lastRun?.region != nil
            add(.phaseMapping, PhaseMappingProduct.mapDisplayName(candidatePhases: max(0, map.phaseNames.count - 1),
                                                                 partOfScan: isRegion),
                extent: isRegion ? .region : .wholeScan, isStale: phaseMapping.isStale)
        }
        if comField != nil { add(.dpc, "DPC · \(DPCDisplayMode.colorWheel.rawValue)") }
        if phaseContrast.parallaxPreprocess != nil { add(.ptychography, shownParallaxStage.rawValue) }
        if phaseContrast.singleslicePtychography != nil {
            add(.singleslicePtychography, ParallaxResultProduct.iterativePhase.rawValue)
        }
        return held
    }

    /// The stage of a parallax run its room shows on entering (`presentProductForEnteredMode`).
    private var shownParallaxStage: ParallaxResultProduct {
        let remembered = phaseContrast.parallaxResultProduct
        return remembered.isIterative ? .preprocess : remembered
    }

    /// Whether a parallax or ptychography run resolved a scan step, Q scale, voltage, rotation or origin that is not in force
    /// now: the check its replay makes before it runs. No claim about a run recorded on another detector view, whose pixels
    /// are not these.
    private func imagingConditionsDiffer(from node: SessionLineage.Node) -> Bool {
        guard node.frame == SessionLineage.Frame(loadedView.specification),
              case .success(let plan) = ReplayPlanner.parse(SessionReplayRecord.Step(
                  kind: node.kind, parameters: node.parameters, recorded: node.recorded)) else { return false }
        return switch plan {
        case .parallax(let parallax): replayParallaxCalibrationRefusal(parallax) != nil
        case .ptychography(let ptychography): replayPtychographyCalibrationRefusal(ptychography) != nil
        default: false
        }
    }

    // MARK: - Its picture

    /// The small picture of a result: the held map's characteristic view, else the first picture saved of it. Nil when what
    /// the result names is gone. Throws when the session file cannot be read.
    func finishedResultPicture(_ result: FinishedResult) async throws -> RGBAImage? {
        guard let draw = finishedResultDrawing(result) else { return nil }
        return try await Task.detached(priority: .utility) { try draw() }.value
    }

    /// The drawing of that picture: the values are taken here, the work is the closure's, on whatever thread calls it.
    func finishedResultDrawing(_ result: FinishedResult) -> (@Sendable () throws -> RGBAImage?)? {
        if result.isHeld {
            guard let source = heldPictureSource(for: result) else { return nil }
            return { source().flatMap { FinishedResultPicture.picture(of: $0) } }
        }
        guard let saved = result.savedPictures.first?.descriptor, let descriptor else { return nil }
        let url = sessionSidecar.location(for: descriptor)
        return {
            let source: FinishedResultPicture.Source? = switch saved.storage {
            case .scalarFloat32:
                try BraggVectorEMDWriter.loadResultMap(id: saved.id, from: url).map {
                    .scalar(FloatImage(width: $0.width, height: $0.height, pixels: $0.pixels),
                            FinishedResultPicture.colormap(forProductKind: $0.kind))
                }
            case .rgba8:
                try BraggVectorEMDWriter.loadRGBAResultMap(id: saved.id, from: url).map {
                    .rgba(RGBAImage(width: $0.width, height: $0.height, rgba: $0.rgba))
                }
            }
            return source.flatMap { FinishedResultPicture.picture(of: $0) }
        }
    }

    /// What a held result's picture is drawn from.
    private func heldPictureSource(for result: FinishedResult) -> (@Sendable () -> FinishedResultPicture.Source?)? {
        switch result.mode {
        case .virtualDetector:
            guard let product = resultPresentation.heldVirtualImage?.product, case .scalar(let image) = product.payload,
                  product.provenance["lineage_step"] == result.step else { return nil }
            return { .scalar(image, .viridis) }
        case .diffractionGroups:
            guard let groups = diffractionGroups.result else { return nil }
            return { .scalar(DiffractionEmbedding.groupMap(groups), .viridis) }
        case .strain:
            guard let map = strain.map else { return nil }
            let component = strain.component, frame = strainPresentationFrame
            let colormap: ColormapKind = component == .residual || component == .indexed ? .viridis : .rdbu
            return { .scalar(map.presented(in: frame).component(component), colormap) }
        case .acom:
            guard let map = acomSession.orientationMap else { return nil }
            let threshold = acomSession.effectiveReliabilityThreshold
            return { .rgba(map.ipfZImage(maskingReliabilityBelow: threshold)) }
        case .phaseMapping:
            guard let map = phaseMapping.map else { return nil }
            return { .rgba(PhaseMapPresentation.image(map)) }
        case .dpc:
            guard let field = comField, let descriptor else { return nil }
            let (width, height) = (descriptor.rx, descriptor.ry)
            let rotation = calibrationSession.calibration.rotationRad
            let transpose = calibrationSession.calibration.transposeQR ?? false
            return {
                let com = rotation.map {
                    DPC.applyRotation(com: field, width: width, height: height, rotationRad: $0, transpose: transpose)
                } ?? field
                return .rgba(DPC.colorWheelRGBA(com: com, width: width, height: height))
            }
        case .ptychography:
            let stage = shownParallaxStage
            let image: FloatImage? = switch stage {
            case .alignment: phaseContrast.parallaxAlignment?.previewImage
            case .subpixel: phaseContrast.parallaxSubpixel?.croppedBF
            case .correctedPhase: phaseContrast.parallaxCorrection?.correctedPhase
            case .depth: phaseContrast.parallaxDepth?.croppedPlane(at: phaseContrast.parallaxDepthSelectedIndex)
            default: phaseContrast.parallaxPreprocess?.previewImage
            }
            guard let image else { return nil }
            let colormap = stage.displayColormap
            return { .scalar(image, colormap) }
        case .singleslicePtychography:
            guard let reconstruction = phaseContrast.singleslicePtychography else { return nil }
            return { .scalar(reconstruction.objectPhase(), .rdbu) }
        case .disks, nil:
            return nil
        }
    }

    // MARK: - Opening one

    /// Show a result large: a held map in its own room, as its room shows it; one that is only saved, as its saved picture.
    /// Neither runs anything, so the numbers are the ones the run made.
    func openFinishedResult(_ result: FinishedResult) async {
        guard result.isHeld, let mode = result.mode else {
            if let saved = result.savedPictures.first { await openSavedPicture(saved.descriptor) }
            return
        }
        // A pick of a saved picture still being read must not land over this one.
        savedResultPick &+= 1
        if mode == .virtualDetector {
            // Published before the room is entered: Imaging runs the detector again when its image does not fit the controls.
            guard let image = resultPresentation.heldVirtualImage?.product,
                  image.provenance["lineage_step"] == result.step else { return }
            resultPresentation.resultColormap = .viridis
            resultPresentation.publish(image)
        } else {
            // A room keeps a picture of its own kind on screen; a saved one, or a similarity map, is not this result.
            resultPresentation.replaceProduct(nil)
        }
        changeMode(mode)
    }

    /// Show one saved picture, in the colours of what it measures.
    func openSavedPicture(_ picture: SessionResultDescriptor) async {
        await selectSavedSessionResult(picture)
        guard let product = resultPresentation.product, product.origin == .restoredFromSidecar,
              product.kind == picture.kind else { return }
        resultPresentation.resultColormap = FinishedResultPicture.colormap(forProductKind: picture.kind)
    }
}
