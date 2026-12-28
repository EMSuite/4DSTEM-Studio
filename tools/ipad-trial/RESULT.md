# One code base for Mac and iPad: result of the trial (plan item 1.9)

28 December 2026. **Yes for both apps**: one folder can feed the Mac and the iPad target. No package module is needed.

Checked: Debug builds, arm64, unsigned, Xcode 26.6. Nothing was launched and no test was run. These branches are throwaway: they take SpectroKit and EMSuiteUI
from local copies (`../ipadexp-kits`), so a clean clone does not resolve.

## Electron Microscopy Studio (2.1a, 2.1b)

- `EMStudioPad` compiles `EMStudio/` and `EMStudioPad/` with `PRODUCT_MODULE_NAME = EMStudio`. Left out of it: `Info.plist`, `Info-Direct.plist`, `macTEM.icon`.
  With all 204 files wrapped in `#if os(macOS)` both targets build (`tools/ipad-trial/wrap.py`, `ipad_target.py`, on the branch of this app).
- Small groups do not work: 53 files without a UI import gave 66 errors, mostly names from files still wrapped.
- All 186 files without AppKit or Sparkle at once: 183 errors in 46 files (list A).
- With stand-ins that do nothing for the Mac-only calls (`EMStudio/App/PadShims.swift`) and 15 of the 18 AppKit files unwrapped too: 139 errors in 19 files, 4 of them
  among the 186 (list B). The Mac app still builds. Each stand-in needs a real iPad answer. Not tried: `EMStudioApp`, `AppDelegate`, `SoftwareUpdate`.

## 4DSTEM Studio (2.2a, 2.3)

- `App`, `UI`, `Support` and `Resources` are four synchronized folders, no file moved (`tools/ipad-trial/four_folders.py`, on the branch of this app). The list of about 140
  exceptions is gone; two entries per target remain, the DiskDetector json and mlpackage, because the target copies that folder as a folder reference.
  `PrivacyInfo.xcprivacy` and `mac4DSTEM.icon` are named resources of the Mac target.
- The Mac app builds with it, and its Resources folder has the same entries as the installed app's. One source line was needed: `import DSTEMCore` in
  `App/SoftwareUpdate.swift`. The old list missed `Core/AppName.swift`, which was therefore compiled twice and hid the missing import.
- `FourDSTEMStudioPad` does **not** build for iPad yet: 124 errors in 16 files (list C). Only the imports of the AppKit files were guarded. More errors may show behind these.

## Packages in the Simulator (1.14, 1.15)

| Target | Errors | Where |
| --- | --- | --- |
| TEMCore, TEMBase, TEMImages, TEMSEM | 0 | |
| TEMSession | 5 | security-scoped bookmark options: `LinkedFiles` 79, `SecurityScopedBookmark` 22, 24, 24, `SessionOpening` 137 |
| DSTEMCore | 1 | `HDF5HelperClient` 65, `NSXPCConnection(serviceName:)`; on iPad HDF5 has to be read in process |
| DSTEMSession | 5 | the same bookmark options: `SessionSidecarLocator` 240, 296, `WorkspaceRecovery` 193, 193, 207 |
| DSTEMTraining | 1 | `DetectorTrainer` 182, `proc_pid_rusage` |
| SpectroKit | 0 | with the iOS line in its manifest |
| ShellMetal | 20 | all in `MetalImageView`; being ported in EMSuiteUI 293 |
| ShellControls | | `ScrollWheel` imports AppKit; being ported in EMSuiteUI 293 |
| ShellLayout | | `LiveAccessibilityText`, `UITestingPlacement` (import AppKit), `PaneSplit` (`onMoveCommand`, `pointerStyle`), `WorkspaceColumn` (`onMoveCommand`) |
| ShellAgentDoor | 8 | `AgentAccessSection` 164 to 187 (NSSavePanel, NSPasteboard), `AgentDoor` 79 (NSRunningApplication) |
| ShellCrystal | 9 | `CrystalEntities` 32, 80, 81 (NSColor), `CrystalView` 130, 132, 234 (NSPasteboard, NSImage, NSEvent) |
| ShellPhaseViews | 1 | `AddPhaseSheet` 86 (`.checkbox`) |
| ShellHelp | 3 | `HelpMenu` 60 (`Window`), 64 (`defaultPosition`), 65 (`restorationBehavior(.disabled)`) |
| ShellSpectroscopy | | `EDXResultsPanel` 116, 143 (`alternatingRowBackgrounds`), `EDXRoomInspector` 309 and `MapDisplayPopover` 95 (`.checkbox`), `FittedTiles` 136, 156 and `VerticalPaneSplit` 78, 98 (`pointerStyle`, `onMoveCommand`), `MapTileView` (`onDeleteCommand`, `keyboardFocusIndicatorColor`) |

`MapDisplayPopover` and the `onMoveCommand` lines of `FittedTiles` and `VerticalPaneSplit` come from a text search, not from the compiler.

## Building with Xcode 26.6

With only an iOS 27.2 runtime installed, `-destination` for the Simulator fails. `-sdk iphonesimulator -target X` with `SYMROOT` and `OBJROOT` works; packages build with
`-scheme X -sdk iphonesimulator`. The `.icon` file does not compile for iPad there, so the trial left the icon out.

In the lists, "`pointerStyle` is inaccessible" and "`PadPointer` has no member" come from the trial's own stand-ins: `pointerStyle` does not exist on iPad.

## List A: Electron Microscopy Studio, 186 files unwrapped, no stand-ins

```text
EMStudio/App/AgentDoorFolder.swift 1
    82 cannot find 'TIASpectraRooms' in scope
EMStudio/App/AgentDoorImage.swift 5
    353 cannot infer contextual base in reference to member 'added'
    353 cannot find 'SessionPanels' in scope
    368 cannot find 'SessionPanels' in scope
    368 'nil' requires a contextual type
    368 cannot infer contextual base in reference to member 'widthChanged'
EMStudio/App/AgentDoorMethods.swift 6
    25 cannot find 'MethodsRecordExport' in scope
    28 cannot find 'MethodsRecordExport' in scope
    30 cannot find 'MethodsRecordExport' in scope
    31 cannot find 'MethodsRecordExport' in scope
    32 cannot find 'MethodsRecordExport' in scope
    39 cannot find 'MethodsRecordExport' in scope
EMStudio/App/AgentFolder.swift 4
    42 'withSecurityScope' is unavailable in iOS
    59 'withSecurityScope' is unavailable in iOS
    74 'withSecurityScope' is unavailable in iOS
    83 'withSecurityScope' is unavailable in iOS
EMStudio/App/AppState+Open.swift 11
    39 cannot find 'openSimulationSessions' in scope
    92 cannot find 'FolderPanels' in scope
    107 cannot find 'TIASpectraRooms' in scope
    111 cannot find 'TIASpectraRooms' in scope
    112 cannot find 'TIASpectraRooms' in scope
    228 cannot find 'TIASpectraRooms' in scope
    230 cannot find 'TIASpectraRooms' in scope
    293 cannot find 'TIASpectraRooms' in scope
    327 'withSecurityScope' is unavailable in iOS
    437 'withSecurityScope' is unavailable in iOS
    531 'withSecurityScope' is unavailable in iOS
EMStudio/App/DiffractionFigureSnapshot.swift 1
    121 cannot find 'ExportPanels' in scope
EMStudio/App/EELSRoomState.swift 2
    61 cannot find type 'MethodsRecordExport' in scope
    139 cannot find 'MethodsRecordExport' in scope
EMStudio/App/ExportCommands.swift 6
    21 generic parameter 'Value' could not be inferred
    21 cannot convert value of type 'KeyPath<Root, Value>' to expected argument type 'Value.Type'
    21 cannot infer key path type from context; consider explicitly specifying a root type
    25 cannot find 'MethodsRecordExport' in scope
    36 cannot find 'ExportPanels' in scope
    39 cannot find 'MethodsRecordExport' in scope
EMStudio/App/ExportSnapshot.swift 2
    447 cannot find 'ExportPanels' in scope
    472 cannot find 'ExportPanels' in scope
EMStudio/App/FFTExportSnapshot.swift 3
    270 cannot find 'ExportPanels' in scope
    285 cannot find 'ExportPanels' in scope
    302 cannot find 'ExportPanels' in scope
EMStudio/App/FolderGrants.swift 4
    133 'withSecurityScope' is unavailable in iOS
    145 'withSecurityScope' is unavailable in iOS
    167 'withSecurityScope' is unavailable in iOS
    170 'withSecurityScope' is unavailable in iOS
EMStudio/App/MapsRoomState.swift 1
    112 cannot find 'ExportPanels' in scope
EMStudio/App/NewSimulation.swift 1
    40 cannot find 'SimulationSessions' in scope
EMStudio/App/PatternsRoomState.swift 1
    156 cannot find 'KikuchiOverlayExport' in scope
EMStudio/App/RelatedFileAccess.swift 1
    28 cannot override 'primaryPresentedItemURL' which has been marked unavailable
EMStudio/App/ResultsExportSnapshot.swift 1
    78 cannot find 'ExportPanels' in scope
EMStudio/App/RoomExportList.swift 18
    196 cannot find 'HyperSpyExportPanel' in scope
    224 cannot find 'PhaseCIF' in scope
    252 cannot find 'HyperSpyExportPanel' in scope
    254 cannot find 'HyperSpyExportPanel' in scope
    256 cannot find 'MethodsRecordExport' in scope
    309 cannot find 'ExportPanels' in scope
    310 cannot find 'ExportPanels' in scope
    311 cannot find 'ExportPanels' in scope
    312 cannot find 'PhaseCIF' in scope
    313 cannot find 'ExportPanels' in scope
    314 cannot find 'ExportPanels' in scope
    315 cannot find 'ExportPanels' in scope
    316 cannot find 'ExportPanels' in scope
    317 cannot find 'ExportPanels' in scope
    323 cannot find 'HyperSpyExportPanel' in scope
    324 cannot find 'HyperSpyExportPanel' in scope
    325 cannot find 'MethodsRecordExport' in scope
    328 cannot find 'ExportPanels' in scope
EMStudio/App/SessionCommands.swift 7
    17 cannot convert value of type 'KeyPath<Root, Value>' to expected argument type 'Value.Type'
    17 generic parameter 'Value' could not be inferred
    17 cannot infer key path type from context; consider explicitly specifying a root type
    24 cannot find 'SimulationSessions' in scope
    27 cannot find 'SimulationSessions' in scope
    31 cannot find 'SessionPanels' in scope
    31 cannot find 'SimulationSessions' in scope
EMStudio/App/SimulationImaging.swift 1
    190 cannot find 'LinkedFilePanels' in scope
EMStudio/UI/AgentSettingsView.swift 1
    35 cannot find 'AgentFolderPanel' in scope
EMStudio/UI/ContentView.swift 1
    79 cannot find 'SystemPaneTextWriter' in scope
EMStudio/UI/DiffractionPrecipitateSection.swift 1
    81 'checkbox' is unavailable in iOS
EMStudio/UI/DiffractionRoom.swift 16
    239 cannot find 'ExportPanels' in scope
    243 cannot find 'ExportPanels' in scope
    348 cannot find type 'DiffractionPatternKeys' in scope
    349 cannot find 'StackFrameKeys' in scope
    349 cannot find 'DiffractionPatternKeys' in scope
    351 cannot find 'CursorKeys' in scope
    368 'MoveCommandDirection' is unavailable in iOS
    479 the compiler is unable to type-check this expression in reasonable time; try breaking up the expression into distinct sub-expressions
    525 cannot find 'ExportPanels' in scope
    536 cannot find 'ExportPanels' in scope
    567 cannot find 'DiffractionKeyedPane' in scope
    579 cannot find 'ModifierKeys' in scope
    1107 'onDeleteCommand(perform:)' is unavailable in iOS
    1109 'onCopyCommand(perform:)' is unavailable in iOS
    1117 'alternatingRowBackgrounds' is unavailable in iOS
    1193 'alternatingRowBackgrounds' is unavailable in iOS
EMStudio/UI/DiffractionRoomInspector.swift 1
    374 cannot find 'PhaseCIF' in scope
EMStudio/UI/DiffractionSidePane.swift 1
    201 'onCopyCommand(perform:)' is unavailable in iOS
EMStudio/UI/EELSRoom.swift 3
    227 'onModifierKeysChanged(mask:initial:_:)' is unavailable in iOS
    1098 'alternatingRowBackgrounds' is unavailable in iOS
    1102 'onCopyCommand(perform:)' is unavailable in iOS
EMStudio/UI/ExportFileNameOption.swift 1
    28 'checkbox' is unavailable in iOS
EMStudio/UI/ExportImageOptions.swift 1
    154 'checkbox' is unavailable in iOS
EMStudio/UI/FFTRoom.swift 3
    38 cannot find type 'FFTKeyPane' in scope
    50 cannot find 'FFTKeyedRoom' in scope
    99 cannot find type 'FFTKeyPane' in scope
EMStudio/UI/FFTRoomInspector.swift 5
    367 'onDeleteCommand(perform:)' is unavailable in iOS
    368 'onCopyCommand(perform:)' is unavailable in iOS
    369 'onMoveCommand(perform:)' is unavailable in iOS
    380 'MoveCommandDirection' is unavailable in iOS
    420 'checkbox' is unavailable in iOS
EMStudio/UI/FFTSourceImagePane.swift 8
    146 'MoveCommandDirection' is unavailable in iOS
    332 type 'PadPointer' has no member 'grabIdle'
    332 type 'PadPointer' has no member 'rectSelection'
    332 'pointerStyle' is inaccessible due to 'internal' protection level
    400 cannot find type 'FFTKeyPane' in scope
    435 cannot find 'FFTPanePress' in scope
    435 cannot infer contextual base in reference to member 'source'
    437 cannot infer contextual base in reference to member 'source'
EMStudio/UI/FFTSpectrumImagePane.swift 4
    514 cannot find type 'FFTKeyPane' in scope
    544 cannot infer contextual base in reference to member 'spectrum'
    544 cannot find 'FFTPanePress' in scope
    546 cannot infer contextual base in reference to member 'spectrum'
EMStudio/UI/ImagePane.swift 5
    40 cannot find type 'AngleArm' in scope
    41 referencing subscript 'subscript(dynamicMember:)' requires wrapper 'Binding<MarkCursorModel>'
    42 referencing subscript 'subscript(dynamicMember:)' requires wrapper 'Binding<MarkCursorModel>'
    114 cannot find 'ImageKeyedRoom' in scope
    339 the compiler is unable to type-check this expression in reasonable time; try breaking up the expression into distinct sub-expressions
EMStudio/UI/ImageRoomMarks.swift 14
    83 cannot find type 'AngleArm' in scope
    90 no exact matches in call to initializer 
    90 cannot infer key path type from context; consider explicitly specifying a root type
    127 'pointerStyle' is inaccessible due to 'internal' protection level
    127 reference to member 'grabIdle' cannot be resolved without a contextual type
    127 reference to member 'rectSelection' cannot be resolved without a contextual type
    191 cannot infer contextual base in reference to member 'moved'
    191 cannot find 'SessionPanels' in scope
    191 'nil' requires a contextual type
    194 cannot find 'SessionPanels' in scope
    202 cannot find 'SessionPanels' in scope
    328 cannot find type 'AngleArm' in scope
    331 cannot find 'AngleArm' in scope
    338 cannot find type 'AngleArm' in scope
EMStudio/UI/ImageRoomMeasure.swift 7
    100 'onDeleteCommand(perform:)' is unavailable in iOS
    103 'onCopyCommand(perform:)' is unavailable in iOS
    104 'onMoveCommand(perform:)' is unavailable in iOS
    120 'MoveCommandDirection' is unavailable in iOS
    214 cannot infer contextual base in reference to member 'widthChanged'
    214 cannot find 'SessionPanels' in scope
    214 'nil' requires a contextual type
EMStudio/UI/ImageRoomParticles.swift 3
    208 'onCopyCommand(perform:)' is unavailable in iOS
    340 type 'PadPointer' has no member 'rectSelection'
    340 'pointerStyle' is inaccessible due to 'internal' protection level
EMStudio/UI/ImageRoomSession.swift 3
    247 cannot find 'SessionPanels' in scope
    251 cannot find 'SessionPanels' in scope
    260 cannot find 'SessionPanels' in scope
EMStudio/UI/IndexingRoom.swift 4
    134 cannot find 'PaneKey' in scope
    136 cannot find 'SystemPaneTextWriter' in scope
    659 'onCopyCommand(perform:)' is unavailable in iOS
    924 'onCopyCommand(perform:)' is unavailable in iOS
EMStudio/UI/MapsRoom.swift 1
    301 'modifiers' is unavailable in iOS
EMStudio/UI/MapsRoomAnalysis.swift 1
    231 'onCopyCommand(perform:)' is unavailable in iOS
EMStudio/UI/MarkCursor.swift 12
    65 'MoveCommandDirection' is unavailable in iOS
    216 cannot find type 'AngleArm' in scope
    221 cannot find type 'AngleArm' in scope
    291 cannot find type 'AngleArm' in scope
    298 cannot find type 'AngleArm' in scope
    324 cannot find type 'AngleArm' in scope
    346 cannot find type 'AngleArm' in scope
    383 cannot find type 'AngleArm' in scope
    397 cannot find type 'AngleArm' in scope
    426 cannot find type 'AngleArm' in scope
    463 cannot infer contextual base in reference to member 'added'
    463 cannot find 'SessionPanels' in scope
EMStudio/UI/PatternsSimulationOverlay.swift 2
    62 cannot find 'KikuchiOverlayExport' in scope
    101 cannot find 'KikuchiOverlayExport' in scope
EMStudio/UI/ResultsRoom.swift 1
    170 'onCopyCommand(perform:)' is unavailable in iOS
EMStudio/UI/ResultsSession.swift 3
    147 'onCopyCommand(perform:)' is unavailable in iOS
    209 cannot find 'ExportPanels' in scope
    243 cannot find 'DatasetLocationActions' in scope
EMStudio/UI/SEMMapPick.swift 3
    117 'modifiers' is unavailable in iOS
    125 cannot find 'ModifierKeys' in scope
    244 'onCopyCommand(perform:)' is unavailable in iOS
EMStudio/UI/SimulationRecordSection.swift 2
    28 cannot find 'MethodsRecordExport' in scope
    29 cannot find 'MethodsRecordExport' in scope
```

## List B: Electron Microscopy Studio, with stand-ins and 15 AppKit files unwrapped

```text
EMStudio/App/AgentFolderPanel.swift 3
    14 cannot find type 'NSOpenPanel' in scope
    15 cannot find 'NSOpenPanel' in scope
    26 cannot find type 'Data' in scope
EMStudio/App/ExportCommands.swift 3
    21 generic parameter 'Value' could not be inferred
    21 cannot convert value of type 'KeyPath<Root, Value>' to expected argument type 'Value.Type'
    21 cannot infer key path type from context; consider explicitly specifying a root type
EMStudio/App/ExportPanels.swift 42
    107 cannot find 'NSSound' in scope
    115 cannot find 'NSPasteboard' in scope
    185 'nil' requires a contextual type
    233 cannot find type 'NSWindow' in scope
    282 cannot find type 'NSWindow' in scope
    283 cannot find type 'NSWindow' in scope
    283 cannot find 'NSApp' in scope
    294 cannot find type 'NSWindow' in scope
    296 cannot find 'NSSound' in scope
    304 cannot find type 'NSSavePanel' in scope
    305 cannot find 'NSSavePanel' in scope
    319 cannot find type 'NSSavePanel' in scope
    324 cannot find type 'NSSavePanel' in scope
    345 cannot find type 'NSSavePanel' in scope
    349 cannot find type 'NSSavePanel' in scope
    350 cannot infer contextual base in reference to member 'commaSeparatedText'
    353 cannot find type 'NSSavePanel' in scope
    354 cannot infer contextual base in reference to member 'commaSeparatedText'
    357 cannot find type 'NSSavePanel' in scope
    358 cannot infer contextual base in reference to member 'commaSeparatedText'
    361 cannot find type 'NSSavePanel' in scope
    362 cannot infer contextual base in reference to member 'commaSeparatedText'
    368 cannot find type 'NSHostingView' in scope
    369 cannot find 'NSHostingView' in scope
    370 cannot find 'NSRect' in scope
    370 cannot infer contextual base in reference to member 'zero'
    375 cannot find type 'NSHostingView' in scope
    376 cannot find 'NSHostingView' in scope
    377 cannot find 'NSRect' in scope
    377 cannot infer contextual base in reference to member 'zero'
    398 cannot find type 'NSApplication' in scope
    398 cannot find type 'NSSavePanel' in scope
    398 cannot find type 'NSWindow' in scope
    399 cannot find 'NSWindow' in scope
    401 'nil' requires a contextual type
    407 cannot find type 'NSWindow' in scope
    454 cannot find type 'NSWindow' in scope
    476 cannot find type 'NSWindow' in scope
    518 cannot find type 'NSWindow' in scope
    540 cannot find type 'NSWindow' in scope
    561 cannot find type 'NSWindow' in scope
    575 cannot find type 'NSWindow' in scope
EMStudio/App/FolderPanels.swift 10
    22 cannot find type 'URL' in scope
    24 cannot find 'NSSound' in scope
    28 cannot find 'NSOpenPanel' in scope
    43 cannot find type 'NSOpenSavePanelDelegate' in scope
    43 cannot find type 'NSObject' in scope
    44 cannot find type 'URL' in scope
    45 cannot find type 'URL' in scope
    47 cannot find type 'URL' in scope
    49 cannot find 'NSLocalizedDescriptionKey' in scope
    49 cannot find 'NSError' in scope
EMStudio/App/HowToCite.swift 5
    75 'Window' is unavailable in iOS
    78 'defaultLaunchBehavior' is unavailable in iOS
    79 'disabled' is unavailable in iOS
    135 cannot find 'NSPasteboard' in scope
    136 cannot find 'NSPasteboard' in scope
EMStudio/App/HyperSpyExportPanel.swift 1
    175 cannot find 'NSSound' in scope
EMStudio/App/KikuchiOverlayExport.swift 15
    93 cannot find 'NSGraphicsContext' in scope
    94 cannot find 'NSGraphicsContext' in scope
    95 cannot find 'NSGraphicsContext' in scope
    96 cannot find 'NSGraphicsContext' in scope
    104 reference to member 'white' cannot be resolved without a contextual type
    111 cannot infer contextual base in reference to member 'white'
    121 cannot find 'NSColor' in scope
    132 cannot find type 'NSColor' in scope
    133 cannot find 'NSShadow' in scope
    134 cannot find 'NSColor' in scope
    136 cannot infer contextual base in reference to member 'zero'
    138 cannot find 'NSFont' in scope
    138 cannot infer contextual base in reference to member 'semibold'
    142 instance method 'size(withAttributes:)' is not available due to missing import of defining module 'UIKit'
    143 instance method 'draw(at:withAttributes:)' is not available due to missing import of defining module 'UIKit'
EMStudio/App/LinkedFilePanels.swift 3
    25 cannot find type 'URL' in scope
    27 cannot find 'NSSound' in scope
    30 cannot find 'NSOpenPanel' in scope
EMStudio/App/MethodsRecordExport.swift 1
    264 cannot find 'NSSound' in scope
EMStudio/App/ModifierKeys.swift 4
    14 cannot infer contextual base in reference to member 'command'
    14 cannot find 'NSEvent' in scope
    16 cannot infer contextual base in reference to member 'option'
    16 cannot find 'NSEvent' in scope
EMStudio/App/PaneKeys.swift 2
    223 cannot find 'NSPasteboard' in scope
    225 cannot infer contextual base in reference to member 'string'
EMStudio/App/PhaseCIF.swift 2
    86 cannot find 'NSSound' in scope
    94 'nil' requires a contextual type
EMStudio/App/RelatedFileAccess.swift 1
    28 cannot override 'primaryPresentedItemURL' which has been marked unavailable
EMStudio/App/SessionCommands.swift 3
    17 cannot infer key path type from context; consider explicitly specifying a root type
    17 cannot convert value of type 'KeyPath<Root, Value>' to expected argument type 'Value.Type'
    17 generic parameter 'Value' could not be inferred
EMStudio/App/SessionPanels.swift 20
    41 cannot find 'NSSound' in scope
    68 cannot find 'NSSound' in scope
    73 cannot find 'NSSavePanel' in scope
    122 cannot find type 'NSWindow' in scope
    139 cannot find type 'NSWindow' in scope
    146 cannot find type 'NSWindow' in scope
    147 cannot find 'NSAlert' in scope
    148 cannot infer contextual base in reference to member 'warning'
    162 cannot find type 'NSWindow' in scope
    162 cannot find type 'NSAlert' in scope
    163 cannot find 'NSWindow' in scope
    165 generic parameter 'T' could not be inferred
    165 trailing closure passed to parameter of type 'MainActor' that does not accept a closure
    173 cannot find 'NSApplication' in scope
    184 cannot find type 'NSOpenSavePanelDelegate' in scope
    202 cannot find 'NSSound' in scope
    221 cannot find type 'NSWindow' in scope
    222 cannot find 'NSAlert' in scope
    223 cannot infer contextual base in reference to member 'warning'
    252 cannot find 'DatasetLocationActions' in scope
EMStudio/App/SimulationSessions.swift 3
    59 cannot find 'NSSound' in scope
    71 cannot find 'NSSound' in scope
    74 cannot find 'NSSavePanel' in scope
EMStudio/App/TIASpectraRooms.swift 5
    22 cannot find type 'URL' in scope
    26 cannot find type 'URL' in scope
    31 cannot find type 'URL' in scope
    47 cannot find 'NSSound' in scope
    50 cannot find 'NSAlert' in scope
EMStudio/App/WindowTabbing.swift 15
    16 cannot find type 'NSViewRepresentable' in scope
    20 cannot find type 'Context' in scope
    20 cannot find type 'NSView' in scope
    22 cannot find type 'Context' in scope
    22 cannot find type 'NSView' in scope
    24 cannot find type 'NSView' in scope
    35 'super' cannot be used in class 'Probe' because it has no superclass
    35 cannot infer contextual base in reference to member 'zero'
    46 method does not override any method from its superclass
    47 'super' cannot be used in class 'Probe' because it has no superclass
    48 cannot find 'window' in scope
    49 cannot infer contextual base in reference to member 'preferred'
    50 'nil' requires a contextual type
    53 cannot find 'NSWindow' in scope
    65 cannot find 'NSApp' in scope
EMStudio/UI/ResultsSession.swift 1
    243 cannot find 'DatasetLocationActions' in scope
```

## List C: 4DSTEM Studio, iPad target

```text
FourDSTEMStudio/App/AgentDoor/AgentFolder.swift 4
    44 'withSecurityScope' is unavailable in iOS
    61 'withSecurityScope' is unavailable in iOS
    76 'withSecurityScope' is unavailable in iOS
    83 'withSecurityScope' is unavailable in iOS
FourDSTEMStudio/App/AgentDoor/AgentFolderPanel.swift 3
    14 cannot find type 'NSOpenPanel' in scope
    15 cannot find 'NSOpenPanel' in scope
    26 cannot find type 'Data' in scope
FourDSTEMStudio/App/AppState+RunGuard.swift 1
    125 cannot find type 'NSApplication' in scope
FourDSTEMStudio/App/CompanionFolderAccess.swift 3
    40 cannot find 'NSOpenPanel' in scope
    68 'withSecurityScope' is unavailable in iOS
    81 'withSecurityScope' is unavailable in iOS
FourDSTEMStudio/App/FourDSTEMStudioApp.swift 12
    18 cannot find 'NSWorkspace' in scope
    476 type annotation missing in pattern
    476 unknown attribute 'NSApplicationDelegateAdaptor'
    512 'defaultLaunchBehavior' is unavailable in iOS
    514 'windowStyle' is unavailable in iOS
    514 'titleBar' is unavailable in iOS
    515 'windowToolbarStyle' is unavailable in iOS
    515 'unified' is unavailable in iOS
    535 'windowToolbarStyle' is unavailable in iOS
    535 'unified' is unavailable in iOS
    538 'disabled' is unavailable in iOS
    542 'Settings' is unavailable in iOS
FourDSTEMStudio/App/RelatedFileAccess.swift 1
    20 cannot override 'primaryPresentedItemURL' which has been marked unavailable
FourDSTEMStudio/App/RunInterruptionDialog.swift 16
    39 cannot find type 'NSViewRepresentable' in scope
    42 cannot find type 'Context' in scope
    43 cannot find type 'Context' in scope
    45 cannot find type 'NSView' in scope
    51 'super' cannot be used in class 'GuardView' because it has no superclass
    51 cannot infer contextual base in reference to member 'zero'
    56 method does not override any method from its superclass
    57 'super' cannot be used in class 'GuardView' because it has no superclass
    58 cannot find 'window' in scope
    67 cannot find type 'NSWindowDelegate' in scope
    68 cannot find type 'NSWindowDelegate' in scope
    71 cannot find type 'NSWindowDelegate' in scope
    76 cannot find type 'NSWindow' in scope
    92 cannot find type 'NSApplicationDelegate' in scope
    93 cannot find type 'NSApplication' in scope
    102 value of type 'WindowCloseGuard' has no member 'frame'
FourDSTEMStudio/Support/PreprocessExport.swift 2
    87 cannot find 'NSOpenPanel' in scope
    100 cannot find 'NSSavePanel' in scope
FourDSTEMStudio/Support/ProductDataExport.swift 1
    68 cannot find 'NSSavePanel' in scope
FourDSTEMStudio/Support/ResultExport+Rendering.swift 70
    54 cannot find 'NSMutableParagraphStyle' in scope
    55 cannot infer contextual base in reference to member 'byWordWrapping'
    57 cannot find 'NSFont' in scope
    57 cannot infer contextual base in reference to member 'regular'
    58 cannot find 'NSColor' in scope
    64 instance method 'size(withAttributes:)' is not available due to missing import of defining module 'UIKit'
    88 cannot find 'NSSize' in scope
    88 cannot infer contextual base in reference to member 'greatestFiniteMagnitude'
    108 cannot find 'NSRect' in scope
    112 cannot find 'NSRect' in scope
    120 cannot find type 'NSRect' in scope
    121 cannot find type 'NSColor' in scope
    122 cannot find 'NSColor' in scope
    124 cannot find 'NSColor' in scope
    132 cannot find 'NSRect' in scope
    146 cannot find 'NSMutableParagraphStyle' in scope
    147 cannot infer contextual base in reference to member 'byWordWrapping'
    153 cannot find 'NSSize' in scope
    153 cannot infer contextual base in reference to member 'greatestFiniteMagnitude'
    156 cannot find 'NSFont' in scope
    188 cannot find 'NSSize' in scope
    192 the compiler is unable to type-check this expression in reasonable time; try breaking up the expression into distinct sub-expressions
    192 cannot find 'NSBitmapImageRep' in scope
    198 cannot find 'NSGraphicsContext' in scope
    201 cannot find 'NSGraphicsContext' in scope
    202 cannot find 'NSGraphicsContext' in scope
    203 cannot find 'NSGraphicsContext' in scope
    205 cannot find 'NSColor' in scope
    206 cannot find 'NSRect' in scope
    206 cannot infer contextual base in reference to member 'zero'
    207 cannot find 'NSRect' in scope
    211 cannot find 'NSImage' in scope
    212 cannot find 'NSMutableParagraphStyle' in scope
    213 cannot infer contextual base in reference to member 'byTruncatingTail'
    215 cannot find 'NSRect' in scope
    218 cannot infer contextual base in reference to member 'semibold'
    218 cannot find 'NSFont' in scope
    219 cannot find 'NSColor' in scope
    222 cannot find 'NSMutableParagraphStyle' in scope
    223 cannot infer contextual base in reference to member 'byWordWrapping'
    225 cannot find 'NSRect' in scope
    228 cannot find 'NSFont' in scope
    229 cannot find 'NSColor' in scope
    242 cannot find 'NSColor' in scope
    246 cannot find 'NSRect' in scope
    246 the compiler is unable to type-check this expression in reasonable time; try breaking up the expression into distinct sub-expressions
    250 cannot infer contextual base in reference to member 'regular'
    250 cannot find 'NSFont' in scope
    251 cannot find 'NSColor' in scope
    254 cannot convert value of type 'String' to expected argument type 'Int'
    254 cannot find 'NSPoint' in scope
    258 cannot find 'NSPoint' in scope
    261 cannot find 'NSRect' in scope
    269 cannot find 'NSColor' in scope
    271 binary operator '+' cannot be applied to operands of type 'String' and 'Int'
    271 cannot find 'NSRect' in scope
    273 cannot find 'NSPoint' in scope
    273 binary operator '+' cannot be applied to operands of type 'String' and 'Int'
    361 cannot find 'NSSavePanel' in scope
    456 cannot find 'NSFont' in scope
    456 cannot infer contextual base in reference to member 'medium'
    457 cannot find 'NSColor' in scope
    459 instance method 'size(withAttributes:)' is not available due to missing import of defining module 'UIKit'
    461 cannot find 'NSGraphicsContext' in scope
    462 cannot find 'NSGraphicsContext' in scope
    463 cannot find 'NSGraphicsContext' in scope
    470 cannot find 'NSColor' in scope
    473 cannot find 'NSColor' in scope
    475 cannot find 'NSPoint' in scope
    478 cannot find 'NSGraphicsContext' in scope
FourDSTEMStudio/Support/ResultExport.swift 5
    372 cannot find 'NSSavePanel' in scope
    1066 cannot find 'NSSavePanel' in scope
    1091 cannot find 'NSOpenPanel' in scope
    1323 cannot find 'NSSavePanel' in scope
    1326 reference to member 'json' cannot be resolved without a contextual type
FourDSTEMStudio/Training/DetectorTrainer.swift 1
    182 cannot find 'proc_pid_rusage' in scope
FourDSTEMStudio/UI/BottomWorkspace.swift 1
    70 'checkbox' is unavailable in iOS
FourDSTEMStudio/UI/FigureExportSection.swift 2
    46 'checkbox' is unavailable in iOS
    53 'checkbox' is unavailable in iOS
FourDSTEMStudio/UI/PrecipitateObjectsWindow.swift 1
    85 'copyable' is unavailable in iOS
FourDSTEMStudio/UI/ResultsWorkspace.swift 1
    526 'checkbox' is unavailable in iOS
EMSuiteUI/Sources/ShellSpectroscopy/MapTileView.swift 1
    183 the compiler is unable to type-check this expression in reasonable time; try breaking up the expression into distinct sub-expressions
```

In list C the one line of `MapTileView` belongs to EMSuiteUI: that copy was edited while the build ran, and the file compiled in the later build of list B.
