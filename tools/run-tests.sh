#!/bin/zsh
# One discoverable entry point. Cross-language harnesses stay independent of
# XCTest because they validate Python/EMD/package boundaries.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$(dirname "$0")/lib/developer-dir.sh"
resolve_mac4dstem_developer_dir

# Free-space preflight. On 2026-08-06 three consecutive full-suite runs produced
# three *different* failure sets, none related to the code, all caused by a full
# disk, and they were nearly diagnosed as real regressions (docs/v2-scope.md
# §6.6). Measured per-run cost is small — DerivedData 0.2 GB (2026-08-18), plus
# the ~300 MB system log archive `xcodebuild test` writes to /var/tmp per run —
# so the floors below are deliberately margin, not measurement: the failure mode
# is a near-full disk producing varied spurious failures, not a clean ENOSPC.
#
# MEASURED 2026-09-12, because "margin, not measurement" is only defensible
# until someone measures. Sampling free space every 3 s through a full
# `-only-testing:FourDSTEMStudioTests` run: PEAK CONSUMPTION 1245 MB, and the suite
# completed 602/0 with 7 GB free — i.e. it ran fine BELOW the 8 GB floor that
# was refusing it. The floor was blocking work it did not need to block.
#
# `unit` is therefore 4 GB: 3.2x the measured peak, and the same value
# `scientific` already uses, so this aligns the floors rather
# than inventing a weaker one. It still protects the failure mode above, which
# needs the disk to actually fill mid-run.
#
# `all` and `campaign` KEEP 8. They run the scientific harnesses, package-test
# and real-data-acceptance on top of the unit suite, and nobody has measured
# their peak. Lowering a floor on a target you have not measured is the guess
# this comment exists to prevent.
require_free_space() {
  # NB: `dir`, not `path` — in zsh `path` is tied to $PATH, and declaring it
  # local blanks PATH inside the function (df/awk vanish; caught 2026-08-18).
  local need="$1" what="$2" dir have
  for dir in "$ROOT" "${TMPDIR:-/tmp}"; do
    have="$(df -Pg "$dir" | awk 'NR==2 {print $4}')"
    if [[ -z "$have" ]] || (( have < need )); then
      echo "run-tests.sh: need ${need} GB free for ${what}, have ${have:-?} GB on ${dir}" >&2
      echo "  Free space and re-run; a near-full disk fakes code regressions." >&2
      echo "  Clear build debris (DerivedData, .build) to free disk space." >&2
      exit 69
    fi
  done
}

# The unit tests' host is the app, unsigned and so unsandboxed, under a bundle id of its own (MACEM_APP_ID[config=Debug] in
# Config/Version.xcconfig, #580), so its settings and windows are not those that other unsigned builds share. They are emptied before
# each run: a window size saved by an earlier run once made every launch abort (2026-09-28).
empty_test_host_settings() {
  local host
  host="$(sed -n 's/^MACEM_APP_ID\[config=Debug\] = //p' "$ROOT/Config/Version.xcconfig")"
  if [[ "$host" != com.mac4dstem.mac4DSTEM.?* ]]; then
    echo "unit: the test host has no bundle id of its own (MACEM_APP_ID[config=Debug] in Config/Version.xcconfig is '$host');" \
         "a run would change the settings of every unsigned build of the app on this Mac" >&2
    return 1
  fi
  # By name (a signed build's container, once there is one) and by file (the unsigned unit host's own); none yet on the first run.
  defaults delete "$host" >/dev/null 2>&1 || true
  defaults delete "$HOME/Library/Preferences/$host.plist" >/dev/null 2>&1 || true
  rm -rf "$HOME/Library/Saved Application State/$host.savedState"
}

unit_tests() (
  empty_test_host_settings || return 1
  # Never let an unsigned test build replace the app that Xcode launches from
  # its normal DerivedData directory. HDF5 is loaded lazily, so overwriting a
  # running app can otherwise give the process and bundled dylib different code
  # identities and make macOS reject the library.
  local work dd
  work="$(mktemp -d "${TMPDIR:-/tmp}/mac4dstem-unit-tests.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  # Warm builds (2026-10-14): a lane's repeated runs may reuse one DerivedData by setting MAC4DSTEM_UNIT_DERIVED_DATA to a
  # directory of its own (kept between runs); unset, the build is cold in a throwaway folder — the landing gate stays cold.
  dd="${MAC4DSTEM_UNIT_DERIVED_DATA:-$work/DerivedData}"
  # Compilation cache (suite#205, as Electron Microscopy Studio's #1304): MAC4DSTEM_COMPILATION_CACHE names a store that
  # outlives the run (CI restores and saves it). The build itself stays cold in a folder that is emptied first, but at a
  # fixed path beside the store: the cache's lookups carry the build paths, so mktemp's random folder would never hit.
  # A store over 6 GB is emptied (it only ever grows).
  local -a ccache=()
  if [[ -n "${MAC4DSTEM_COMPILATION_CACHE:-}" && -z "${MAC4DSTEM_UNIT_DERIVED_DATA:-}" ]]; then
    local store="$MAC4DSTEM_COMPILATION_CACHE"
    if [[ -d "$store" ]] && (( $(du -sk "$store" | cut -f1) > 6 * 1024 * 1024 )); then rm -rf "$store"; fi
    mkdir -p "$store"
    dd="${store:h}/mac4dstem-unit-derived-data"
    rm -rf "$dd"; mkdir -p "$dd"
    ln -s "$store" "$dd/CompilationCache.noindex"
    trap 'rm -rf "$work" "$dd"' EXIT
    ccache=(COMPILATION_CACHE_ENABLE_CACHING=YES)
    echo "unit: compilation cache: $(du -sh "$store" | cut -f1) before the build"
  fi
  # The scheme runs the suite in parallel (`parallelizable`); the workers are capped at 8, the suite's limit for heavy CPU
  # jobs (load 22-25 on 18 cores through 2026-10-14). MAC4DSTEM_UNIT_PARALLEL=NO runs it serially (the comparison run).
  local -a par=(-parallel-testing-enabled "${MAC4DSTEM_UNIT_PARALLEL:-YES}")
  [[ "${MAC4DSTEM_UNIT_PARALLEL:-YES}" == YES ]] && par+=(-parallel-testing-worker-count "${MAC4DSTEM_UNIT_WORKERS:-8}")

  # -only-testing scopes this to the fast unit-test target (the retired
  # UI-test target was deleted 2026-09-02; the flag stays so a future test
  # target cannot silently join every normal run).
  # CODE_SIGNING_ALLOWED=NO is for this unsigned XCTest path only: never add it to a build you intend to launch.
  # SWIFT_OPTIMIZATION_LEVEL=-O (S4, 2026-10-13): SpectroKit is a versioned
  # dependency and cannot carry its own Debug -O, so in Debug Xcode builds it
  # -Onone (the 936 MB Velox read 20.3 s vs 1.0 s). A command-line setting is
  # the one that reaches a package target; it also makes the test target -O
  # (the app and DSTEMCore already are). Testability stays on (Debug).
  # `-testLanguage en -testRegion US`: the unit tests spell numbers with a decimal point; display strings follow the Mac's
  # locale now (a de_DE Mac printed commas and failed them), and locale-specific cases pass their own Locale.
  # MAC4DSTEM_UNIT_ONLY="ClassA,ClassB": run only those test classes and print the failures in full (a diagnosis run, not the gate).
  local -a only=(-only-testing:FourDSTEMStudioTests) loud=(-quiet)
  if [[ -n "${MAC4DSTEM_UNIT_ONLY:-}" ]]; then
    only=(); loud=(); par=(-parallel-testing-enabled NO)   # a class filter finds no test under the parallel runner
    local -a classes; classes=("${(@s:,:)MAC4DSTEM_UNIT_ONLY}")
    local c; for c in "${classes[@]}"; do only+=(-only-testing:FourDSTEMStudioTests/$c); done
  fi
  # A result bundle, so a failure says WHY (#370): with -quiet and parallel workers the log names a failing test and nothing
  # else, and an intermittent CI failure could not be diagnosed from it (#368, #369).
  local rc=0 started=$SECONDS
  LLVM_PROFILE_FILE="$work/default-%p.profraw" \
    xcodebuild test -project "$ROOT/FourDSTEMStudio.xcodeproj" -scheme FourDSTEMStudio \
      -configuration Debug -destination 'platform=macOS' \
      -derivedDataPath "$dd" "${par[@]}" -resultBundlePath "$work/unit.xcresult" \
      "${only[@]}" -testLanguage en -testRegion US \
      SWIFT_OPTIMIZATION_LEVEL=-O CODE_SIGNING_ALLOWED=NO "${ccache[@]}" "${loud[@]}" || rc=$?
  (( ${#ccache[@]} == 0 )) || echo "unit: compilation cache: $(du -sh "$MAC4DSTEM_COMPILATION_CACHE" | cut -f1) after the build; xcodebuild took $(( SECONDS - started )) s"
  (( rc == 0 )) || print_test_failures "$work/unit.xcresult"
  return $rc
)

# print_test_failures <xcresult>: each failure's test and message, from the result bundle (#370).
print_test_failures() {
  [[ -d "$1" ]] || { echo "run-tests.sh: no result bundle at $1, so no failure messages"; return 0; }
  xcrun xcresulttool get test-results summary --path "$1" --format json 2>/dev/null | /usr/bin/python3 -I -c '
import json, sys
try:
    failures = json.load(sys.stdin).get("testFailures", [])
except ValueError:
    failures = []
print("Failure messages (%d):" % len(failures))
for f in failures:
    print("  %s: %s" % (f.get("testIdentifierString") or f.get("testName", "?"), (f.get("failureText") or "").strip()))
'
}

# run_harnesses <root> <name>...: keeps going past a red harness and fails at the end, naming every red one.
. "$(dirname "$0")/lib/run-harnesses.sh"
H="$ROOT/tools/harnesses"

# real-data-acceptance is NOT in the array below (inventory counts it as gated
# on its own, and `all` runs it explicitly — listing it twice would run it twice).
# `scientific` reaches it here (S19, 2026-09-30): before, only `all` did, and
# `scientific` stayed green three days past ba6360d, which real data would have
# turned red. It FAILS, it does not skip, when the data are gone (its run.sh);
# a machine that never had References/training_dataset says so out loud with
# MAC4DSTEM_NO_REAL_DATA=1, and CI (which sets CI) is such a machine. The
# comparator self-test needs no data and always runs.
real_data() {
  if [[ -n "${MAC4DSTEM_NO_REAL_DATA:-}" || -n "${CI:-}" ]]; then
    echo "==> real-data-acceptance: NOT RUN (MAC4DSTEM_NO_REAL_DATA or CI is set: no real data on this machine)"
    "$ROOT/tools/harnesses/real-data-acceptance/compare-selftest.sh"
    return
  fi
  run_harnesses "$H" real-data-acceptance
}

scientific=(
  comparator-test
  calibration-test calibration-readiness-test q-calibration-gate-test
  virtual-detector-test
  virtual-detector-residency
  resident-cropped-view
  fit-overlay-test
  tiled-detection-memory-test virtual-detector-memory-test
  bragg-export-test sidecar-result-test
  dm4-robustness-test vendor-reader-test load-spec-test datacube-discovery-test load-spec-calibration
  preprocess-crop-bin-test load-spec-roundtrip sidecar-error-detail-test
  two-spec-analysis-test reduced-export-test
  preprocessing-export-test
  scientific-bundle-test
  disk-detector
  hdf5-exit-race-test
)
campaign=(
  sidecar-result-test
)

# Inventory — the repo's own review (CI runs it on every push). Every tools/harnesses/ directory (and every other tools/ directory) must be in exactly one list below; the
# gated ones are `scientific` plus the two `all` extras. Diagnostic runners
# never gate: they need machine-local data. Exits 1 on an unclassified or
# missing runner, a failed invariant below, or a live doc claiming work is uncommitted on a clean tree.
diagnostic=()
owner_only=()
retired=()
# Every harness folder lives in tools/harnesses/ and is named in an array above; `support` names the folders that stay
# directly in tools/ (lib, release procedure tools/release/README.md). A folder here that nothing gated runs
# belongs in the project archive.
support=(lib release)

inventory() {
  local rc=0 name f
  echo "== the harness runner keeps going past a red harness"
  "$ROOT/tools/lib/run-harnesses-selftest.sh" || rc=1
  echo "== kit boundary (no Accelerate / Metal / vDSP in the app outside tools/kit-boundary.allow)"
  "$ROOT/tools/check-kit-boundary.sh" || rc=1
  # SwiftPM names the local package after the checkout folder; the Xcode targets must too, or every `package` symbol of
  # DSTEMCore is out of reach from a clone in another folder (v5.1.0's archive from ~/GitHub/.worktrees/mac4DSTEM-v5.1.0).
  echo "== SWIFT_PACKAGE_NAME follows the checkout folder"
  local pkg_lines
  pkg_lines="$(grep -E 'SWIFT_PACKAGE_NAME = ' "$ROOT/FourDSTEMStudio.xcodeproj/project.pbxproj")"
  if [[ -z "$pkg_lines" ]] || grep -vqF 'SWIFT_PACKAGE_NAME = "$(SRCROOT:file:lower:c99extidentifier)";' <<< "$pkg_lines"; then
    echo "  every SWIFT_PACKAGE_NAME must be \"\$(SRCROOT:file:lower:c99extidentifier)\", never a literal name"; rc=1
  fi
  local -a gated=("${scientific[@]}" real-data-acceptance package-test)
  local -a harness_names=("${gated[@]}" "${diagnostic[@]}" "${owner_only[@]}" "${retired[@]}")
  echo "== tools/: gated ${#gated[@]}, diagnostic ${#diagnostic[@]}, owner-only ${#owner_only[@]}, retired ${#retired[@]}, support ${#support[@]}"
  for name in "${harness_names[@]}"; do
    [[ -d "$ROOT/tools/harnesses/$name" ]] || { echo "  MISSING      harnesses/$name"; rc=1; }
  done
  for name in "${support[@]}"; do
    [[ -d "$ROOT/tools/$name" ]] || { echo "  MISSING      $name"; rc=1; }
  done
  for f in "$ROOT"/tools/harnesses/*/; do
    name="$(basename "$f")"
    (( ${harness_names[(Ie)$name]} )) || { echo "  UNCLASSIFIED harnesses/$name"; rc=1; }
  done
  for f in "$ROOT"/tools/*/; do
    name="$(basename "$f")"
    [[ "$name" == harnesses ]] && continue
    (( ${support[(Ie)$name]} )) || { echo "  UNCLASSIFIED $name"; rc=1; }
  done

  # UI journeys (process/ui-testing-2026-10-21.md §4): every accessibility identifier a journey uses exists in the app's sources (or EMSuiteUI's), so a
  # renamed identifier fails here before it fails on screen. `workspace.<area>` is built from the area's raw value in the source.
  echo "== UI test identifiers exist in the app sources"
  local id
  local -a macemui_sources=()
  local d
  for d in "$ROOT/../EMSuiteUI/Sources" "$ROOT/.build/checkouts/EMSuiteUI/Sources"; do
    [[ -d "$d" ]] && { macemui_sources=("$d"); break; }
  done
  # Without EMSuiteUI's sources every identifier of the window shell reads as missing; say why (mac4DSTEM#86).
  (( ${#macemui_sources} )) || echo "  NOTE  no EMSuiteUI sources ($ROOT/../EMSuiteUI/Sources, $ROOT/.build/checkouts/EMSuiteUI/Sources); run swift package resolve"
  for id in $(grep -rhoE '"[a-z][A-Za-z]*\.[A-Za-z][A-Za-z0-9.]*"' "$ROOT/FourDSTEMStudioUITests" 2>/dev/null | tr -d '"' | sort -u); do
    [[ "$id" == workspace.* || "$id" == task.* || "$id" == detector.preset.* || "$id" == edx.export.* || "$id" == *.xcresult ]] && continue   # built from an enum raw value in the source
    [[ "$id" == *.h5 || "$id" == *.png || "$id" == *.csv ]] && continue   # a file SavingJourney writes
    # the window shell's identifiers (toolbar, sidebar, inspector frames) are EMSuiteUI's (MacEMUI until 2026-11) since 2026-10-22
    # EMSuiteUI: the sibling checkout on the developer's Mac, else the copy `swift package resolve` puts in .build/checkouts (CI).
    grep -rqF "\"$id\"" "$ROOT/FourDSTEMStudio" "${macemui_sources[@]}" 2>/dev/null || { echo "  MISSING identifier $id"; rc=1; }
  done

  # Large tracked files (added 2026-09-18): history already carries a removed 6 MB model and two copies of a 4 MB dylib, and a
  # public repo's history is not rewritten. Any tracked file over 1 MiB must be named, with its reason, in tools/large-files.allow.
  echo "== tracked files over 1 MiB"
  local big allow_file="$ROOT/tools/large-files.allow"
  while IFS= read -r big; do
    [[ -z "$big" ]] && continue
    if grep -q "^${big}	" "$allow_file" 2>/dev/null; then
      printf "  %-56s allowed\n" "$big"
    else
      printf "  %-56s NOT IN tools/large-files.allow\n" "$big"; rc=1
    fi
  # `cd "$ROOT"`: ls-files prints paths relative to the repo root, and stat reads them from the current folder (mac4DSTEM#86).
  done < <(cd "$ROOT" && git ls-files -z | xargs -0 stat -f '%z %N' | awk '$1 > 1048576 {print $2}')

  # The learned detector runs on the Neural Engine in the app (owner, 2026-09-30): `loadForComparison` loads it
  # on another compute unit or batch, for tools and tests only. One app caller would put a Detect All, or the
  # model a fine-tune is judged against, on other numerics with every unit test green (Gate B, 2026-09-30).
  echo "== the app loads the learned detector on the Neural Engine only"
  local comparison_callers
  comparison_callers=$(grep -rl 'loadForComparison' "$ROOT/FourDSTEMStudio" | grep -v '/Core/ML/LearnedDiskDetector.swift$' || true)
  if [[ -n "$comparison_callers" ]]; then
    echo "  loadForComparison is called from app code: $comparison_callers"; rc=1
  else
    echo "  no app caller of loadForComparison"
  fi

  # DM4 mapping (Gate B 2026-09-28; FormatoKit 0.7.0 switch 2026-10-21): the unit tests pin `readingOptions(forPath:)` alone; a
  # literal storage in `init` kept them green and read a 128 MB file off exFAT into memory again (the defect that panicked this
  # Mac on 28 GB). `init` asks once, and the kit's storage (`.mapped` / `.readIntoMemory`) and the rank-3 file's options follow it.
  echo "== DM4Reader chooses its storage from readingOptions(forPath:)"
  local dm4="$ROOT/FourDSTEMStudio/Core/Data/DM4Reader.swift"
  if [[ "$(grep -c 'Self.readingOptions(forPath: path)' "$dm4")" == 1 ]] \
     && grep -q 'storage: isMapped ? .mapped : .readIntoMemory' "$dm4" \
     && grep -q 'options: options' "$dm4"; then
    echo "  one readingOptions(forPath:), the kit's storage and the rank-3 mapping follow it"
  else
    echo "  DM4Reader no longer chooses its storage once through readingOptions(forPath:)"; rc=1
  fi


  # Presentation contract rule 3 (architecture.md, 2026-09-03): the chrome
  # and the columns draw no bar or wash of their own. Not measurable in the
  # NSView tree (SwiftUI's `.bar` hosts no NSVisualEffectView; measured
  # 2026-09-03), so the rule is held here. The scientific panes are exempt.
  if grep -nE '\.background\((\.bar\)|Color\.[a-zA-Z]+\.opacity)' "$ROOT"/FourDSTEMStudio/UI/*.swift \
       | grep -vE 'RealSpacePane|PaneOverlays|PatternFitOverlay|MapLegends|PhaseClaimOverlay|LoadConfigurator|MetalImageView|HistogramView'; then
    echo "  ^ custom bar or opacity wash in the chrome (presentation contract rule 3)"; rc=1
  fi
  # PhaseClaimOverlay (2026-09-30) is a science-pane overlay like PaneOverlays.
  # Rule 4 (2026-09-03): no fixed frames except the science. A numeric
  # `.frame(...)` in the chrome must come from `LayoutPolicy.swift`; the
  # panes, overlays and plots are exempt.
  if grep -nE '\.frame\([^)]*: *[0-9]' "$ROOT"/FourDSTEMStudio/UI/*.swift \
       | grep -vE 'DiffractionPane|RealSpacePane|ScanNavigatorInset|PaneOverlays|MapLegends|PhaseClaimOverlay|HistogramView|ResultsWorkspace|LoadConfigurator|LayoutPolicy' \
       | grep -vE 'LayoutPolicy\.|cropPane|// science'; then
    echo "  ^ a fixed frame outside the science (presentation contract rule 4)"; rc=1
  fi
  # The UI contract (architecture.md, 2026-09-04). UI/ is SwiftUI only, and
  # `HSplitView` in particular is banned: with the real panes inside it the
  # app aborted on launch in AppKit's update-constraints guard (Gate D,
  # `open-items.md`), and it is macOS-only besides. Prose could not hold this
  # — a fix in this repo gets a gate. Comment lines are exempt: the ban is
  # explained in several of them.
  if grep -nE '^[^/]*\b(HSplitView|VSplitView|NSSplitView|NSSplitViewController)\b' \
       "$ROOT"/FourDSTEMStudio/UI/*.swift; then
    echo "  ^ a split banned by the UI contract (architecture.md 'The UI contract')"; rc=1
  fi
  if grep -nE '^ *import +AppKit' "$ROOT"/FourDSTEMStudio/UI/*.swift; then
    echo "  ^ import AppKit in UI (architecture.md 'The UI contract')"; rc=1
  fi
  # Every harness compiles Core/ through tools/lib/sources.manifest or says
  # in one comment line why it has nothing to take from it (C2, 2026-09-07).
  # This is the drift class that broke five harnesses on 2026-08-17.
  if grep -L 'sources.manifest' "$ROOT"/tools/harnesses/*/run.sh | grep .; then
    echo "  ^ a harness that neither sources tools/lib/sources.manifest nor says why"; rc=1
  fi

  # Every file inside a folder reference is shipped, so every one must be
  # tracked. The app target copies such a folder into Resources wholesale, so
  # an untracked file in it is invisible on the machine that made it and fatal
  # everywhere else: the owner builds against his local copy while a fresh
  # clone ships the folder with the file missing. Found 2026-09-09 —
  # `.gitignore`'s `*.mlmodel` swallowed the learned detector's model spec, and
  # a negation on the .mlpackage directory does not re-include files beneath it.
  # A redistributed binary must be identified, not described. NOTICE states each
  # committed dylib's SHA-256; a swap that does not update it ships a different
  # library under the same notice, and until 2026-09-09 NOTICE also promised
  # licence texts that were in no bundle and in no clone.
  echo "== redistributed binaries (NOTICE names and hashes each)"
  # Since 2026-10-15 the app embeds none of its own: libhdf5, libsz and libaec are FormatoKit's. Since FormatoKit 0.4.0 they ship as
  # the frameworks FormatoLibHDF5, FormatoLibSZ and FormatoLibAEC (the same three files with install names and load commands rewritten),
  # so the files whose hashes NOTICE states are the pinned checkout's vendored originals (`swift package resolve` puts it in .build/checkouts).
  local dl sum hd="$ROOT/.build/checkouts/FormatoKit/tools/xcframework/vendored"
  [[ -d "$hd" ]] || { echo "  NOT CHECKED  no FormatoKit checkout ($hd); run swift package resolve"; rc=1; }
  for dl in "$hd"/*.dylib(N); do
    dl="${dl:t}"; sum="$(shasum -a 256 "$hd/$dl" | cut -d' ' -f1)"
    if ! grep -q "$dl" "$ROOT/NOTICE"; then
      echo "  UNNAMED   $dl is redistributed and NOTICE does not name it"; rc=1
    elif ! grep -q "$sum" "$ROOT/NOTICE"; then
      echo "  HASH      $dl is $sum; NOTICE states a different one"; rc=1
    else
      printf "  %-36s %s\n" "$dl" "${sum[1,16]}…"
    fi
    # An absolute path in a load command is what breaks a relocated, signed
    # bundle. `tools/release/README.md` claimed these were "free of Homebrew paths";
    # they are free of them HERE, and nowhere else — libhdf5 still carries the
    # Homebrew build stamp as a string (2026-09-09).
    if otool -L "$hd/$dl" | tail -n +2 | grep -qE '^\s+/(opt|usr/local|Users)/'; then
      echo "  ABSPATH   $dl links against an absolute path; a relocated bundle will not load it"; rc=1
    fi
  done

  # The download's updater (#497): the project links Vendor/Sparkle, Sparkle built from source with
  # SPARKLE_NORMALIZE_INSTALLED_APPLICATION_NAME=1 so an update renames mac4DSTEM.app, never sparkle-project's own package (the
  # same framework with the setting off). Vendor/Sparkle/build-info.txt, which tools/release/build-sparkle.sh writes, must name the
  # pinned tag and commit (tools/lib/sparkle-pin.sh) and the setting; NOTICE must name the same tag and commit; and every file of
  # the committed framework must be one it hashes, with that hash, so a framework copied by hand or only in part fails here.
  # As Electron Microscopy Studio's inventory (#761).
  echo "== the download's Sparkle (Vendor/Sparkle, built with the app-name rename, #497)"
  local sp_info="$ROOT/Vendor/Sparkle/build-info.txt" sp_kw sp_sum sp_path sp_hashed=0 sp_file
  local -a sp_listed=()
  . "$ROOT/tools/lib/sparkle-pin.sh"
  grep -qF 'relativePath = Vendor/Sparkle;' "$ROOT/FourDSTEMStudio.xcodeproj/project.pbxproj" \
    || { echo "  LINK      the Xcode project does not link the local package Vendor/Sparkle"; rc=1; }
  for sp_file in "$ROOT/FourDSTEMStudio.xcodeproj/project.pbxproj" "$ROOT/Package.resolved" \
      "$ROOT/FourDSTEMStudio.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"; do
    if [[ -f "$sp_file" ]] && grep -qi 'sparkle-project/Sparkle' "$sp_file"; then
      echo "  STOCK     ${sp_file#$ROOT/} names sparkle-project/Sparkle, the package without the rename"; rc=1
    fi
  done
  if [[ ! -f "$sp_info" ]]; then
    echo "  MISSING   Vendor/Sparkle/build-info.txt (tools/release/build-sparkle.sh writes it)"; rc=1
  else
    grep -qx "tag $SPARKLE_TAG" "$sp_info" || { echo "  TAG       build-info.txt is not tag $SPARKLE_TAG (tools/lib/sparkle-pin.sh)"; rc=1; }
    grep -qx "commit $SPARKLE_COMMIT" "$sp_info" || { echo "  COMMIT    build-info.txt is not commit $SPARKLE_COMMIT"; rc=1; }
    grep -qx 'override SPARKLE_NORMALIZE_INSTALLED_APPLICATION_NAME=1' "$sp_info" \
      || { echo "  OVERRIDE  build-info.txt does not say SPARKLE_NORMALIZE_INSTALLED_APPLICATION_NAME=1"; rc=1; }
    while read -r sp_kw sp_sum sp_path; do
      [[ "$sp_kw" == sha256 ]] || continue
      sp_hashed=$(( sp_hashed + 1 )); sp_listed+=("$sp_path")
      if [[ ! -f "$ROOT/Vendor/Sparkle/$sp_path" ]]; then
        echo "  MISSING   Vendor/Sparkle/$sp_path, which build-info.txt hashes"; rc=1
      elif [[ "$(shasum -a 256 "$ROOT/Vendor/Sparkle/$sp_path" | cut -d' ' -f1)" != "$sp_sum" ]]; then
        echo "  HASH      Vendor/Sparkle/$sp_path is not the file build-info.txt hashes"; rc=1
      fi
    done < "$sp_info"
    while IFS= read -r sp_path; do
      (( ${sp_listed[(Ie)$sp_path]} )) || { echo "  UNLISTED  Vendor/Sparkle/$sp_path is not in build-info.txt"; rc=1; }
    done < <(cd "$ROOT/Vendor/Sparkle" && find Sparkle.xcframework -type f 2>/dev/null)
    if (( sp_hashed == 0 )); then echo "  NOT CHECKED  build-info.txt hashes no file"; rc=1; else echo "  $sp_hashed files as build-info.txt hashes them"; fi
  fi
  if ! grep -qF "sparkle-project/Sparkle, tag $SPARKLE_TAG, commit" "$ROOT/NOTICE" || ! grep -qF "$SPARKLE_COMMIT" "$ROOT/NOTICE"; then
    echo "  NOTICE    NOTICE does not name Sparkle tag $SPARKLE_TAG and commit $SPARKLE_COMMIT"; rc=1
  fi

  echo "== bundled folder references (every file must be tracked)"
  local ref bf why
  for ref in $(grep 'lastKnownFileType = folder;' "$ROOT/FourDSTEMStudio.xcodeproj/project.pbxproj" | sed -nE 's/.*path = ([^;]+);.*/\1/p' | tr -d '"'); do
    if [[ ! -d "$ROOT/$ref" ]]; then echo "  MISSING   $ref"; rc=1; continue; fi
    printf "  %-36s %7s files\n" "$ref" "$(find "$ROOT/$ref" -type f | wc -l | tr -d ' ')"
    for bf in $(cd "$ROOT" && find "$ref" -type f); do
      git -C "$ROOT" ls-files --error-unmatch -- "$bf" >/dev/null 2>&1 && continue
      # Name the ignore rule when there is one — that is the whole failure mode
      # here — but not a negation, which is the rule that lets the file IN.
      # `|| true`: check-ignore exits 1 when nothing matches and grep exits 1
      # when it filters the negation away — under `pipefail` either would abort
      # the whole gate here, printing nothing (caught by the negative control).
      why="$( { git -C "$ROOT" check-ignore -v -- "$bf" 2>/dev/null | grep -v ':!' | cut -d: -f1-2; } || true)"
      echo "  UNTRACKED $bf${why:+   $why}"; rc=1
    done
  done

  if [[ -z "$(git -C "$ROOT" status --porcelain)" ]]; then
    # Status claims only ("held uncommitted", "still uncommitted"), not the
    # word in general — the process doc uses it generically.
    # ...and only positive ones: "Nothing is uncommitted" is the opposite claim
    # and is true on a clean tree. It red-lined this gate on 2026-09-09.
    if grep -nEi '(held|still|stays?|remains?|is|are) uncommitted' "$ROOT"/docs/*.md | grep -viE 'was (still )?uncommitted|at the time|(nothing|none|no [a-z]+) (is|are|remains?) uncommitted'; then
      echo "  ^ live docs claim uncommitted work on a clean tree"; rc=1
    fi
  fi
  return $rc
}

core_build() (
  # The package layers (Package.swift, v2.5 step 2): DSTEMCore (Core/) and
  # DSTEMSession (Session/). Fails the moment either reaches upward into
  # App/, UI/ or Support/, or Core reaches into Session.
  # The exit is taken from swift build itself, not from a pipe: under
  # pipefail, grep -v that selects nothing (a clean build of progress lines
  # only) returned 1 and reported a false failure (2026-10-12).
  local work log rc=0
  work="$(mktemp -d "${TMPDIR:-/tmp}/mac4dstem-core-build.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  log="$work/swift-build.log"
  cd "$ROOT"
  swift build > "$log" 2>&1 && rc=0 || rc=$?
  grep -vE '^\[[0-9]+/[0-9]+\]' "$log" || true
  if [ "$rc" -eq 0 ]; then
    echo "core: DSTEMCore + DSTEMSession built"
  fi
  return "$rc"
)

# The iPad app, built for the Simulator (#599). It needs no certificate and no Simulator that runs.
ipad_build() (
  cd "$ROOT"
  xcodebuild build -project FourDSTEMStudio.xcodeproj -scheme FourDSTEMStudioPad -configuration Debug -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "${MAC4DSTEM_GATE_DIR:-${TMPDIR:-/tmp}/mac4dstem-gate}/dd-ipad" CODE_SIGNING_ALLOWED=NO -quiet
  echo "ipad: FourDSTEMStudioPad built for the Simulator"
)

# UI journeys (FourDSTEMStudioUITests): signed build, never part of `unit`. CI runs the ones that save and export, nightly and by hand
# (ci.yml, `saving`). `tools/run-tests.sh ui [Journey ...]`; screenshots are exported from the result bundle into the gate dir
# (tools/lib/ui-screenshots.sh). The first run asks for Accessibility permission for Xcode Helper.
ui_tests() (
  local gate="${MAC4DSTEM_GATE_DIR:-${TMPDIR:-/tmp}/mac4dstem-gate}" sha only=()
  sha="$(git -C "$ROOT" rev-parse --short HEAD)"
  mkdir -p "$gate"
  rm -rf "$gate/ui.xcresult"
  # No argument: every functional journey (the per-landing set). `Performance` runs the measured journey, `all` runs everything.
  if [[ $# -eq 0 ]]; then only=(-only-testing:FourDSTEMStudioUITests -skip-testing:FourDSTEMStudioUITests/PerformanceJourney)
  elif [[ "$1" == all ]]; then only=(-only-testing:FourDSTEMStudioUITests)
  else
    for j in "$@"; do [[ "$j" == Performance ]] && j=PerformanceJourney; only+=(-only-testing:FourDSTEMStudioUITests/$j); done
  fi
  cd "$ROOT"
  # SavingJourney saves beside the scan it opens and exports into that folder (#602): a copy of the scan, in a folder of its own under
  # /private/tmp, which the app reads and its save panels reach. MAC4DSTEM_UI_SCAN names another scan than the committed one. What
  # was saved is kept under $gate/ui-saved.
  local scan="${MAC4DSTEM_UI_SCAN:-$ROOT/FourDSTEMStudioUITests/Fixtures/disk-scan.h5}" saved
  saved="$(mktemp -d /private/tmp/4dstem-ui-saved.XXXXXX)"
  trap 'rm -rf "${saved:?}"' EXIT
  cp "$scan" "$saved/"
  mkdir "$saved/origin"; cp "$scan" "$saved/origin/"   # the journey that saves an origin has a session of its own (#608)
  scan="$saved/${scan:t}"
  export TEST_RUNNER_MAC4DSTEM_UI_SCAN="$scan"
  # GitHub's Macs hold no certificate: there the app, its helpers and the journeys are signed to run locally, with the same sandbox.
  local -a signing=()
  [[ "${GITHUB_ACTIONS:-}" == true ]] && signing=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)
  # The UI runner lives in a predictable DerivedData (`$gate/dd-ui`, or MAC4DSTEM_UI_DERIVED_DATA), not Xcode's per-project folder: macOS
  # grants Screen Recording to the runner by where it is, and a runner under ~/Library/Developer/Xcode/DerivedData got "Failed to create
  # screenshot" on 2026-10-22 while the same journeys under another location captured (macTEM's gate does the same).
  # One screen, one mouse, one UI-test session: macTEM's and mac4DSTEM's runs take the same machine-wide lock (lockf blocks until it
  # is free; a run that holds it for 20 minutes is given up on).
  lockf -k -t 1200 "${TMPDIR:-/tmp}/macem-ui-tests.lock" \
    xcodebuild test -project "$ROOT/FourDSTEMStudio.xcodeproj" -scheme FourDSTEMStudioUI -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "${MAC4DSTEM_UI_DERIVED_DATA:-$gate/dd-ui}" -resultBundlePath "$gate/ui.xcresult" "${only[@]}" \
    SWIFT_OPTIMIZATION_LEVEL=-O "${signing[@]}" -quiet && rc=0 || rc=$?
  # A journey name that matches no test passes with nothing run, and a red SavingJourney has said why itself.
  local ran
  ran="$(xcrun xcresulttool get test-results summary --path "$gate/ui.xcresult" --format json 2>/dev/null \
    | /usr/bin/python3 -I -c 'import json, sys; print(json.load(sys.stdin).get("totalTestCount", 0))' 2>/dev/null)" || ran=0
  if (( rc == 0 && ${ran:-0} == 0 )); then echo "ui: no journey ran (${*:-all})"; rc=1; fi
  if (( rc == 0 )) && [[ $# -eq 0 || " $* " == *" all "* || " $* " == *" SavingJourney "* ]] && { [[ ! -f "$saved/after.h5" ]] || [[ -z "$(print -l "$saved"/origin/*.mac4dstem.h5(N))" ]]; }; then
    echo "ui: SavingJourney passed and left no after.h5, or no session with an origin, in $saved"; rc=1
  fi
  if [[ -f "$saved/after.h5" || -n "$(print -l "$saved"/origin/*.mac4dstem.h5(N))" ]]; then
    . "$ROOT/tools/lib/python.sh"
    resolve_mac4dstem_python "$ROOT" && "$PYTHON_BIN" "$ROOT/tools/lib/check-saved-files.py" "$scan" "$saved" || rc=1
  fi
  rm -f "$scan" "$saved/origin/${scan:t}"   # the copies
  rm -rf "$gate/ui-saved"; cp -R "$saved" "$gate/ui-saved"
  "$ROOT/tools/lib/ui-screenshots.sh" "$gate/ui.xcresult" "$gate/ui-screenshots/$sha" || true
  echo "ui: screenshots in $gate/ui-screenshots/$sha"
  # A red run says why in its own log; `-quiet` leaves only the journeys' names there.
  if (( rc != 0 )); then
    xcrun xcresulttool get test-results summary --path "$gate/ui.xcresult" --format json \
      | /usr/bin/python3 -I "$ROOT/tools/lib/ui-failures.py" "$gate/ui-screenshots/$sha" || true
  fi
  return "$rc"
)

case "${1:-unit}" in
  inventory) inventory ;;
  core) core_build ;;
  ipad) ipad_build ;;
  ui) shift; ui_tests "$@" ;;
  unit) require_free_space 4 "the xcodebuild unit suite"; unit_tests ;;
  campaign) require_free_space 8 "the campaign suite"; unit_tests; run_harnesses "$H" "${campaign[@]}" ;;
  # scientific and all run every harness and real data even after a red one, then fail (run_harnesses names the red ones).
  scientific) require_free_space 4 "the science harnesses"; "$ROOT/tools/lib/fetch-py4dstem.sh"; rc=0
    run_harnesses "$H" "${scientific[@]}" || rc=1; real_data || rc=1; exit $rc ;;
  all) require_free_space 8 "the full suite"; "$ROOT/tools/lib/fetch-py4dstem.sh"; rc=0; unit_tests || rc=1
    run_harnesses "$H" "${scientific[@]}" real-data-acceptance package-test || rc=1; exit $rc ;;
  *) echo "Usage: tools/run-tests.sh [unit|campaign|scientific|all|inventory|core]" >&2; exit 64 ;;
esac
