<p align="center"><img src="docs/banner.png" width="100%" alt="4DSTEM Studio: four-dimensional STEM analysis, native on Apple silicon"></p>

# 4DSTEM Studio

4D-STEM analysis on the Mac: virtual images, calibration, strain, orientation, phase and EDS spectrum images, worked
on interactively instead of in scripts.

4DSTEM Studio is the companion to [Electron Microscopy Studio](https://github.com/EMSuite/Electron-Microscopy-Studio). Both are free, open source and built for
Apple silicon.

<p align="center"><a href="https://apps.apple.com/app/id6831377995"><img src="https://toolbox.marketingtools.apple.com/api/badges/download-on-the-mac-app-store/black/en-us?size=250x83" alt="Download on the Mac App Store" height="54"></a></p>

<p align="center">
  <img src="docs/images/strain-map-workspace.png" alt="4DSTEM Studio showing a diffraction pattern with detected Bragg disks and a lattice fit, beside the resulting strain map" width="100%">
</p>

Documentation: [mac4dstem.com/docs/4dstem-studio](https://mac4dstem.com/docs/4dstem-studio/), with step-by-step
[tutorials](https://mac4dstem.com/docs/tasks/).

## Download

Get it from the [Mac App Store](https://apps.apple.com/app/id6831377995), or get the signed and notarised DMG:
[4DSTEM-Studio.dmg](https://github.com/EMSuite/4DSTEM-Studio/releases/latest/download/4DSTEM-Studio.dmg) (all versions are on the
[releases page](https://github.com/EMSuite/4DSTEM-Studio/releases)). Both need macOS 26 or later on an Apple silicon Mac.
Everything it needs is inside the app. The App Store version follows each release once Apple has reviewed it, so it can be a
version behind; the DMG updates itself.

## What it does

Open a 4D-STEM dataset (py4DSTEM and other EMD/HDF5 files, HyperSpy `.hspy` and `.zspy`, Gatan DM3/DM4, DECTRIS ARINA master
files, NanoMEGAS ASTAR blockfiles, NumPy `.npy` arrays, and, less tested, Merlin MIB, EMPAD RAW and Direct Electron movies)
and work through the workspaces in the sidebar. Detector, calibration and fit settings change against a live view, so you see
what a choice does while you make it.

- **Prepare**: inspect the dataset, crop, bin or filter hot pixels without touching the source file, and calibrate:
  probe and origin, elliptical distortion, the rotation between real and reciprocal space, and the reciprocal pixel
  size from a known crystal, by its rings or by the spots of a zone axis you state. The origin can be fitted over a part of the
  scan, such as the vacuum around a particle.
- **Imaging**: bright field, ADF and HAADF, and annular, rectangular or point detectors you place by hand.
- **Bragg Disks**: find the disks by cross-correlation with subpixel refinement, with diagnostics to judge the result.
  A learned disk detector runs on the Neural Engine.
- **Crystal Maps**: strain from a local lattice fit, orientation by template matching (ACOM) against your own CIF or a
  Materials Project structure, phase maps, and precipitate objects with their sizes, variants and number density.
  After a phase map, one position can be matched against the variants of its phases.
- **Reconstruction**: DPC, iDPC, parallax and single-slice ptychography.
- **Spectroscopy**: EDS spectrum images, on their own or with the 4D scan. Auto ID suggests the elements, element maps
  and regions show where they are, and quantification gives wt% and at% with an uncertainty on every number.
- **Results**: review, save and export. Save Session keeps the calibration, the detected disks and the strain, orientation and
  phase maps with the dataset, ready to work with when you open it again. Bragg vectors, datacubes and maps are written as
  EMD files that py4DSTEM reads. An exported phase map picture carries its legend: each phase's name and colour, and "Not
  indexed".

Every quantity keeps its calibration and where it came from through display, export and reopening.

## Where the numbers come from

The 4D-STEM methods are ported from [py4DSTEM](https://github.com/py4dstem/py4DSTEM) and checked against it, pinned at
commit `f050d207` (version 0.14.19). Where the app departs from py4DSTEM the source says so in a `DEVIATION` note with
the reason. The rest is computed by the suite's Swift packages, each checked against the Python package it ports:
[CuboKit](https://github.com/EMSuite/CuboKit) (the 4D-STEM core),
[DiffractoKit](https://github.com/EMSuite/DiffractoKit) (crystallography and orientation),
[SpectroKit](https://github.com/EMSuite/SpectroKit) (EDS),
[FormatoKit](https://github.com/EMSuite/FormatoKit) (file readers),
[ImagoKit](https://github.com/EMSuite/ImagoKit) (FFT and image maths) and
[EMSuiteUI](https://github.com/EMSuite/EMSuiteUI) (the window and controls both apps share). Every export names the method a
result came from and its reference.

Which function is checked against what, and to which tolerance, is in [`docs/parity.md`](docs/parity.md); speed
measurements are in [`docs/performance.md`](docs/performance.md).

## Building it yourself

You need Xcode 26.6 or later on an Apple silicon Mac. Open `FourDSTEMStudio.xcodeproj`, pick the `FourDSTEMStudio` scheme and press ⌘R. The
first build fetches the kits and EMSuiteUI from GitHub at the versions in `Package.resolved`. The tests run with
`tools/run-tests.sh unit`. How the code is organised is in [`docs/architecture.md`](docs/architecture.md), and how a
release is built and notarised is in [`tools/release/README.md`](tools/release/README.md).

## Problems and ideas

Please open an issue. Reports with the file format, the dataset shape and what you expected help most, and a
difference from py4DSTEM with numbers attached is the most useful of all. [`CONTRIBUTING.md`](CONTRIBUTING.md) has
more, and [`SECURITY.md`](SECURITY.md) says how to report a security problem. What changed in each version is in
[`CHANGELOG.md`](CHANGELOG.md).

## Citing

If you use 4DSTEM Studio in published work, please cite it and py4DSTEM, where the methods come from. Both are in
[`CITATION.cff`](CITATION.cff).

## Licence

GPL-3.0-only ([`LICENSE`](LICENSE)). Third-party notices are in [`NOTICE`](NOTICE).

Contact: mail@mac4dstem.com
