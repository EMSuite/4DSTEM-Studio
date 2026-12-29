# Architecture

What the app is made of, how the layers depend on each other and where a new
file goes. Product
scope is `README.md` and `CHANGELOG.md`.

## Layers and the dependency rule

```text
SwiftUI views (UI/)          present state, send user intent           app target
App/ (AppState, PendingLoad, own the window, dispatch, publish         app target
      ProductWorkflow, …)
Session/  → DSTEMSession     replay plan/run/record, sidecar location,  package
                             gates, calibration frame policy, products,
                             residency, recovery, system monitor —
                             no SwiftUI, no AppState
Core/     → DSTEMCore        pure algorithms, reader adapters,          package
                             writers — no SwiftUI, no AppState, no Session
Support/                     export, figures, bridging header           app target
```

The rule that matters is direction: each layer knows nothing above it.
Since 2026-09-03 this is a module boundary, not a convention: `Package.swift`
builds `Core/` as `DSTEMCore` and `Session/` as `DSTEMSession`, standalone
SwiftPM targets whose own comment states the purpose: `swift build` fails the
moment `Core/` reaches upward into `App/`, `UI/` or `Support/` — run as
`tools/run-tests.sh core`. The Xcode app target does not compile them a
second time: it takes the folders `App/`, `UI/`, `Support/` and `Resources/`
and links the packages; `Core/`, `Session/` and `Training/` stand in the project
to be read and belong to no target. So a new file needs no change to the project,
whichever folder it goes to (`ProjectFoldersTests`). The iPad target `FourDSTEMStudioPad` has its
own folder beside them and is empty so far; it will compile the same four. Declarations use the `package` access level throughout (app
and test targets set `SWIFT_PACKAGE_NAME = "$(SRCROOT:file:lower:c99extidentifier)"`, the identity SwiftPM gives the local package from the checkout folder, so a clone in any folder builds; `tools/run-tests.sh inventory` refuses a literal name); a file compiled into
both the app target and a standalone `tools/` harness guards the imports
with `#if canImport(DSTEMCore) import DSTEMCore import DSTEMSession #endif`. `tools/run-tests.sh inventory` backs the UI half: it greps
`UI/*.swift` for `import AppKit` and for
`HSplitView`/`VSplitView`/`NSSplitView`/`NSSplitViewController` and fails if
any appear — the app once aborted at launch in AppKit's update-constraints guard.
Both packages share one Swift 6 concurrency configuration:
`.defaultIsolation(MainActor.self)` — every type is MainActor-isolated by
default, so GPU dispatch and CPU-heavy work must be explicitly marked
`nonisolated` to run off the main thread. A real defect from missing this:
`Core/ML/LearnedDiskDetection.swift`, an extension member without
`nonisolated` that silently inherited `@MainActor` and pinned every progress
callback to the main thread. Bare `swiftc` (most `tools/` harnesses) defaults
to *non*isolated, so a harness without matching isolation flags cannot see
this class of defect — a narrowed, not closed, blind spot per
`tools/lib/sources.manifest`: **the Xcode app build is the only real gate for actor isolation**.

## What it does, by subsystem

**Workflow.** Seven workspaces that follow the data — **Prepare /
Imaging / Bragg Disks / Crystal Maps / Reconstruction / Spectroscopy / Results** (`⌘1…⌘7`; a room's
tasks by Workspace › Next Task and Previous Task, `⌥⌘↓` and `⌥⌘↑`;
`App/ProductWorkflow.swift`'s `WorkspaceArea`; `UI/WorkspaceSettings.swift`
picks each task's inspector controls). A window holds a 4D cube, an EDS spectrum
image (`Session/SpectroscopySession.swift`), or both: `hasDataset` still means a
4D cube, `hasDocument` either; a spectrum-only window offers Spectroscopy and
Results and greys the 4D rooms (`App/AppState+Spectroscopy.swift`). Navigation is side-effect free; whole-scan work starts
only from an explicit primary action, runs detached with live progress and
Cancel, and reports in the infobar.

**Data and display.** HDF5 (`.h5`/`.hdf5`/`.emd` — py4DSTEM, Gatan, HyperSpy
and arbitrary EMD layouts via link traversal), Gatan DM3/DM4, DECTRIS ARINA scans (the `_master.h5` with its data files),
NanoMEGAS blockfiles (`.blo`), NumPy arrays (`.npy`), HyperSpy's `.zspy` (a Zarr store, as a zip archive or a folder),
Direct Electron's movies (`_movie.mrc` with its `_info.txt`), Preview-tier EMPAD RAW/XML and Merlin MIB. The format parsing is
FormatoKit's; `Core/Data/` keeps the app's adapters (HDF5 notes, below). Open with options: scan crop, detector crop, detector bin; streaming residency bounds peak memory
independent of scan size. GPU-rendered viewers with colormap LUTs, log
scaling, per-view contrast/gamma, calibrated 1-2-5 scale bars.

**Virtual imaging and diffraction.** BF/ADF/HAADF presets, draggable annular
aperture, rectangle and point detectors, and the reciprocal operation:
real-space ROIs drive selected-area diffraction.
**Calibration.** Origin (py4DSTEM `get_probe_size` → `get_origin` →
`fit_origin`, over the whole scan or, as its `mask`, over the real-space ROI; an ROI
that does not fix the surface is refused, and one whose surface may be off by more
than the probe radius somewhere in the scan is flagged, two checks py4DSTEM does not
make), R–Q rotation via CoM-curl minimisation with explicit 180°
flip, elliptical distortion (conic and 11-parameter amorphous-ring), Q
calibration against a known crystal. Every value
carries provenance; a fit that fails its gate reports "not quantitative"
rather than a number. Calibration from a different frame is re-referenced or
refused (`SessionCalibrationFramePolicy`).

**DPC / iDPC.** Four views off one cached CoM field; iDPC is quantitative
projected phase only when origin, rotation and both samplings are present.
**Bragg disk detection.** Port of `find_Bragg_disks` with synthetic or
measured probe kernel, hybrid cross-correlation, and pixel / parabolic /
DFT-upsampled subpixel refinement; `ImagoCore.FFT2D` (ImagoKit) is an exact Bluestein
transform for any detector length. Staleness tracking keeps changed settings from
silently feeding strain or ACOM.

**Strain mapping.** py4DSTEM `process/strain`: consensus or manual g₁/g₂,
robust local lattice fits, component-median reference, εxx/εyy/εxy/θ with
unfittable positions as explicit no-data.
**ACOM orientation mapping.** Polar-correlation template matching against a
`CrystalModel` from the shared phase library (EMSuiteUI `ShellPhaseLibrary`:
the Materials Project, the person's CIFs, My Phases) or an imported CIF; the
built-in library (cubic presets, HCP magnesium, 2H-WS₂, custom cubic) remains
as a replay resolver only. CPU and Metal backends with parity gating,
reliability, IPF-Z maps, Euler output in py4DSTEM's frame and convention
(`ACOMEulerFrame`: lab x along the detector rows, SciPy z-x-z of the
orientation matrix's transpose; read as Bunge in reverse order; products
from before 2026-10-31 carry no `euler_frame` key and hold the matcher's
frame, x along the columns). Physical matching requires
calibrated Q sampling; otherwise **Exploratory**. Point-group coverage is
cubic and hexagonal only, by decision: CIFs outside them are refused.
**Parallax and ptychography.** Staged parallax (calibrated virtual-BF
preprocessing → alignment → aberration fitting → CTF correction → subpixel
upsampling → depth sectioning) and a single-slice iterative ptychography
engine, each memory-bounded, cancellable and source-locked to py4DSTEM.

**Sessions, recipes, export.** A `<source>.mac4dstem.h5` sidecar holds named
results, calibration, BraggVectors, the strain, orientation and phase maps
themselves and the replay record; every sidecar
names the oldest reader that interprets it without misreading, and the source
file it belongs to: two sources of one stem (`scan.h5`, `scan.dm4`) never
share a session, the second keeps its own in `scan.dm4.mac4dstem.h5`.
File > Save Session (`App/AppState+SaveSession.swift`) writes all of it at once,
and closing, quitting or opening another file asks first while finished results
are not in the file (`Session/UnsavedWork.swift`, `App/AppState+RunGuard.swift`).
Of a grain map and of a parallax or ptychography reconstruction the file can hold
only a picture, and the question says so.
A map is stored as columns, each with its SHA-256, plus a header that names the
view, the run and what it was computed from (`Core/Data/WorkingMapStore.swift`
holds the file side and no analysis type, `Session/WorkingMapCodec.swift` turns a
run into columns and back). It reopens as a working map only on its own view and
with the disks and the calibration it was made with, or, when the replay record
still holds its run, those the file holds now: the map then reads out of date.
Otherwise the Output and Results
say why, and the stored map stays in the file. The file keeps one map of each analysis, so a save from another
view of the dataset is refused while it holds a map of the first.
Earlier versions open such a file, do not read its maps and keep them when they save. A rehearsal
on a view records a recipe; promote replays it on the full cube,
re-referencing detector-pixel parameters into the source frame and refusing
by name what it cannot re-express. Exports: PNG as displayed, Bragg peaks
CSV, py4DSTEM `BraggVectors`, calibrated reduced `DataCube` with the recipe.

## Data flow: file → screen

1. **Open.** `AppState` picks a reader by what the file is (`FileRouting`: `.dm4`/`.dm3` →
   `DM4Reader`, `.mib`/`.raw`/`.xml` → `VendorRawReaders`, an ARINA master file, a `.blo`, a `.npy`,
   a `.zspy` or a Direct Electron movie → `DetectorScanReader`, any other HDF5 → `H5Reader`; `Core/Data/`). Every reader conforms to `package protocol
   FourDDataSource: Actor`, so file I/O is off the main actor.
2. **Discover.** `reader.discoverPrimaryDataset()` returns a
   `DatasetDescriptor` describing the file's shape/dtype at full extent.
3. **Specify the view.** `LoadSpecification` records what part of the file
   is actually loaded — its own header: "a load is a view, not a new
   dataset". A `LoadView` pairs a descriptor with a specification.
4. **Decode / stream.** `package actor FourDArray` wraps the reader +
   `LoadView`, keeps an LRU pattern cache, and can go "resident" via
   `ResidentCube`, gated by `Session/DatasetResidency.swift` ("nothing
   outside may set `isResident`").
5. **Compute.** Per-mode analysis in `Core/Analysis/` and `Core/Crystal/`.
   Most of the numerics are the kits' (CuboKit, DiffractoKit, ImagoKit), each
   with a CPU path on Accelerate and a Metal path where size pays. The app's
   own GPU work goes through EMSuiteUI's `ShellMetal` (`MetalEngine`, whose
   calls are **synchronous and blocking**, `commit()` + `waitUntilCompleted()`:
   call it only from a background `Task`); the app has no Metal kernels of
   its own.
6. **Publish.** A result becomes a `DisplayedProduct` — pixel payload, a
   `ProductDomain`, a `ProductQuantitativeStatus`, sampling, a flat
   `provenance: [String:String]` and overlays, so UI never infers semantics
   from a display title. `Session/ResultPresentation.swift` (AppState seam 5)
   owns the live one;
   `AppState.publishProduct(...)` (`App/AppState+DisplayedResult.swift`) is the one choke
   point that writes it, and `appState.displayedProduct` is the one read
   site every viewer, comparison and export path uses.
   *What the badge means (2026-12-21, #414, #539).* "Quantitative" needs a
   complete calibration for that family when the run was made, and nothing
   the app itself flags about the run. `AppState.quantitativeVerdict` is the
   one rule; it reads the run's snapshot and gives its reasons, which travel
   in provenance as `quantitative_status_reason`. Strain needs a measured,
   unflagged origin and a detection without warnings; a missing ellipse, a
   missing R–Q rotation ("detector axes") and the share of positions indexed
   are named beside the badge. DPC and iDPC need the fitted origin (the DPC angle
   also the rotation). ACOM angle maps stay "Exploratory" while
   `ACOMAccuracy` says their error is degrees or unmeasured. The rule has no
   threshold of its own: strain's basis RMS, support and condition number are
   shown but do not move the badge. A strain, orientation, phase mapping, DPC
   or ptychography picture says "Out of date" instead once the recorded origin,
   ellipse or Q scale its run read was replaced, or its run left the recipe
   (`AppState.displayedResultOutOfDate`, #576). A saved picture that names no
   run (a phase orientation or reliability map) and a map of part of the scan
   are not judged. A moved control of its task changes only the task's row in
   the sidebar.
7. **Record the recipe.** `Session/SessionReplay.swift` records completed
   runs into a `SessionReplayRecord` — one step per analysis kind, in
   first-run order, not a keystroke log. `Session/ReplayPlan.swift` parses a
   recorded step back into typed parameters for replay/promote; it lives in
   `Session/` because its output vocabulary is App-level workflow state.
8. **Show.** `UI/` renders `appState.displayedProduct` via
   `@Environment(AppState.self)` (`ContentView.swift`) through the one
   SwiftUI↔Metal bridge, `UI/MetalImageView.swift`; a `contentVersion` gates re-upload.
9. **Export / persist.** `Support/ResultExport.swift` writes the images and the scientific bundle,
   `Support/SessionSaving.swift` the session file, py4DSTEM/EMD-compatible HDF5
   (`Core/Data/BraggVectorEMDWriter.swift`: the API, the publish and the attribute names; `SessionSidecarReading`, `SessionSidecarWriting`,
   `CalibratedDataCubeWriter` beside it, all over FormatoKit's `HDF5NewFile`, `HDF5WriteSession` and `EMDDatacubeWriter`). Sidecar-rewriting entry points
   call `gates.sidecarRewriteRefusal()` first (`Session/SessionGates.swift`);
   provenance is composed once per fact, snapshotted at compute time, not
   read live off current calibration.

## Project structure and where files go

Synchronized folders: a file under `App/`, `UI/`, `Support/` or `Resources/` joins the app target, one under
`Core/`, `Session/` or `Training/` its package target. Placement is wiring.

| Putting in… | goes under… |
|---|---|
| App entry, window state (`AppState`), pending load, workspace vocabulary | `FourDSTEMStudio/App/` |
| The agent door: the local, read-only API an agent on this Mac looks through (`docs/agent-door.md`) | `FourDSTEMStudio/App/AgentDoor/` (the app's tools); the door and its MCP bridge are EMSuiteUI's `ShellAgentDoor` and `AgentBridge/` |
| Session state with no UI: replay, sidecars, gates, products, residency, recovery | `FourDSTEMStudio/Session/` (package `DSTEMSession`) |
| App-side reader adapters over FormatoKit, calibration model, EMD writer, product model | `FourDSTEMStudio/Core/Data/` |
| Cancellation (the Metal engine is EMSuiteUI's `ShellMetal`, the FFTs ImagoKit's) | `FourDSTEMStudio/Core/Compute/` |
| Analysis algorithms (virtual detector, solvers, disks, strain, DPC, parallax, ptycho) | `FourDSTEMStudio/Core/Analysis/` |
| Crystal model, CIF import, the ACOM orientation plan and backend choice (cells, presets, scattering factors and the CPU and Metal matcher are DiffractoKit's) | `FourDSTEMStudio/Core/Crystal/` |
| Learned stages: the Core ML inference class and its scan orchestration (C7) | `FourDSTEMStudio/Core/ML/`; the pinned asset and its record JSON in `FourDSTEMStudio/Resources/DiskDetector/` (a folder resource, compiled at load); its session owner `Session/LearnedDetection.swift` |
| EDS spectrum images: opening, line windows, maps, quantification inputs, exports (the science is SpectroKit's) | `FourDSTEMStudio/Core/EDS/`; the room in `FourDSTEMStudio/UI/EDS/` |
| 4D × EDS registration | `FourDSTEMStudio/Core/Spectroscopy/Registration/` |
| Operation lifecycle | `FourDSTEMStudio/Core/Workflow/` |
| SwiftUI views, viewers, controls, inspectors | `FourDSTEMStudio/UI/` |
| Export, figures, bridging header | `FourDSTEMStudio/Support/` |
| Fast unit and workflow-contract tests | `FourDSTEMStudioTests/` |
| Standalone parity, diagnostic and packaging harnesses | `tools/harnesses/<name>/` — classify it in `tools/run-tests.sh` (gated / diagnostic / owner-only) |
| Docs | `docs/` |
| CI | `.github/workflows/` |
| Machine-local data and the fetched py4DSTEM lock | `References/` (gitignored; `tools/lib/fetch-py4dstem.sh` pins the lock commit) |

`References/` is tiered, not bloat: tiny tracked fixtures for every gate;
locally staged representative datasets; multi-GB acceptance data on the
owner's machines; the py4DSTEM source at the pinned commit that `DEVIATION`
notes cite (fetched on demand, not tracked since 2026-09-03).
A new `Core/Data` file must also join the right group in
`tools/lib/sources.manifest` or an existing standalone harness silently
stops compiling against it (Tools and harnesses, below). Apple-Silicon-only
code is guarded with `#if !arch(arm64) #error(...)`, not a silent `#if
arch(arm64)`, so a bare `#if` cannot ship a broken x86_64 slice
(`Core/ML/LearnedDiskDetector.swift`). Ad hoc drawing geometry is expected only
where something is drawn on or beside a scientific image: `UI/PaneOverlays.swift`,
`UI/ApertureOverlay.swift`, `UI/PatternFitOverlay.swift` and `UI/MapLegends.swift`.

Science with a kit equivalent is the kit's, imported from its repo's branch `integration` during the big step, by version range otherwise (`Package.swift`; `Package.resolved` holds the exact commits or versions built): standalone EDS (the fit, quantification) is SpectroKit's (`SpectroCore`, `SpectroEDX`); the file readers, the HDF5 lock (`HDF5Serial`) and libhdf5 are FormatoKit's; the crystallography, ring and ellipse fit, phase mapping and the ACOM matcher are DiffractoKit's; the 4D core (virtual imaging, centre of mass, origins, strain, DPC/iDPC, parallax, ptychography) is CuboKit's; the exact-length FFTs are ImagoKit's. 4D × spectroscopy correlation stays here
(`Core/Spectroscopy/Registration/`, `Session/Spectroscopy*`, the App/UI Spectroscopy room). A fix to EDS science goes to
SpectroKit and arrives by a `chore(deps):` pull request that moves the commit (a tag bump once the kits are released again); the same holds for each kit.

## Ownership today and where it is going

The AppState seams extraction (all seven seams,
complete 2026-09-18) moved every feature's state into one `@Observable`
owner in `Session/` plus one orchestration extension in `App/`; `AppState`
(`App/AppState.swift`; what it derives is in `App/AppState+*.swift`, by subject) now composes those owners plus
the window, publishing glue and the dataset epoch, rather than holding
feature state directly, and `ContentView` reconstructs workflow rules from
it. Current owners (`FourDSTEMStudio/Session/`): `ACOMSession`, `ACOMWorkflow`,
`CalibrationSession`, `DatasetResidency`, `DatasetSession`,
`DiffractionGroupsProduct`, `DiskCentreLabels`, `DiskDetectionProduct`,
`DPCProduct`, `FitOverlayPresentation`, `LearnedDetection`, `LoadedView`,
`OperationCenter`,
`PhaseContrastProduct`, `PhaseMapObjectsBridge`, `PhaseMappingProduct`,
`PrecipitateClassificationProduct`, `PromotionRun`, `QCalibrationRun`,
`RecentDatasets`, `ReplayPlan`, `ReplayRun`, `ResultPresentation`,
`SessionCalibrationFramePolicy`, `SessionGates`, `SessionReplay`,
`SessionSidecarLocator`, `StrainProduct`, `SystemMonitor`,
`WorkspaceRecovery`; each with its own `App/AppState+<Feature>.swift`
orchestration file where cross-owner logic needs one (`+ACOM`,
`+Calibration`, `+DatasetSession`, `+DiffractionGroups`, `+DiskDetection`,
`+DPC`, `+Open`, `+PhaseContrast`, `+PhaseMapping`,
`+Promote`, `+Replay`, `+ResultPresentation`).
The target the seams plan cited goes further
than what shipped: one immutable `ScientificProduct` value type (pixels,
axes, units, frame, calibration snapshot, validity, provenance) with
`ProductPresentation` separate, and a typed task registry shared by live
runs and replay. That unification is not built — the per-feature owner
pattern above is the seams plan's actual, shipped shape.
Rules while extending: no new stored state in `AppState`; a feature names its
owner first; numerical code is split only at scientifically meaningful
boundaries; a commit that grows `AppState.swift` says in its message why no
other home would do (owner, 2026-09-16).

## The UI contract

`UI/` was rebuilt from scratch in SwiftUI in 2026-09-04's migration; the
AppKit-hosted window it replaced was deleted the same day, so there is one UI
again and no flag selects it. Six rules, the first three enforced by
`run-tests.sh inventory`:

1. **SwiftUI only.** No `NSSplitViewController`, no hosted AppKit shell, no
   `NSEvent` monitors, no `NSCursor`, no AppKit layout, no `import AppKit`.
   The one permitted platform bridge is `MetalImageView`, which is written
   with a shared body and a two-line per-OS conformance.
2. **No AppKit shell.** `HSplitView`, `VSplitView`, `NSSplitView` and
   `NSSplitViewController` are banned outright — `HSplitView` was half of a
   launch crash and is macOS-only besides. `inventory`
   greps for all four and for `import AppKit`.
3. **`LayoutPolicy` is the whole number budget.** Every column range, science
   floor, field width, thumbnail ceiling and sheet size is there and nowhere
   else. Outside it, a `.frame` is permitted only as scientific drawing
   geometry — the panes, overlays, scale bars, colorbars, histograms and
   legends, whose sizes are the image's, not the layout's.
4. **No pane focus model.** There is none, and the types that carried the old
   one — `WorkspaceNavigation.focusedPane` and `.inspectorContent` — were
   DELETED on 2026-09-04 (`f8a8c2d`), not merely left unused. Where the old UI switched its
   controls on which pane was "active", UI offers an explicit control;
   `AppState.activePane` survives only as the ROI direction's storage.
5. **No new state on `AppState`.** UI's selection is derived from
   `WorkspaceNavigation`, never stored beside it (`WorkspaceRoute`).
6. **The window is three full-height columns, one job each** (shipped and driven-accepted in
   v4.0.0, 2026-09-23). Left is `WorkspaceSidebar`; right is
   `WorkspaceInspector`'s Settings · Info tabs, in one glass capsule row,
   presented as `.inspector` on the `NavigationSplitView` itself (not on the
   detail view) so it reaches the toolbar like the sidebar does. Both
   collapse completely and run from the toolbar to the window's bottom
   edge; below `LayoutPolicy.datasetWindowMinimumSize` (915 pt, both panels
   at their ideal width plus the science floor) a panel closes before a
   science pane shrinks past it — `WindowAnatomyPolicy` is retired, folded
   into `LayoutPolicy` and `WorkspaceNavigation`. Centre (`WorkspaceView`)
   is the science panes, the infobar (the column's own divider and drag
   handle) and the process area — **there is no canvas header**: the file
   name, the live run, and the room's one primary action (Save to Session,
   Reveal in Finder, the dataset menu) live in the standard toolbar instead
   (`ContentView.windowToolbarContent`), ranked by `.visibilityPriority` so
   the run verb and dataset switcher are the last to overflow as the window
   narrows. Readiness has one home, the Settings tab's first section
   (`UI/CalibrationReadinessRow.swift`). The inspector's row vocabulary is
   `UI/InspectorRows.swift` — flat HIG sections per Apple's own guidance
   (title is the leading disclosure, hairline, one bordered push button per
   row), not cards. Each
   science pane's own header popover (`UI/PaneOverlays.swift`) carries that
   pane's contrast, histogram and gamma controls.
- **Navigation is a source list, settings are forms, and the two containers
  are not interchangeable.** Rule 1's `List(selection:)`/`.listStyle(.sidebar)`
  carries navigation; the decided inspector is one top-level `.columns`
  `Form` with `LabeledContent`,
  `Picker`, `Toggle`, `TextField`, `Slider`, `Button` as system controls, no
  hand-built rows with a `Spacer` between a label and its value.
  `LabeledContent` stacks a multi-element label vertically only inside a
  `Form`, so a row written for one crushes onto one line in the other.
- **Overflow is a finding; truncation is a choice.** A long value truncates
  the way Finder truncates a filename and Xcode truncates with a tooltip;
  text that must be read in full is short by construction or lives on
  `.help`. A gate that cannot see text (`controls(_:)` collects `NSControl`s,
  and no SwiftUI `Text` is one) cannot hold a rule about text.

## Requirements, build, test

- macOS 26+ on Apple Silicon — `MACOSX_DEPLOYMENT_TARGET = 26.0` in every
  build configuration and `.macOS(.v26)` in `Package.swift` (raised from 14
  to 27 on 2026-09-22, lowered to 26 on 2026-10-28 so CI's macos-26 runner
  builds and tests the app); v3.0.0's artefact (floor 14) stays
  downloadable for older systems. Development is on Xcode 27; CI pins
  Xcode 26.6. An API newer than macOS 26.0 sits behind `if #available`.
  No separately installed HDF5.
- Build: open `FourDSTEMStudio.xcodeproj`, scheme `FourDSTEMStudio`, `⌘R`; or
  `xcodebuild -project FourDSTEMStudio.xcodeproj -scheme FourDSTEMStudio -destination 'platform=macOS' build`.
  Tools resolve their own toolchain via `tools/lib/developer-dir.sh`
  (`DEVELOPER_DIR` wins; the Command Line Tools directory is rejected).
- Test: `tools/run-tests.sh unit | scientific | all | inventory | core | campaign | ui` (the script is the roster).
  The `scientific` array in that script is the harness roster; no count is
  stated anywhere else. On-screen verification is a person driving the app
  on real data.
- Never add `CODE_SIGNING_ALLOWED=NO` to a build you intend to launch.

## Tools and harnesses

`tools/run-tests.sh {unit|scientific|core|inventory|campaign|ui|all}`
is the one discoverable entry point over the harness directories. Every directory
must appear in exactly one of five arrays at the top of that script —
`scientific` (CI-gated), `diagnostic` (needs gitignored/machine-local data,
never gated), `owner_only`, `retired`, `support` (`lib`, `release`, `hooks`) — plus `real-data-acceptance`/`package-test`, gated
only under `all`; `inventory` fails on any directory not classified.
Most harnesses are zsh `run.sh` scripts that compile a handful of production
`Core/` sources with `xcrun swiftc`, sourcing `tools/lib/sources.manifest`
first for a dependency-closed file list per named group (see "Project
structure", above). One needing libhdf5 (FormatoKit's three frameworks, assembled side by side from the SwiftPM artifacts by `tools/lib/hdf5-dir.sh`, ad-hoc
signed already) points `FORMATO_HDF5_PATH` at `FormatoLibHDF5.framework/FormatoLibHDF5` there; one needing GPU kernels takes them
from EMSuiteUI's `ShellMetal`. `tools/harnesses/package-test/run.sh` runs a full
`xcodebuild -configuration Release` at the release archive's own
destination/architecture pin, because a prior gate on a generic destination
once stayed green an hour before an archive build failed.
`run-tests.sh` refuses to start `unit`/`scientific` below 4 GB free and
`all`/`campaign` below 8 GB (exit 69); the remedy is clearing regenerable build debris (DerivedData, `.build`), never `References/`. Not
every harness is Swift: `tools/harnesses/disk-detector/` is a Python
fixture check (the training pipeline is not in this repository; the frozen hand-labelled test set is `FourDSTEMStudioTests/Fixtures/DiskDetector/labels/`); `tools/harnesses/comparator-test/` mutation-tests
`tools/harnesses/real-data-acceptance/compare.py` itself, since a comparator that
quietly stopped checking something looks like a passing gate.

## HDF5 notes

Every HDF5 access in the app is FormatoKit's (`HDF5Reader`, `HDF5SlabReader` and `walk` for `H5Reader` and the sidecar reader;
`HDF5NewFile`, `HDF5WriteSession` and `EMDDatacubeWriter` for the sidecar and exports): the kit `dlopen`s `libhdf5.dylib` once and binds every
symbol via `dlsym`, searching `FORMATO_HDF5_PATH` (harnesses), the host's `Frameworks/libhdf5.dylib`, FormatoKit's copy in the app's
`Contents/Frameworks/FormatoLibHDF5.framework` (`FormatoHDF5Library.bundledLibraryPath`; with FormatoLibSZ and FormatoLibAEC, embedded and signed
with the app's identity by Xcode since FormatoKit 0.4.0), then dyld's bare-name lookup. The libraries
are FormatoKit's, not the app's own. The app runs in the App Sandbox with user-selected
read/write and app-scoped bookmarks. Release enables Hardened Runtime; local
Debug builds leave it off so macOS accepts the separately signed closure.
Distribution always uses hardened Release (`tools/release/README.md`). HDF5 access is
serialised process-wide by a lock, not an actor: `HDF5Serial`
(FormatoKit's `HDF5Serial`, public in `FormatoHDF5`; one lock per process, `HDF5SingleLibraryTests`) is acquired and released around every
`H5Reader` public method's body, recursive so a nested entry does not
deadlock and never held across an `await`. The HDF5, SZ and AEC binaries are FormatoKit's signed frameworks (its `NOTICE` says where they come from).

## Known limitations

- Tiles are expanded to float32; native-dtype kernels would cut bandwidth.
  The app always streams; the resident path is reachable only from harnesses.
- Metal commands cannot be interrupted after submission: Cancel discards the
  cancelled run's result immediately while the in-flight command finishes;
  a streaming pass waits out at most one tile.
- A session keeps the disks and the strain, orientation and phase maps as working data; every other result (parallax, ptychography,
  EDS, diffraction groups, a map of grains or of a region) as its picture and record only (#306).
- The origin search starts at the maximum of the smoothed pattern as py4DSTEM's
  `get_origin` does, but counts nothing outside the detector (py4DSTEM repeats the
  edge pixels) and then runs four passes, not one (CuboKit#134). A beam
  whose own middle lies within about half a radius of the detector's edge can lose
  to a strong Bragg disk. The
  probe-size fallback can look usable where py4DSTEM would return NaN.
- No non-Metal fallback; `MetalEngine` (EMSuiteUI) fails fatally without a device.
- R–Q rotation has an inherent 180° ambiguity (Flip 180° in Calibration).
- The MIB and EMPAD readers are less tested than the EMD and DM ones: no real vendor acquisition is in the fixtures.
- An ARINA scan whose files do not state its shape opens with one line for each trigger of the detector, else as a square, and says
  so. It does not open when its patterns make neither; the app cannot ask for the shape yet (#582). A scan without its last data files
  opens with zeros there and names them, when the detector stored the shape or the triggers give it. Flat field and the detector's own
  binning are not applied.
- A blockfile's detector pixel is in centimetres on the camera, so its reciprocal pixel size has to be calibrated.
- A `.npy` states its dimensions and nothing else: every pixel size has to be typed or calibrated, and a stack of patterns opens
  as a square, or as one line when its count makes none, and says so. The app cannot ask for the shape yet (#582).
- Direct Electron's movies were checked on scans of the maker's own software with a simulated camera, on none of a real one. A scan
  that visits positions several times is refused. A `.de5` is HDF5 and goes to `H5Reader`; none was tried.
- Of a `.zspy` with several signals the first 4D one opens; there is no way to pick another. Stores of Zarr format 3 and
  compressors other than Blosc with Zstandard or LZ4 are refused by name.
- Bundle identifier `com.mac4dstem.mac4DSTEM` keys the sandbox container and
  bookmarks; it cannot change again without breaking existing installs.

## Developer notes

- One `@main` in `App/FourDSTEMStudioApp.swift`; the root view is
  `UI/ContentView.swift`. See "The UI contract" above.
- Swift 5 language mode, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`;
  blocking compute types are `nonisolated` and run via `Task.detached`;
  readers are actors; long analyses guard publication with dataset epoch and
  operation token. Never conscript the main thread with `concurrentPerform`
  (the frozen-Detect-All-Disks lesson).
- Debug builds compile the app module AND the `DSTEMCore`/`DSTEMSession` packages at
  `-O` (`Package.swift`), so interactive science is never
  run or benchmarked at `-Onone` — the Friedel origin pass was 93× slower there.
