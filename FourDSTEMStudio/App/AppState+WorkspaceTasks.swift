//
//  AppState+WorkspaceTasks.swift
//  The workspaces and their one primary task: changing the mode, whether the task can run, and running it.
//

import DiffractoOrientation
import Foundation
import ShellEDXModel
import ShellLayout
import ShellMetal
import ShellSpectroscopy
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import CuboPhase
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    var productWorkflowReadiness: ProductWorkflowReadiness {
        let readyKinds = Set(calibrationSession.readiness.items.compactMap { item in
            item.status.isReady ? item.kind : nil
        })
        return ProductWorkflowReadiness(
            hasOriginProbe: readyKinds.contains(.originProbe),
            hasOrigin: calibrationSession.calibration.originProvenance.readinessProvenance != nil
                && calibrationSession.calibration.originFitIsSane,
            hasTypedPtychographyProbeRadius: ptychography.typedProbeRadiusPixels != nil,
            hasRotation: readyKinds.contains(.rotation),
            hasQScale: readyKinds.contains(.qScale),
            hasRScale: readyKinds.contains(.rScale),
            hasVoltage: calibrationSession.hasUsableVoltage,
            hasValidDiskDetectionSettings: diskDetectionConfigurationIsValid,
            hasBraggVectors: hasCurrentBraggVectors,
            hasACOMMaterial: acomSession.modelSelection != .none,
            hasSupportedACOMMaterial: resolvedACOMModel != nil,
            hasPhysicalACOMScale: acomScaleSemantics.provenance.isPhysical,
            wantsLearnedDetector: learnedDetection.detectorClass == .learned,
            hasLearnedDetectorAsset: LearnedDiskDetector.bundledAssetURL() != nil,
            phaseListRefusal: phaseMapping.runRefusal,
            disksNotUsableReason: Self.disksNotUsableReason(
                hasDisks: resultPresentation.braggVectors != nil, settingsAreStale: diskDetectionSettingsAreStale,
                storedDisksNote: storedDisksNotUsedNote)
        )
    }

    // `recordedReplayStep(for:)` — which run a task's product is judged by — is
    // lineage logic and lives in `AppState+Lineage.swift`.

    /// A kind with no settings signature (phase mapping, groups) is judged by the lineage path
    /// (`lineagePathOnlySignature`); `currentReplaySignature` (AppState+Lineage) adds calibration.
    func settingsReplaySignature(for mode: AnalysisMode) -> [String: String]? {
        if let pathOnly = lineagePathOnlySignature(for: mode) { return pathOnly }
        let acomSignature = ReplayStepPlan.ACOMReplayPlan.currentSignatureIfResolved(
            model: resolvedACOMModel, scale: acomScaleSemantics.invAngstromPerPixel,
            backend: acomSession.effectiveBackend.rawValue, scope: acomSession.scope, quality: acomSession.quality,
            refinesInPlaneAngle: acomSession.refinesInPlaneAngle)
        return ProductWorkflow.currentReplaySignature(for: mode, virtualDetectorShape: resultPresentation.virtualShape.rawValue, aperture: aperture,
            dpcOriginReference: calibrationSession.calibration.hasFittedOrigin ? "calibrated origins" : "global center", diskKernel: probeKernel,
            diskParams: diskDetection.diskParams, learnedDetectorParameters: learnedDetection.replayParameters(for: learnedDetection.detectorClass),
            strainSignature: strain.currentReplaySignature, acomSignature: acomSignature,
            diskPeaksProvenance: resultPresentation.braggVectors?.detectionProvenance,
            ptychographySettings: ptychography.replaySettings, ptychographyProbeRadius: ptychographyProbeRadius,
            parallaxSignature: phaseContrast.parallaxCurrentSignature)
    }

    func changeMode(_ mode: AnalysisMode) {
        // v2.5 step 3c: the published product survives a task switch on its
        // own; the navigation relabel cache that used to live here is gone.
        navigation.analysisMode = mode
        navigation.workspaceArea = mode.workspaceArea
        presentProductForEnteredMode(mode)   // owner card S5 (2): no stale map before a mode's first run
        if mode == .acom, acomSession.scope == .selectedRegion {
            acomSession.regionSelectionActive = true
            Task { await ensureScanNavigator() }
        }
    }

    /// Navigate at the product level without starting scientific work. Whole-
    /// scan operations are always launched from an explicit action in their
    /// task panel, so moving around the app is immediate and side-effect free.
    func selectWorkspace(_ area: WorkspaceArea) {
        guard !isWorkspaceWithheld(area) else { return }   // a 4D room in a spectrum-only window
        navigation.workspaceArea = area
        if let preferred = area.defaultAnalysisMode,
           !area.analysisModes.contains(navigation.analysisMode) {
            changeMode(preferred)
        } else if !area.analysisModes.isEmpty {
            // The current task already belongs to the destination (menu Go to <room>, the shortcuts),
            // so `changeMode` did not run: present the room's own result here, as it would
            // (polish lane R). Idempotent by design — an own product on screen is left alone.
            presentProductForEnteredMode(navigation.analysisMode)
        }
    }

    /// Review e6: whether the current room has a primary task at all — the
    /// same cases in which the toolbar (`WorkspaceView.primaryActionTitle`)
    /// shows a verb, and the same branches `runPrimaryWorkspaceTask` acts on.
    var hasPrimaryWorkspaceTask: Bool {
        switch navigation.workspaceArea {
        case .prepare:
            return !calibrationSession.calibration.hasFittedOrigin
                || !calibrationSession.calibration.hasRotation
        case .image, .braggDisks:
            return true
        case .map:
            return [.strain, .acom, .phaseMapping].contains(navigation.analysisMode)
        case .reconstruct:
            if navigation.analysisMode == .dpc || navigation.analysisMode == .singleslicePtychography {
                return true
            }
            return phaseContrast.parallaxPreprocess == nil
                || phaseContrast.parallaxAlignment?.isComplete != true
                || phaseContrast.parallaxHigherOrderFit == nil
                || phaseContrast.parallaxCorrection == nil
                || !parallaxStage4IsComplete(phaseContrast)
        case .spectroscopy:   // Quantify (v5.0 R3)
            return hasSpectrumImage
        case .results:
            return false
        }
    }

    /// Review e6: the ONE answer to "may the primary task run now" that the
    /// Analysis › Run Current Task menu item (⌘R) binds to — a verb exists,
    /// the dataset is open, nothing is running, and (outside Prepare and
    /// Results, as in the toolbar) `ProductWorkflow.readiness` says ready.
    var canRunPrimaryWorkspaceTask: Bool {
        // The Spectroscopy room's Quantify runs on a spectrum image alone, with no 4D cube and no readiness check.
        if navigation.workspaceArea == .spectroscopy { return hasSpectrumImage && !isBusy && !edx.isBusy && edx.canQuantify }
        guard hasDataset, !isBusy, hasPrimaryWorkspaceTask else { return false }
        if navigation.workspaceArea != .prepare && navigation.workspaceArea != .results {
            guard case .ready = ProductWorkflow.readiness(
                for: navigation.analysisMode, readiness: productWorkflowReadiness
            ) else { return false }
        }
        return true
    }

    /// The prominent, user-facing action for the current workspace. This is
    /// intentionally separate from `runCurrentAnalysis`, whose legacy contract
    /// only refreshes lightweight/cached views for some modes. A run that
    /// returns `.failed(reason)` puts the reason in `statusText` (review e6:
    /// phase mapping's refusals were returned and never shown).
    @discardableResult
    func runPrimaryWorkspaceTask() async -> AnalysisRunOutcome? {
        var outcome: AnalysisRunOutcome?
        let statusBefore = statusText   // a run that reported its own failure (presentComputeFailure) keeps its richer line
        switch navigation.workspaceArea {
        case .prepare:
            if !calibrationSession.calibration.hasFittedOrigin {
                await calibrateOrigin()
            } else if !calibrationSession.calibration.hasRotation {
                await calibrateRotation()
            }
        case .image:
            // Compute Image (owner 2026-10-07, "yes compute image should be back!"): the full-detector pass, recorded as a step.
            if navigation.analysisMode == .diffractionGroups {
                outcome = await runDiffractionGroups()
            } else {
                outcome = await runVirtualDetector()
            }
        case .braggDisks:
            outcome = await runDiskDetection()
        case .map:
            switch navigation.analysisMode {
            case .strain: outcome = await runStrainMapping()
            case .acom: outcome = await runACOM()
            case .phaseMapping: outcome = await runPhaseMapping()
            default: break
            }
        case .reconstruct:
            if navigation.analysisMode == .dpc {
                await runCurrentAnalysis()
            } else if navigation.analysisMode == .singleslicePtychography {
                outcome = await runSingleslicePtychography()   // v2.5 step 7a: its own task
            } else if phaseContrast.parallaxPreprocess == nil {
                outcome = await prepareParallaxPreview()
            } else if phaseContrast.parallaxAlignment?.isComplete != true {
                outcome = await alignParallaxNextLevel()
            } else if phaseContrast.parallaxHigherOrderFit == nil {
                outcome = fitParallaxAberrations()
            } else if phaseContrast.parallaxCorrection == nil {
                outcome = await correctParallaxPhase()
            } else if !parallaxStage4IsComplete(phaseContrast) {
                outcome = await upsampleParallaxBF()
            }
        case .spectroscopy:
            // Quantify: fit the selected region and record the step (ADR 054 item 8); the fit is live after this.
            await quantifyEDS()
            if let why = edx.fitFailure { outcome = .failed(why) }
        case .results:
            break
        }
        if case .failed(let reason)? = outcome, statusText == statusBefore { statusText = reason }
        return outcome
    }
}
