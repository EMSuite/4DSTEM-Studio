//
//  WorkingMapSources.swift
//  Role: the maps the window holds, handed to the session file with what they were made with, and put back into their owners when the
//        session opens (#576). `WorkingMapCodec` knows the file's side, the products know theirs; this is the way between the two.
//
//  Taking a map: only one of the whole scan (`WorkingMapCodec`). Its header is what its run recorded, never the controls as they
//  stand now. Putting a map back: the run's controls first, then the map, because changing a control drops the map it belongs to.
//

import Foundation
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DiffractoCore
#endif
import DiffractoOrientation

extension WorkingMapCodec {

    // MARK: Taking the maps for a save

    @MainActor
    package static func source(of product: StrainProduct, view: LoadSpecification, lineageStep: String?) -> Source? {
        guard let map = product.map else { return nil }
        return .strain(map, StrainHeader(
            context: Context(view: view, lineageStep: lineageStep, calibration: product.calibrationStamp),
            reference: Basis(g1x: map.refG1.x, g1y: map.refG1.y, g2x: map.refG2.x, g2y: map.refG2.y),
            referencePositionCount: map.referencePositionCount, indexedFraction: map.indexedFraction, diagnostics: map.diagnostics,
            inputBasis: product.inputBasis.map { Basis(g1x: $0.g1.x, g1y: $0.g1.y, g2x: $0.g2.x, g2y: $0.g2.y) },
            originProvenance: product.originProvenance, computedWithoutEllipse: product.computedWithoutEllipse,
            qualityReasons: product.qualityReasons))
    }

    /// `model` is the crystal chosen now, which is the map's own: another choice drops the map (`ACOMSession.invalidatePlan`).
    @MainActor
    package static func source(of session: ACOMSession, model: CrystalModel?, view: LoadSpecification, lineageStep: String?) -> Source? {
        guard let map = session.orientationMap, session.lastRunScope == .fullScan, let quality = session.lastRunQuality,
              let semantics = session.lastRunSemantics, let model, model.id == semantics.materialModelID else { return nil }
        let settings = ReplayStepPlan.ACOMReplayPlan.recordedParameters(
            model: model, scale: semantics.scale.invAngstromPerPixel, backend: map.matchingBackend.rawValue, scope: .fullScan,
            quality: quality, refinesInPlaneAngle: session.refinesInPlaneAngle)
        return .orientation(map, OrientationHeader(
            context: Context(view: view, lineageStep: lineageStep, calibration: session.lastRunCalibration),
            matchingBackend: map.matchingBackend.rawValue, symmetry: map.symmetry.rawValue, templateCount: map.templateCount,
            matchedPositionCount: session.lastMatchedPositionCount ?? map.results.count,
            semantics: .init(materialModelID: semantics.materialModelID, materialDescription: semantics.materialDescription,
                             invAngstromPerPixel: semantics.scale.invAngstromPerPixel, scaleProvenance: semantics.scale.provenance.rawValue,
                             materialProvenance: semantics.materialProvenance, originProvenance: semantics.originProvenance,
                             qualityReasons: semantics.qualityReasons),
            settings: settings,
            customCubic: model.source == .custom
                ? .init(structure: session.customStructure.provenanceID, latticeA: session.customLatticeA, atomicNumber: session.customZ) : nil,
            importedPhase: model.source == .imported
                ? .init(modelID: model.id, displayName: model.displayName, source: model.source.rawValue, fingerprint: model.contentFingerprint,
                        isMatrix: false, u: 0, v: 0, w: 1, orientationRelationshipText: "", excitationSlabInvAngstrom: nil,
                        cif: session.importedCIFSources[model.id]) : nil,
            reliabilityThreshold: session.reliabilityThreshold))
    }

    @MainActor
    package static func source(of product: PhaseMappingProduct, view: LoadSpecification, lineageStep: String?) -> Source? {
        guard let map = product.map, let run = product.lastRun, let setup = product.lastSetup, run.region == nil,
              run.orientationSource != .grains else { return nil }
        return .phase(map, structures: product.lastStructureRun, PhaseHeader(
            context: Context(view: view, lineageStep: lineageStep, calibration: run.calibration),
            setup: setup,
            run: .init(phaseSignature: run.phaseSignature, libraryEntryCount: run.libraryEntryCount, matrixEntryIndex: run.matrixEntryIndex,
                       matrixInPlaneDegrees: run.matrixInPlaneDegrees, worstChanceMatchPercent: run.worstChanceMatchPercent,
                       invAngstromPerPixel: run.invAngstromPerPixel, qScaleIsPhysical: run.qScaleIsPhysical, peakCount: run.peakCount,
                       libraryKMaxInvAngstrom: run.libraryKMaxInvAngstrom, learnedRelationships: run.learnedRelationships,
                       excitationSlabs: run.excitationSlabs, matrixDistortion: run.matrixDistortion),
            structureRun: nil))   // `Source.stored` writes it, off the main actor
    }

    // MARK: Putting them back

    @MainActor
    package static func restore(_ map: StrainMap, _ header: StrainHeader, into product: StrainProduct) {
        product.referenceMode = map.diagnostics.referenceMaskApplied ? .selectedRegion : .wholeScan
        product.basisMode = map.diagnostics.automaticBasis ? .automatic : .manual
        if let input = header.inputBasis {
            (product.g1X, product.g1Y, product.g2X, product.g2Y) = (input.g1x, input.g1y, input.g2x, input.g2y)
        }
        product.publish(map, originProvenance: header.originProvenance, withoutEllipse: header.computedWithoutEllipse,
                        qualityReasons: header.qualityReasons, calibration: header.context.calibration,
                        inputBasis: header.inputBasis.map { (g1: (x: $0.g1x, y: $0.g1y), g2: (x: $0.g2x, y: $0.g2y)) })
    }

    /// Puts the orientation map back with the controls of its run. `held` are the models the window and My Phases have; `hold` keeps one
    /// that had to be rebuilt from the CIF text in the file. Returns why its phase model could not be chosen, when it could not: the map
    /// is there all the same, and a new run needs the model first.
    @MainActor
    package static func restore(_ map: OrientationMap, _ header: OrientationHeader, into session: ACOMSession, held: [CrystalModel],
                                hold: (CrystalModel, PhaseSetupRecord.CIFSource?) -> Void) throws(Refusal) -> String? {
        guard let provenance = ACOMQScaleProvenance(rawValue: header.semantics.scaleProvenance),
              case .success(.acom(let run)) = ReplayPlanner.parse(
                .init(kind: StoredWorkingMap.Kind.orientation.rawValue, parameters: header.settings, recorded: .distantPast)) else {
            throw Refusal("it was made with a setting this version does not know")
        }
        // Everything that drops a map when it changes comes before the map.
        var modelRefusal: String?
        if let slot = header.importedPhase {
            switch PhaseSetupRecord.model(for: slot, held: held) {
            case .success(let found):
                hold(found.model, found.rebuiltFrom)
                session.modelSelection = .imported(found.model.id)
            case .failure:
                modelRefusal = "its phase \"\(slot.displayName)\" does not rebuild from the session file, so choose the phase before running it again"
            }
        } else if let cubic = header.customCubic {
            if let family = CrystalPresets.CubicFamily.allCases.first(where: { $0.provenanceID == cubic.structure }) {
                session.customStructure = family
                session.customLatticeA = cubic.latticeA
                session.customZ = cubic.atomicNumber
                session.modelSelection = .customCubic
            } else {
                modelRefusal = "its custom crystal is not known to this version, so choose the phase before running it again"
            }
        } else if CrystalModelLibrary.model(id: run.materialID) != nil {
            session.modelSelection = .library(run.materialID)
        } else {
            modelRefusal = "its phase \"\(header.semantics.materialDescription)\" is no longer in the app, so choose the phase before running it again"
        }
        session.quality = run.quality
        session.refinesInPlaneAngle = run.refinesInPlaneAngle
        if provenance == .exploratory { session.exploratoryScale = header.semantics.invAngstromPerPixel }
        if session.effectiveBackend != map.matchingBackend { session.backend = map.matchingBackend }
        session.scope = .fullScan
        session.reliabilityThreshold = header.reliabilityThreshold

        session.orientationMap = map
        session.hasOrientationMap = true
        session.lastRunScope = .fullScan
        session.lastRunQuality = run.quality
        session.lastRunSemantics = ACOMRunSemantics(
            materialModelID: header.semantics.materialModelID, materialDescription: header.semantics.materialDescription,
            scale: ACOMScaleSemantics(invAngstromPerPixel: header.semantics.invAngstromPerPixel, provenance: provenance),
            materialProvenance: header.semantics.materialProvenance, originProvenance: header.semantics.originProvenance,
            qualityReasons: header.semantics.qualityReasons)
        session.lastRunCalibration = header.context.calibration
        session.lastMatchedPositionCount = header.matchedPositionCount
        return modelRefusal
    }

    /// The record of the run behind a stored phase map.
    @MainActor
    package static func runRecord(from header: PhaseHeader, reference: PhaseReferenceSettings,
                                  matching: PhaseVectorSettings) throws(Refusal) -> PhaseMappingProduct.RunRecord {
        guard let calibration = header.context.calibration else { throw Refusal("its header cannot be read") }
        let run = header.run
        return PhaseMappingProduct.RunRecord(
            phaseSignature: run.phaseSignature, reference: reference, matching: matching, libraryEntryCount: run.libraryEntryCount,
            matrixEntryIndex: run.matrixEntryIndex, matrixInPlaneDegrees: run.matrixInPlaneDegrees,
            worstChanceMatchPercent: run.worstChanceMatchPercent, invAngstromPerPixel: run.invAngstromPerPixel,
            qScaleIsPhysical: run.qScaleIsPhysical, peakCount: run.peakCount, calibration: calibration,
            libraryKMaxInvAngstrom: run.libraryKMaxInvAngstrom, orientationSource: header.setup.restoredOrientationSource,
            learnedRelationships: run.learnedRelationships, excitationSlabs: run.excitationSlabs,
            fitsMatrixDistortion: header.setup.fitsMatrixDistortion ?? false, matrixDistortion: run.matrixDistortion)
    }

    /// Why a map whose run is not in the session's record is not used: its origin or ellipse is not the one in force. (A map whose run is
    /// recorded needs no such test: the record says when the calibration has moved on, and the room shows it.)
    package nonisolated static func calibrationRefusal(_ context: Context, current: PhaseMappingProduct.CalibrationStamp) -> Refusal? {
        context.calibration == current ? nil : Refusal("the origin or the ellipse is not the one it was made with. Run it again")
    }
}
