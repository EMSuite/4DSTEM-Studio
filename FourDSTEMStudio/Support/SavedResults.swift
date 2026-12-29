//
//  SavedResults.swift
//  The results kept in the session file: showing one, comparing two, taking its settings back, and removing one.
//

import AppKit
import DiffractoOrientation
import ShellLayout
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Display any compatible saved scalar/RGBA result without rerunning its
    /// analysis. This changes the in-session selection; the persisted current
    /// item remains the last atomically saved result.
    func selectSavedSessionResult(_ saved: SessionResultDescriptor) async {
        guard let descriptor else { return }
        let url = sessionSidecar.location(for: descriptor)
        let epoch = datasetSession.epoch
        savedResultPick &+= 1
        let pick = savedResultPick
        // The dataset unchanged AND no later pick: two quick picks can finish out of order (mac4DSTEM#303).
        func current() -> Bool { epoch == datasetSession.epoch && pick == savedResultPick }
        do {
            switch saved.storage {
            case .scalarFloat32:
                let map = try await Task.detached(priority: .utility) {
                    try BraggVectorEMDWriter.loadResultMap(id: saved.id, from: url)
                }.value
                await savedResultReadForTesting?(saved)
                guard current(), let map else { return }
                publishRestoredProduct(   // v2.5 step 3b-6
                    kind: map.kind, displayName: map.displayName, valueUnits: map.valueUnits,
                    payload: .scalar(FloatImage(width: map.width, height: map.height, pixels: map.pixels)),
                    pixelSizeRow: map.pixelSizeRow, pixelSizeColumn: map.pixelSizeColumn,
                    pixelUnits: map.pixelUnits, provenance: map.provenance)
            case .rgba8:
                let map = try await Task.detached(priority: .utility) {
                    try BraggVectorEMDWriter.loadRGBAResultMap(id: saved.id, from: url)
                }.value
                await savedResultReadForTesting?(saved)
                guard current(), let map else { return }
                publishRestoredProduct(   // v2.5 step 3b-6
                    kind: map.kind, displayName: map.displayName, valueUnits: map.valueUnits,
                    payload: .rgba(RGBAImage(width: map.width, height: map.height, rgba: map.rgba)),
                    pixelSizeRow: map.pixelSizeRow, pixelSizeColumn: map.pixelSizeColumn,
                    pixelUnits: map.pixelUnits, provenance: map.provenance)
            }
            sessionInventory = SessionSidecarInventory(
                hasSidecar: sessionInventory.hasSidecar,
                hasBraggVectors: sessionInventory.hasBraggVectors,
                hasCalibration: sessionInventory.hasCalibration,
                results: sessionInventory.results,
                currentResultID: saved.id
            )
            resultPresentation.bumpResultVersion()
            statusText = "Viewed saved \(saved.displayName) ← \(url.lastPathComponent)"
        } catch {
            guard current() else { return }
            present(error)
        }
    }

    /// Load a saved product into an immutable comparison slot without changing
    /// the active scientific result or rerunning analysis.
    func loadSavedSessionResult(_ saved: SessionResultDescriptor, into slot: ComparisonSlot) async {
        guard let descriptor else { return }
        let url = sessionSidecar.location(for: descriptor)
        let epoch = datasetSession.epoch
        let pick = (comparisonPicks[slot] ?? 0) &+ 1
        comparisonPicks[slot] = pick
        // The dataset unchanged AND no later pick into this slot (mac4DSTEM#303).
        func current() -> Bool { epoch == datasetSession.epoch && pick == comparisonPicks[slot] }
        do {
            let product: DisplayedProduct?
            switch saved.storage {
            case .scalarFloat32:
                let map = try await Task.detached(priority: .utility) {
                    try BraggVectorEMDWriter.loadResultMap(id: saved.id, from: url)
                }.value
                await savedResultReadForTesting?(saved)
                guard let map else { return }
                let domain = try Self.savedDomain(map.provenance, displayName: map.displayName)
                product = DisplayedProduct(
                    kind: map.kind, displayName: map.displayName,
                    payload: .scalar(FloatImage(width: map.width, height: map.height,
                                                pixels: map.pixels)),
                    domain: domain,
                    sampling: ProductSampling(row: map.pixelSizeRow,
                                              column: map.pixelSizeColumn,
                                              units: map.pixelUnits),
                    valueUnits: map.valueUnits,
                    quantitativeStatus: map.provenance["quantitative_status"]
                        .flatMap(ProductQuantitativeStatus.init)
                        ?? quantitativeStatus(for: map.kind, units: map.valueUnits),
                    provenance: map.provenance
                )
            case .rgba8:
                let map = try await Task.detached(priority: .utility) {
                    try BraggVectorEMDWriter.loadRGBAResultMap(id: saved.id, from: url)
                }.value
                await savedResultReadForTesting?(saved)
                guard let map else { return }
                product = DisplayedProduct(
                    kind: map.kind, displayName: map.displayName,
                    payload: .rgba(RGBAImage(width: map.width, height: map.height,
                                            rgba: map.rgba)),
                    domain: try Self.savedDomain(map.provenance, displayName: map.displayName),
                    sampling: ProductSampling(
                        row: map.pixelSizeRow, column: map.pixelSizeColumn,
                        units: map.pixelUnits
                    ),
                    valueUnits: map.valueUnits,
                    quantitativeStatus: map.provenance["quantitative_status"]
                        .flatMap(ProductQuantitativeStatus.init)
                        ?? quantitativeStatus(for: map.kind, units: map.valueUnits),
                    provenance: map.provenance
                )
            }
            guard current(), let product else { return }
            switch slot {
            case .a: comparisonProductA = product
            case .b: comparisonProductB = product
            }
            statusText = "Loaded \(saved.displayName) into comparison \(slot == .a ? "A" : "B")"
        } catch {
            guard current() else { return }
            present(error)
        }
    }

    /// Empties the comparison (both slots). The saved products stay in the session sidecar; only the side-by-side view goes.
    func clearComparison() {
        comparisonProductA = nil
        comparisonProductB = nil
        statusText = "Cleared the comparison"
    }

    /// Where a saved product lives. Every product saved since before v1.0
    /// records `display_domain`; the shape-guessing fallback for older
    /// sidecars was removed 2026-09-28 (clean-up audit row 4, owner: no
    /// pre-v1.0 sessions in use), so such a product is refused, not guessed.
    static func savedDomain(_ provenance: [String: String], displayName: String) throws -> ProductDomain {
        guard let domain = provenance["display_domain"].flatMap(ProductDomain.init) else {
            throw SimpleError("“\(displayName)” was saved by a version of \(AppName.display) before 1.0 and cannot be compared. Run the analysis again to compare it.")
        }
        return domain
    }

    /// Validated controls available for the scalar map currently selected from
    /// the sidecar. This does not imply that its transient analysis arrays are
    /// resident or recoverable.
    var selectedSavedControlRehydration: SessionControlRehydration? {
        guard let product = resultPresentation.product, product.origin == .restoredFromSidecar else {
            return nil
        }
        let plan = SessionControlRehydration.parse(
            kind: product.kind, provenance: product.provenance
        )
        return plan.isEmpty ? nil : plan
    }

    func applySelectedSavedControls() {
        guard let plan = selectedSavedControlRehydration else { return }
        if plan.ptychographyRetiredMethod != nil {
            // A record made with the difference map (removed 2026-10-01): its controls belong to that algorithm.
            statusText = "This result was made with the difference map, which is no longer offered; no controls were applied."
            return
        }
        if let value = plan.kdeUpsampleFactor { phaseContrast.parallaxKDEUpsampleFactor = value }
        if let value = plan.kdeSigmaPixels { phaseContrast.parallaxKDESigmaPixels = value }
        if let value = plan.kdeLanczosOrder { phaseContrast.parallaxKDELanczosOrder = value }
        if let value = plan.positionIterations {
            phaseContrast.parallaxPositionCorrectionIterations = value
        }
        if let value = plan.kdeLowpass { phaseContrast.parallaxKDELowpass = value }
        if let value = plan.qLowpassInvAngstrom { phaseContrast.parallaxQLowpassInvAngstrom = value }
        if let value = plan.qHighpassInvAngstrom { phaseContrast.parallaxQHighpassInvAngstrom = value }
        if let value = plan.depthAngstrom {
            phaseContrast.parallaxDepthStartAngstrom = value
            phaseContrast.parallaxDepthEndAngstrom = value
            phaseContrast.parallaxDepthPlaneCount = 1
        }
        if let value = plan.depthUseFullFit { phaseContrast.parallaxDepthUseFullFit = value }
        if let value = plan.depthInformationLimit {
            phaseContrast.parallaxDepthInformationLimit = value
        }
        if let value = plan.depthInformationPower { phaseContrast.parallaxDepthInformationPower = value }
        if let value = plan.ptychographyIterations { ptychography.iterations = value }
        if let value = plan.ptychographyStepSize { ptychography.stepSize = value }
        if let value = plan.ptychographyNormalizationMinimum {
            ptychography.normalizationMinimum = value
        }
        if let value = plan.ptychographyFixProbe { ptychography.fixProbe = value }
        if let value = plan.ptychographyConstrainObjectAmplitude {
            ptychography.constrainObjectAmplitude = value
        }
        if let value = plan.ptychographyPurePhaseObject {
            ptychography.purePhaseObject = value
        }
        if let value = plan.ptychographyFixProbeCenterOfMass {
            ptychography.fixProbeCenterOfMass = value
        }
        if let value = plan.ptychographyConstrainProbeAmplitude {
            ptychography.constrainProbeAmplitude = value
        }
        if let value = plan.ptychographyProbeAmplitudeRadius {
            ptychography.probeAmplitudeRadius = value
        }
        if let value = plan.ptychographyProbeAmplitudeWidth {
            ptychography.probeAmplitudeWidth = value
        }
        if let value = plan.ptychographyProbe { ptychography.setProbe(value) }
        let skipped = (plan.ptychographyProbe?.higherOrder.isEmpty == false)
            ? " The stored higher-order probe terms (C21, C23) were not applied: the probe has none, and the applied defocus and C12 came from a fit that also held those terms, so this probe matches neither fit exactly." : ""
        statusText = "Applied saved controls: \(plan.summary). Re-run explicitly to reconstruct.\(skipped)"
    }

    func removeSavedSessionResult(_ saved: SessionResultDescriptor) async {
        guard let descriptor else { return }
        // Removal rebuilds the file, so it is a rewrite too — same gate as
        // the two save paths, asked for the removal it is: removing the last
        // result saved on another view is allowed (review a5). // v2 S7
        if let refusal = gates.sidecarRewriteRefusal(removingKind: saved.kind) {
            present(SimpleError(refusal))
            return
        }
        let url = sessionSidecar.location(for: descriptor)
        let calibration = sessionPixelCalibration(descriptor: descriptor)
        let epoch = datasetSession.epoch
        let token = beginCancellableOperation(
            "Session result removal", status: "Removing \(saved.displayName)…"
        )
        defer { finishCancellableOperation(token) }
        do {
            // Removal rebuilds the file too — it restates the view and the
            // recipe like every other rewrite. // v2 S5
            let specification = loadedView.specification
            let recipe = replay.recordForSaving
            let sourceStamp = SessionSourceStamp(sourcePath: descriptor.filePath, shape: descriptor.shape)
            let lineageOmission = try await Task.detached(priority: .userInitiated) {
                try BraggVectorEMDWriter.removeResult(
                    kind: saved.kind, qWidth: descriptor.qx, qHeight: descriptor.qy,
                    calibration: calibration, from: url,
                    loadSpecification: specification, replayRecord: recipe, source: sourceStamp,
                    cancellation: token
                )
            }.value
            reportLineageOmission(lineageOmission)
            guard isCurrentOperation(token), epoch == datasetSession.epoch else { return }
            sessionSidecar.noteWritten()
            sessionLoadSpecification = specification   // the file now records this view (review a5)
            let inventory = try await Task.detached(priority: .utility) {
                try BraggVectorEMDWriter.loadInventory(from: url)
            }.value
            guard isCurrentOperation(token), epoch == datasetSession.epoch else { return }
            // Decided BEFORE the reread replaces the in-session selection (P3b): the screen changes only when it
            // showed the removed result; a live image, or another saved result in view, stays as it is.
            let inView = sessionInventory.currentResultID
            let displaced = SessionGates.removalDisplacesDisplay(
                displayedOrigin: resultPresentation.product?.origin, currentID: inView, removedID: saved.id)
            sessionInventory = SessionGates.inventory(inventory, keepingInView: inView)
            if displaced, let currentID = inventory.currentResultID,
               let current = inventory.results.first(where: { $0.id == currentID }) {
                await selectSavedSessionResult(current)
            } else if displaced {
                resultPresentation.replaceProduct(nil)
                resultPresentation.bumpResultVersion()
            }
            statusText = "Removed \(saved.displayName) from \(url.lastPathComponent)"
        } catch BraggVectorEMDWriter.WriterError.cancelled {
            guard isCurrentOperation(token) else { return }
            statusText = "Session result removal cancelled"
        } catch {
            guard isCurrentOperation(token), epoch == datasetSession.epoch else { return }
            present(error)
        }
    }
}
