//
//  AlMgSiPhaseListFixture.swift
//  Role: the typed-zones phase list several tests run on: aluminium as the matrix seen along [0 0 1], and one precipitate
//        structure twice, at [0 1 0] (needles end-on) and [0 0 1] (in the foil plane), with the Known variants classifier.
//        A test fixture, not an app preset (#542): the app holds no material's settings.
//

import DiffractoOrientation
import DSTEMCore
import DSTEMSession

extension PhaseMappingProduct {
    /// Replaces the phase list and selects the classifier with that rule's own intensity floor, as the picker does. Nothing else.
    func useAlMgSiPhaseList(precipitate: CrystalModel) {
        guard let matrix = CrystalModelLibrary.model(id: "al_fcc") else { return }
        phases = [
            PhaseMappingSlot(model: matrix, isMatrix: true, u: 0, v: 0, w: 1),
            PhaseMappingSlot(model: precipitate, isMatrix: false, u: 0, v: 1, w: 0),
            PhaseMappingSlot(model: precipitate, isMatrix: false, u: 0, v: 0, w: 1),
        ]
        orientationSource = .typedZones
        if matching.classificationRule != .knownVariants {
            matching.classificationRule = .knownVariants
            reference.minimumIntensityFraction = PhaseMappingRuleDefaults.minimumIntensityFraction(for: .knownVariants)
        }
    }
}
