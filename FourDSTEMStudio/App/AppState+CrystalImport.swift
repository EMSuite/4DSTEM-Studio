//
//  AppState+CrystalImport.swift
//  Importing a crystal structure (CIF) for orientation and phase mapping.
//

import Foundation
import ShellLayout
#if canImport(DSTEMCore)   // absent when a tools/ harness compiles this file into one module
import DSTEMCore
import DSTEMSession
#endif

extension AppState {

    /// Reads and parses a local CIF file, adding the result to this run's
    /// imported-phase-model list and selecting it. Reading/parsing is Core's
    /// job even though it is triggered from a picker — `CIFModelImport` does the
    /// parsing, this just owns the file access and the resulting state.
    /// Failure here is routed like opening a dataset (`present`, the
    /// window-modal path), not `presentComputeFailure`: a bad CIF is a fresh
    /// file that never entered analysis state, so there is nothing mid-step
    /// to keep usable — same category as a corrupt or unreadable dataset
    /// file. `CIFModelImportError.errorDescription` names the offending tag,
    /// value, symbol, or point group, so the modal shows a specific reason.
    /// Returns the model it parsed (nil on a refusal) so a caller adds exactly
    /// that model — never `importedCrystalModels.last`, which is another
    /// model after a refusal or an in-place replacement (review e2).
    /// `selectsForOrientation` false is Phase mapping's Add Phase › From CIF: the model joins the imported list and the
    /// Orientation task's crystal stays as it was (mac4DSTEM#312: adding a precipitate made it the crystal the distortion fit
    /// and ACOM took for the matrix).
    @discardableResult
    func importCrystalModel(from url: URL, selectsForOrientation: Bool = true) -> CrystalModel? {
        do {
            return try importCrystalModelOrThrow(from: url, selectsForOrientation: selectsForOrientation)
        } catch {
            presentOpenFailure(error)
            return nil
        }
    }

    /// `importCrystalModel(from:)` without the modal: the error goes to the caller. The agent door's add_phase answers it
    /// as a refusal, since no person is at the alert (mac4DSTEM#192).
    @discardableResult
    func importCrystalModelOrThrow(from url: URL, selectsForOrientation: Bool = true) throws -> CrystalModel {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let text = try String(contentsOf: url, encoding: .utf8)
        let baseName = url.deletingPathExtension().lastPathComponent
        let model = try CIFModelImport.crystalModel(from: text, fileBaseName: baseName)
        if let index = acomSession.importedCrystalModels.firstIndex(where: { $0.id == model.id }) {
            acomSession.importedCrystalModels[index] = model
        } else {
            acomSession.importedCrystalModels.append(model)
        }
        acomSession.importedCIFSources[model.id] = PhaseSetupRecord.CIFSource(text: text, fileBaseName: baseName)
        if selectsForOrientation { acomSession.modelSelection = .imported(model.id) }
        statusText = "Imported phase model \"\(model.displayName)\" from \(url.lastPathComponent)"
        return model
    }
}
