// swift-tools-version: 6.2
// SPDX-License-Identifier: GPL-3.0-only
// DSTEMCore — Core/ compiled as a standalone module (v2.5 step 2, 2026-09-02).
//
// The Xcode app target links these two products (`packageProductDependencies`);
// the package is also what makes `swift build` fail the moment Core/ reaches
// upward into App/, UI/ or Support/, and lets Core build and test from the
// shell without Xcode's DerivedData footprint.
// Settings mirror the app target (Swift 5 mode, MainActor default isolation,
// approachable concurrency, MemberImportVisibility). `tools/run-tests.sh core`
// runs it; CI runs it on every push.
import PackageDescription

/// The settings every target here shares.
let commonSwiftSettings: [SwiftSetting] = [
    // Optimised in Debug too (2026-09-30): the owner runs the Debug build, and a package's Debug is -Onone — the
    // Friedel origin pass ran its FFTs at a crawl there while the app module beside it was -O. `.unsafeFlags` keeps
    // DSTEMCore from resolving as a versioned remote dependency; nothing consumes it that way (it is an
    // `XCLocalSwiftPackageReference "."`).
    .unsafeFlags(["-O"], .when(configuration: .debug)),
    .swiftLanguageMode(.v5),
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InferSendableFromCaptures"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "FourDSTEMStudio",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "DSTEMCore", targets: ["DSTEMCore"]),
        .library(name: "DSTEMSession", targets: ["DSTEMSession"]),
        .library(name: "DSTEMTraining", targets: ["DSTEMTraining"]),
        // The Quick Look rendering and preview card, shared by the two extensions and the unit tests (QuickLook/Shared).
        .library(name: "DSTEMQuickLook", targets: ["DSTEMQuickLook"]),
    ],
    // Standalone EDX (fit, quantification, the spectrum image) lives in SpectroKit since S4 (ADR 064); the file readers
    // (DM4, Velox EMD) and the one HDF5 lock are FormatoKit's since SpectroKit 0.4.0 (2026-10-15). The two move
    // TOGETHER and never apart: a process that linked an older SpectroKit's HDF5Serial beside FormatoKit's would have
    // two locks around one libhdf5 that is not thread-safe. SpectroKit 0.7.0 takes FormatoKit 0.4.0..<0.6.0;
    // since 0.4.0 FormatoKit ships libhdf5 as three dynamic-framework XCFrameworks (FormatoLibHDF5, FormatoLibSZ, FormatoLibAEC) that Xcode
    // embeds in Contents/Frameworks and signs with the app's identity. Every package comes from its branch `integration` while no kit is
    // released (EMSuite process/integration.md); the two Package.resolved files (this package's and the Xcode workspace's) hold the
    // exact commits built, and a `chore(deps):` pull request moves them. Before a release these are version ranges again.
    dependencies: [
        .package(url: "https://github.com/EMSuite/SpectroKit", branch: "integration"),
        .package(url: "https://github.com/EMSuite/FormatoKit", branch: "integration"),
        // The crystallography (cells, CIF, structure factors, the ring and ellipse fit) is DiffractoKit's and the 4D core
        // (virtual imaging, mean and max, centre of mass, origins) CuboKit's since 2026-10-15.
        .package(url: "https://github.com/EMSuite/DiffractoKit", branch: "integration"),
        .package(url: "https://github.com/EMSuite/CuboKit", branch: "integration"),
        // The exact-length 2D FFT (FFT2D) is ImagoKit's ImagoCore since 2026-10-15 (GPL-3.0 from 0.1.1; the app's copy was its origin,
        // the same arithmetic) and FFT1D (ACOM) is ImagoFFT's since 0.1.1. Only DSTEMCore uses it.
        .package(url: "https://github.com/EMSuite/ImagoKit", branch: "integration"),
        // The window shell, controls and Metal image view both apps share (suite task 8). DSTEMCore takes ShellMetal only, for MetalEngine and ColormapKind.
        .package(url: "https://github.com/EMSuite/EMSuiteUI", branch: "integration"),
    ],
    targets: [
        .target(
            name: "DSTEMCore",
            dependencies: [.product(name: "SpectroCore", package: "SpectroKit"),
                           .product(name: "SpectroEDX", package: "SpectroKit"),
                           .product(name: "FormatoCore", package: "FormatoKit"),
                           .product(name: "FormatoDM", package: "FormatoKit"),
                           .product(name: "FormatoEMD", package: "FormatoKit"),
                           .product(name: "FormatoHDF5", package: "FormatoKit"),
                           .product(name: "FormatoEMPAD", package: "FormatoKit"),
                           .product(name: "FormatoMIB", package: "FormatoKit"),
                           .product(name: "FormatoArina", package: "FormatoKit"),
                           .product(name: "FormatoBlockfile", package: "FormatoKit"),
                           .product(name: "FormatoMRC", package: "FormatoKit"),
                           .product(name: "FormatoNPY", package: "FormatoKit"),
                           .product(name: "FormatoHSPY", package: "FormatoKit"),
                           .product(name: "Formato", package: "FormatoKit"),
                           .product(name: "FormatoMSA", package: "FormatoKit"),
                           .product(name: "DiffractoCore", package: "DiffractoKit"),
                           .product(name: "DiffractoScattering", package: "DiffractoKit"),
                           .product(name: "DiffractoGeometry", package: "DiffractoKit"),
                           .product(name: "DiffractoOrientation", package: "DiffractoKit"),
                           .product(name: "CuboCore", package: "CuboKit"),
                           .product(name: "CuboVirtual", package: "CuboKit"),
                           .product(name: "CuboPhase", package: "CuboKit"),
                           .product(name: "CuboParallax", package: "CuboKit"),
                           .product(name: "CuboPtycho", package: "CuboKit"),
                           .product(name: "CuboStrain", package: "CuboKit"),
                           .product(name: "CuboBragg", package: "CuboKit"),
                           .product(name: "CuboEmbedding", package: "CuboKit"),
                           .product(name: "ImagoCore", package: "ImagoKit"),
                           .product(name: "ImagoFFT", package: "ImagoKit"),
                           .product(name: "ImagoFilters", package: "ImagoKit"),   // the EDS room's map filter (macTEM's EDXMapFilter)
                           .product(name: "ShellMetal", package: "EMSuiteUI"),
                           .product(name: "ShellEDXModel", package: "EMSuiteUI")],
            path: "FourDSTEMStudio/Core",
            // No `-DACCELERATE_NEW_LAPACK` any more: the LAPACK call it served (DiffractionEmbedding's `dsyevd_`) is CuboKit's.
            swiftSettings: commonSwiftSettings
        ),
        // Session layer (v2.5 step 2c): calibration state, products, recipes and
        // replay, sidecar location, recovery, residency — no SwiftUI, no AppState.
        .target(
            name: "DSTEMSession",
            dependencies: ["DSTEMCore", .product(name: "SpectroCore", package: "SpectroKit"),
                           .product(name: "SpectroEDX", package: "SpectroKit"),
                           .product(name: "FormatoCore", package: "FormatoKit"),
                           .product(name: "FormatoDM", package: "FormatoKit"),
                           .product(name: "FormatoEMD", package: "FormatoKit"),
                           .product(name: "FormatoHDF5", package: "FormatoKit"),
                           .product(name: "DiffractoCore", package: "DiffractoKit"),
                           .product(name: "DiffractoScattering", package: "DiffractoKit"),
                           .product(name: "DiffractoGeometry", package: "DiffractoKit"),
                           .product(name: "DiffractoOrientation", package: "DiffractoKit"),
                           .product(name: "CuboCore", package: "CuboKit"),
                           .product(name: "CuboVirtual", package: "CuboKit"),
                           .product(name: "CuboPhase", package: "CuboKit"),
                           .product(name: "CuboParallax", package: "CuboKit"),
                           .product(name: "ImagoCore", package: "ImagoKit"),
                           .product(name: "ShellMetal", package: "EMSuiteUI"),
                           .product(name: "ShellEDXModel", package: "EMSuiteUI"),
                           .product(name: "ShellLayout", package: "EMSuiteUI")],
            path: "FourDSTEMStudio/Session",
            swiftSettings: commonSwiftSettings
        ),
        // The Quick Look thumbnail pixels and the preview card (CoreGraphics and SwiftUI over FormatoKit's `Peek`): linked by the
        // QuickLookThumbnail and QuickLookPreview extensions and by the app, whose hosted unit tests read it.
        .target(
            name: "DSTEMQuickLook",
            dependencies: [.product(name: "FormatoPeek", package: "FormatoKit")],
            path: "QuickLook/Shared",
            swiftSettings: commonSwiftSettings
        ),
        // On-device fine-tuning of the learned disk detector (Phase C4a, ADR 048): the held-out split, the
        // detection scorer, the MPSGraph trainer, the model-package writer and the trained-model store. System
        // frameworks only (Metal, MetalPerformanceShadersGraph, CoreML, CryptoKit, Foundation): no package
        // dependency beyond DSTEMCore and CuboBragg. The app target links it (the detector training sheet).
        .target(
            name: "DSTEMTraining",
            dependencies: ["DSTEMCore", .product(name: "CuboBragg", package: "CuboKit")],
            path: "FourDSTEMStudio/Training",
            swiftSettings: commonSwiftSettings
        ),
    ]
)

// The unit tests that need no app, so that they also run in the iPad Simulator. Files stay in FourDSTEMStudioTests, where the Mac app's
// test target compiles them too. Only with DSTEM_PACKAGE_TESTS set: SwiftPM warns about every file of that folder that is not listed
// here, and `core` holds the plain build to zero warnings.
if Context.environment["DSTEM_PACKAGE_TESTS"] != nil {
    package.targets.append(.testTarget(
        name: "DSTEMPackageTests",
        dependencies: ["DSTEMCore", "DSTEMSession", "DSTEMTraining",
                       .product(name: "CuboBragg", package: "CuboKit"),
                       .product(name: "CuboCore", package: "CuboKit"),
                       .product(name: "CuboEmbedding", package: "CuboKit"),
                       .product(name: "CuboParallax", package: "CuboKit"),
                       .product(name: "CuboPtycho", package: "CuboKit"),
                       .product(name: "CuboVirtual", package: "CuboKit"),
                       .product(name: "DiffractoCore", package: "DiffractoKit"),
                       .product(name: "DiffractoGeometry", package: "DiffractoKit"),
                       .product(name: "DiffractoOrientation", package: "DiffractoKit"),
                       .product(name: "DiffractoScattering", package: "DiffractoKit"),
                       .product(name: "ShellMetal", package: "EMSuiteUI"),
                       .product(name: "FormatoCore", package: "FormatoKit"),
                       .product(name: "FormatoDM", package: "FormatoKit"),
                       .product(name: "FormatoEMD", package: "FormatoKit"),
                       .product(name: "FormatoHDF5", package: "FormatoKit"),
                       .product(name: "ImagoCore", package: "ImagoKit"),
                       .product(name: "SpectroCore", package: "SpectroKit"),
                       .product(name: "SpectroEDX", package: "SpectroKit")],
        path: "FourDSTEMStudioTests",
        exclude: ["Fixtures"],
        sources: [
            "ACOMInPlaneRefinementTests.swift",
            "ACOMKitCallSiteTests.swift",
            "ACOMMetalMemoryTests.swift",
            "ACOMMetalPoolTests.swift",
            "ACOMMirrorZoneTests.swift",
            "ACOMScanRouteTests.swift",
            "ACOMScanSelectionTests.swift",
            "ACOMTestSupport.swift",
            "AlMgSiPhaseListFixture.swift",
            "AnalysisOperationControllerTests.swift",
            "BeamStopSidecarTests.swift",
            "BrightFieldDiskImageTests.swift",
            "CIFImportTests.swift",
            "CIFModelIdentityTests.swift",
            "CIFMultiBlockTests.swift",
            "CIFSpaceGroupOrderTests.swift",
            "CalibratedCubeOriginGateTests.swift",
            "CalibrationEllipseValidityTests.swift",
            "CalibrationReReferenceTests.swift",
            "CalibrationReadinessLocaleTests.swift",
            "CompiledModelCacheTests.swift",
            "CrystalMathTests.swift",
            "CuboCalibrationBridgeTests.swift",
            "CuboCallSiteTests.swift",
            "CuboStrainCallSiteTests.swift",
            "DM4ExperimentTests.swift",
            "DM4ReaderBaselineTests.swift",
            "DM4ReadingOptionsTests.swift",
            "DM4ScanFastestTests.swift",
            "DM4StringTagTests.swift",
            "DatacubeDiscoveryTests.swift",
            "DemoEDXFixtureTests.swift",
            "DemoWorkflowTests.swift",
            "DetectionScorerTests.swift",
            "DetectorTrainerTests.swift",
            "DetectorTrainingFlowTests.swift",
            "DiffractionEmbeddingBaselineTests.swift",
            "DiffractionEmbeddingEmbedTests.swift",
            "DiffractionEmbeddingProjectionTests.swift",
            "DiffractionEmbeddingTests.swift",
            "DiffractionEmbeddingTwoPassTests.swift",
            "DiffractoOrientationAdoptionTests.swift",
            "DiskCentreLabelImportTests.swift",
            "DiskDetectionCancellationTests.swift",
            "DiskDetectionContractTests.swift",
            "DiskDetectionFailureTests.swift",
            "DiskDetectorKitTests.swift",
            "ElectronWavelengthTests.swift",
            "EllipseNoisyRingTests.swift",
            "EllipseStopRuleTests.swift",
            "FFT2DArbitraryLengthTests.swift",
            "FitOverlayPresentationTests.swift",
            "H5ReaderBaselineTests.swift",
            "H5ReaderChunkShapeTests.swift",
            "HDF5CalibrationGuardTests.swift",
            "HeldOutSplitTests.swift",
            "HexagonalIPFKeyTests.swift",
            "LabelsAndSidecarScopeTests.swift",
            "LearnedDiskDetectionScanTests.swift",
            "LearnedDiskDetectorRefineAndWindowTests.swift",
            "LearnedDiskDetectorTests.swift",
            "LearnedWindowedDetectionTests.swift",
            "LearnedWindowedFixture.swift",
            "LoadConfigurationTests.swift",
            "MatrixDFTCorrelationTests.swift",
            "MemoryDefaults.swift",
            "MerlinSetOpenTests.swift",
            "MetalViewAppliedStateTests.swift",
            "MethodTests.swift",
            "ModelCacheUsageTests.swift",
            "ModelPackageWriterTests.swift",
            "OldAppNameTests.swift",
            "OpenFileLivenessTests.swift",
            "OriginFitRefusalTests.swift",
            "OriginNonFiniteTests.swift",
            "OriginValidityOverlayTests.swift",
            "OriginWindowPullSidecarTests.swift",
            "OriginWindowSensitivityTests.swift",
            "ParallaxAlignedMeanTests.swift",
            "ParallaxGoldenTests.swift",
            "ParallaxKitBridgeTests.swift",
            "ParallaxProgressAndCancelTests.swift",
            "ParallaxRollPlanesTests.swift",
            "PhaseDiskClaimsTests.swift",
            "PhaseMapChallengedMatrixTests.swift",
            "PhaseMapObjectsTests.swift",
            "PrecipitateSegmentationAnalyticTests.swift",
            "PrecipitateTests.swift",
            "PreprocessExportTests.swift",
            "PresetReflectionsPy4DSTEMTests.swift",
            "ProbeKernelFlatTests.swift",
            "PtychographyBaselineTests.swift",
            "RQLegacyExportLabelTests.swift",
            "RecentDatasetLocationTests.swift",
            "RegisterGateDFixTests.swift",
            "RegistrationTests.swift",
            "ReplayPlanTests.swift",
            "ReplayRunTests.swift",
            "RingShellsDoubleDiffractionTests.swift",
            "SessionCalibrationFramePolicyTests.swift",
            "SessionControlRehydrationTests.swift",
            "SessionReplayTests.swift",
            "ShellAssignmentTests.swift",
            "SidecarAttributeGuardTests.swift",
            "SidecarRecognitionTests.swift",
            "SidecarRelocationTests.swift",
            "SidecarSourceStampTests.swift",
            "SpectroQuantFixtures.swift",
            "StrainBaselineTests.swift",
            "SyntheticSources.swift",
            "TiledDiskDetectionErrorTests.swift",
            "TrainingDoseScaleTests.swift",
            "TrainingTestSupport.swift",
            "UnitDisplayFormatTests.swift",
            "UnreadableFileRoutingTests.swift",
            "VendorRawReaderBaselineTests.swift",
            "VirtualDetectorEmptySelectionTests.swift",
            "VirtualDetectorOffMainTests.swift",
            "WorkingMapCodecTests.swift",
            "WorkingMapStoreTests.swift",
            "WorkspaceRecoveryTests.swift",
        ],
        swiftSettings: commonSwiftSettings
    ))
}
