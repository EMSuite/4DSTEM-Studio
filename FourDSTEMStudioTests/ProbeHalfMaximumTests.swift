//
//  ProbeHalfMaximumTests.swift
//  The beam's radius at half maximum (#611): right beside strong neighbours and on a speckled disk, where py4DSTEM's
//  `get_probe_size` is not; nil where there is no single disk; and offered on the Origin & probe row, never taken by itself.
//

import XCTest
import DSTEMCore
import DSTEMSession
@testable import FourDSTEMStudio

@MainActor
final class ProbeHalfMaximumTests: XCTestCase {
    private let q = 128

    private func pattern(_ value: (Double, Double) -> Double) -> [Float] {
        (0..<q * q).map { Float(value(Double($0 % q), Double($0 / q))) }
    }

    /// A disk with an edge one pixel wide.
    private func disk(_ x: Double, _ y: Double, atX cx: Double, y cy: Double, radius: Double) -> Double {
        min(1, max(0, radius + 0.5 - hypot(x - cx, y - cy)))
    }

    private func half(_ dp: [Float], x: Float = 64, y: Float = 64) -> Float? {
        ProbeHalfMaximum.radius(meanDP: dp, qy: q, qx: q, centreX: x, centreY: y)
    }

    private func probeSize(_ dp: [Float]) throws -> Float { try XCTUnwrap(OriginCalibration.probeSize(dp: dp, qy: q, qx: q)).r }

    /// Eight disks of 57 % around the beam: py4DSTEM's radius is two thirds too large, the half maximum is the one of the beam alone.
    /// Mutation: the plateau over the whole pattern - red.
    func testNeighboursDoNotMakeTheBeamWider() throws {
        let alone = pattern { disk($0, $1, atX: 64, y: 64, radius: 6) }
        let ringed = pattern { x, y in
            (0..<8).reduce(disk(x, y, atX: 64, y: 64, radius: 6)) { sum, k in
                let angle = Double(k) * .pi / 4
                return sum + 0.57 * disk(x, y, atX: 64 + 20 * cos(angle), y: 64 + 20 * sin(angle), radius: 6)
            }
        }
        XCTAssertEqual(try probeSize(alone), 6, accuracy: 0.1)
        XCTAssertGreaterThan(try probeSize(ringed), 9, "fixture: the neighbours count as beam")
        let radius = try XCTUnwrap(half(alone))
        XCTAssertEqual(radius, 6, accuracy: 0.2)
        XCTAssertEqual(try XCTUnwrap(half(ringed)), radius, accuracy: 0.001)
    }

    /// A disk of 20 px whose pixels lie between a quarter and four quarters: py4DSTEM's radius is 12, the disk is still 20.
    /// Mutation: half the brightest pixel in place of half the plateau - red.
    func testASpeckledDiskKeepsItsRadius() throws {
        var state: UInt64 = 7
        let speckled = pattern { x, y in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let u = Double(state >> 40) / 16_777_216
            return disk(x, y, atX: 64, y: 64, radius: 20) * (0.25 + 0.75 * u * u * u)
        }
        XCTAssertLessThan(try probeSize(speckled), 14, "fixture")
        XCTAssertEqual(try XCTUnwrap(half(speckled)), 20, accuracy: 0.5)
    }

    /// Mutation: the check for rings that rise above half again dropped - the ring-shaped probe reads its core, red.
    func testNoRadiusWhereThereIsNoSingleDisk() throws {
        XCTAssertNil(half(pattern { x, y in
            let r = hypot(x - 64, y - 64)
            return r < 4 ? 1 : (r < 8 ? 0 : (r < 12 ? 0.8 : 0))
        }), "a ring-shaped probe")
        XCTAssertNil(half(pattern { _, _ in 1 }), "a flat pattern")
        XCTAssertNil(half(pattern { _, _ in 0 }), "an empty pattern")
        XCTAssertNil(half(pattern { disk($0, $1, atX: 64, y: 64, radius: 40) }), "wider than a quarter of the detector")
        let alone = pattern { disk($0, $1, atX: 64, y: 64, radius: 6) }
        XCTAssertNil(half(alone, x: 30, y: 30), "the centre is beside the beam")
        for outside in [Float(-1), 128, .nan, .infinity] { XCTAssertNil(half(alone, x: outside), "\(outside)") }
        XCTAssertNil(ProbeHalfMaximum.radius(meanDP: alone, qy: 64, qx: q, centreX: 32, centreY: 32), "a wrong shape")
        var dead = alone
        dead[64 * q + 64] = .nan
        dead[66 * q + 63] = .infinity
        XCTAssertEqual(try XCTUnwrap(half(dead)), 6, accuracy: 0.2, "dead pixels are left out")
    }

    private func originItem(_ state: AppState) throws -> CalibrationReadinessItem {
        try XCTUnwrap(state.calibrationSession.readiness.items.first { $0.kind == .originProbe })
    }

    /// The demo's disks have a radius of 4.5 px; Calibrate Origin measures 6.9, as py4DSTEM does, because the precipitates' disks are
    /// strong. The row says so, the door carries both numbers, and taking the offer is a typed radius like any other.
    /// Mutation: the offer not measured where the origin lands, the flag dropped, or the stored radius replaced by itself - red.
    func testTheRowOffersTheRadiusAndTakesItOnlyWhenAsked() async throws {
        let state = AppState()
        await state.openDemoFixture(calibrated: false)
        await state.calibrateOrigin()
        let session = state.calibrationSession
        XCTAssertEqual(try XCTUnwrap(session.calibration.probeRadius), 6.93, accuracy: 0.01, "py4DSTEM's number stays")
        XCTAssertEqual(session.provenance.probe, .measuredInApp)
        let offer = try XCTUnwrap(CalibrationReadinessReport.probeRadiusOffer(calibration: session.calibration, provenance: session.provenance))
        XCTAssertEqual(offer, 4.41, accuracy: 0.01)

        let row = try originItem(state)
        XCTAssertTrue(try XCTUnwrap(row.flag).contains("at half maximum"), row.flag ?? "")
        XCTAssertTrue(row.detail.contains("check which one fits the beam"), row.detail)
        XCTAssertTrue(CalibrationReadinessRow.isWarning(row, canRestoreFittedOrigin: false))
        XCTAssertEqual(try XCTUnwrap(state.agentCalibration["probe_radius_half_maximum_px"] as? Double), 4.41, accuracy: 0.01)

        await state.useProbeRadius(offer)
        XCTAssertEqual(session.calibration.probeRadius, offer)
        XCTAssertEqual(session.provenance.probe, .manual)
        XCTAssertNil(try originItem(state).flag)
        // `useProbeRadius` keeps the second measure; only the comparison ends.
        XCTAssertNotNil(session.provenance.probeHalfMaximum)
        XCTAssertNil(CalibrationReadinessReport.probeRadiusOffer(calibration: session.calibration, provenance: session.provenance))
    }

    /// The number belongs to the origin in force: a centre set by hand beside the beam has none, and the fitted one brings it back.
    /// Mutation: `setManualOrigin` or `restoreFittedOrigin` does not measure again - red.
    func testTheSecondMeasureFollowsTheOrigin() async throws {
        let state = AppState()
        await state.openDemoFixture(calibrated: false)
        await state.computeDPStatistics()
        let session = state.calibrationSession
        XCTAssertNil(session.provenance.probeHalfMaximum, "no origin yet")
        await state.calibrateOrigin()
        let fitted = try XCTUnwrap(session.provenance.probeHalfMaximum)
        let beam = try XCTUnwrap(session.calibration.meanOrigin)

        state.setManualOrigin(x: beam.x + 8, y: beam.y)
        XCTAssertNil(session.provenance.probeHalfMaximum, "8 px beside a beam of 4.5 px")
        state.setManualOrigin(x: beam.x, y: beam.y)
        XCTAssertEqual(try XCTUnwrap(session.provenance.probeHalfMaximum), fitted, accuracy: 0.001)
        state.setManualOrigin(x: beam.x + 8, y: beam.y)
        state.restoreFittedOrigin()
        XCTAssertEqual(try XCTUnwrap(session.provenance.probeHalfMaximum), fitted, accuracy: 0.001)
    }

    /// Mutation: either limit dropped, a typed radius judged, or the origin's own fit not asked - red.
    func testTheOfferNeedsMoreThanTwentyPerCentAndMoreThanOnePixel() {
        func offer(radius: Float?, half: Float?, probe: CalibrationValueProvenance = .measuredInApp) -> Float? {
            var calibration = Calibration(), provenance = CalibrationProvenance(probe: probe)
            calibration.probeRadius = radius
            provenance.probeHalfMaximum = half
            return CalibrationReadinessReport.probeRadiusOffer(calibration: calibration, provenance: provenance)
        }
        XCTAssertEqual(offer(radius: 15.3, half: 10.9), 10.9, "a public ZrNb scan: strong disks beside the beam")
        XCTAssertEqual(offer(radius: 20.5, half: 27.7), 27.7, "a public SrTiO3 scan: a speckled disk")
        XCTAssertEqual(offer(radius: 20.5, half: 27.7, probe: .sessionSidecar), 27.7, "a session does not say that its radius was typed")
        XCTAssertNil(offer(radius: 1.23, half: 2.1), "less than a pixel")
        XCTAssertNil(offer(radius: 23, half: 20), "15 %")
        XCTAssertNil(offer(radius: 15.3, half: 10.9, probe: .manual), "typed: the person's choice")
        XCTAssertNil(offer(radius: 15.3, half: nil))
        XCTAssertNil(offer(radius: nil, half: 10.9))

        var scattered = Calibration()
        scattered.probeRadius = 15.3
        scattered.origin = OriginMaps(width: 2, height: 1, measuredX: [40, 90], measuredY: [64, 64], fittedX: [65, 65], fittedY: [64, 64])
        var provenance = CalibrationProvenance(probe: .measuredInApp)
        provenance.probeHalfMaximum = 10.9
        XCTAssertFalse(scattered.originFitIsSane, "fixture: 25 px of scatter around a beam of 15")
        XCTAssertNil(CalibrationReadinessReport.probeRadiusOffer(calibration: scattered, provenance: provenance))
    }
}
