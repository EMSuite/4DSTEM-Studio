//
//  DatasetSession.swift
//  Role: seam 6 — the one owner of the open
//        dataset, its stale-publish epoch, preview and loading state.
//

import Foundation
#if canImport(DSTEMCore)
import DSTEMCore
#endif
import Observation

@Observable
@MainActor
package final class DatasetSession {

    package nonisolated init() {}

    package private(set) var reader: (any FourDDataSource)?
    package private(set) var fourD: FourDArray?
    package private(set) var datasets: [DatasetDescriptor] = []
    package private(set) var preview: DatasetPreview?

    /// Increments whenever a new dataset is activated or a partial load is
    /// discarded. Long-running work captures this value and refuses to publish
    /// when it no longer matches.
    package private(set) var epoch = 0

    /// Nil during phases whose duration cannot be measured honestly.
    package private(set) var loadingProgress: Double?
    package private(set) var loadingStatus: String?
    package private(set) var isLoading = false
    package private(set) var loadCancellation: AnalysisCancellationToken?
    package private(set) var isCancellingLoad = false

    package var loadWasCancelled: Bool {
        loadCancellation?.isCancelled == true
    }

    package var canCancelLoad: Bool {
        isLoading && loadCancellation != nil && !isCancellingLoad
    }

    package var loadView: LoadView? { fourD?.view }

    package var cubeAndDescriptor: (FourDArray, DatasetDescriptor)? {
        guard let fourD else { return nil }
        return (fourD, fourD.view.descriptor)
    }

    /// Starts dataset replacement at the same point the pre-seam AppState did:
    /// before view validation and before the activation pipeline can suspend.
    package func beginActivation() {
        epoch &+= 1
    }

    /// Installs the exact reader/view pair after synchronous view validation.
    package func install(reader: any FourDDataSource, view: LoadView) {
        let array = FourDArray(reader: reader, view: view)
        self.reader = reader
        self.fourD = array
    }

    /// Records file discovery before activation. The epoch moves with the reader (mac4DSTEM#303): from here on `reader` is the
    /// new file's, so work started on the previous dataset must not publish, and it checks the epoch. It used to move only in
    /// activation, which left a window in which a stale task passed its epoch check against the new reader.
    package func prepare(reader: any FourDDataSource, datasets: [DatasetDescriptor]) {
        epoch &+= 1
        self.reader = reader
        self.datasets = datasets
    }

    package func publishPreview(_ preview: DatasetPreview?) {
        self.preview = preview
    }

    package func clearReaderAndArray() {
        fourD = nil
        reader = nil
    }

    package func clearDatasetListAndPreview() {
        datasets = []
        preview = nil
    }

    package func advanceEpochAfterDiscard() {
        epoch &+= 1
    }

    /// Starts a load and returns its token — the load's claim on this
    /// session's loading state, handed back to `finishLoading(owner:)`.
    @discardableResult
    package func beginLoading(_ status: String) -> AnalysisCancellationToken {
        let token = AnalysisCancellationToken()
        isLoading = true
        loadCancellation = token
        isCancellingLoad = false
        loadingProgress = nil
        loadingStatus = status
        return token
    }

    /// Ends the load that owns `owner`, and only that load. With two loads in
    /// flight the older one's tail used to nil the NEWER load's token and
    /// flag, so Cancel vanished for a load still running (S5). A tail whose
    /// load has been superseded — or already finished — changes nothing and
    /// returns false.
    @discardableResult
    package func finishLoading(owner: AnalysisCancellationToken) -> Bool {
        guard loadCancellation === owner else { return false }
        isLoading = false
        loadCancellation = nil
        isCancellingLoad = false
        loadingProgress = nil
        loadingStatus = nil
        return true
    }

    /// Whether `token` is the load now running, not one that ended or was superseded.
    package func owns(_ token: AnalysisCancellationToken) -> Bool { loadCancellation === token }

    @discardableResult
    package func requestCancellation() -> Bool {
        guard let token = loadCancellation, !isCancellingLoad else { return false }
        isCancellingLoad = true
        token.cancel()
        loadingProgress = nil
        loadingStatus = "Cancelling…"
        return true
    }

    package func beginLoadingStage(_ status: String) {
        guard isLoading else { return }
        loadingProgress = nil
        loadingStatus = status
    }

    package func reportLoadingProgress(_ fraction: Double, _ status: String) {
        guard isLoading else { return }
        loadingProgress = min(1, max(0, fraction))
        loadingStatus = status
    }

    package func mirrorOperationProgress(_ progress: Double?, _ status: String) {
        guard isLoading else { return }
        loadingProgress = progress
        loadingStatus = status
    }
}
