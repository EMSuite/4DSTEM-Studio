# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). App versions are tagged with a `v`
(`v5.0.1`); release-please writes each new entry above the older ones from the merged pull requests' titles.

## Unreleased

- Test fixtures: the ten real-file H5Reader baselines (`mac4DSTEMTests/Fixtures/H5Reader/real-*.json`, read only on a Mac
  with the data) print the calibration's `ellipseRefusalNote: nil` field added in #82. No value moved.
- **Runs on macOS 26** (was macOS 27) on Apple Silicon. Figure export writes through SwiftUI's `FileDocument`; the toolbar's Save
  button takes its low priority on macOS 26.1 and newer. MacEMUI 0.3.2. CI builds and runs the unit tests again, on Xcode 26.6.

## [5.6.0](https://github.com/EMSuite/4DSTEM-Studio/compare/v5.5.0...v5.6.0) (2026-12-22)


### Features

* agent access that expires, and EDS fits exSpy's background by default ([#562](https://github.com/EMSuite/4DSTEM-Studio/issues/562)) ([84357ca](https://github.com/EMSuite/4DSTEM-Studio/commit/84357ca61b32c3658a703bf93201126a4e20ff99))
* agents can run a whole recipe as one job ([#560](https://github.com/EMSuite/4DSTEM-Studio/issues/560)) ([0a70959](https://github.com/EMSuite/4DSTEM-Studio/commit/0a70959d0219d3aec127471eba99eace25806f3c))
* map part of a scan, and say why a position is not indexed ([#561](https://github.com/EMSuite/4DSTEM-Studio/issues/561)) ([92ef427](https://github.com/EMSuite/4DSTEM-Studio/commit/92ef4270e32f38075325b9538094222a6cbe8238))
* Q scale from a stated zone axis, detector distortion corrected in Map Phases, and one position matched against every variant ([#563](https://github.com/EMSuite/4DSTEM-Studio/issues/563)) ([4966b4c](https://github.com/EMSuite/4DSTEM-Studio/commit/4966b4cc82532af0d4e1d776541235c0a9ac427d))
* sharp object labels at any zoom, a warning for relationships that cannot hold, and orientation maps for agents ([#559](https://github.com/EMSuite/4DSTEM-Studio/issues/559)) ([2c62475](https://github.com/EMSuite/4DSTEM-Studio/commit/2c624754a8c45c120a945f3f7fc6073655e68e44))


### Bug Fixes

* a moved detector keeps its radius, zone axes are grouped by symmetry, and the door names unused settings ([#558](https://github.com/EMSuite/4DSTEM-Studio/issues/558)) ([2329187](https://github.com/EMSuite/4DSTEM-Studio/commit/232918768aeb86b2feb8b5a750b7b0339024c126))
* settings reset with a new dataset, exported phase maps carry their legend, and Quantitative means calibrated ([#556](https://github.com/EMSuite/4DSTEM-Studio/issues/556)) ([2605ab4](https://github.com/EMSuite/4DSTEM-Studio/commit/2605ab4aa78dc56f8608c753df2577c974980a20))

## [5.5.0](https://github.com/EMSuite/4DSTEM-Studio/compare/v5.4.3...v5.5.0) (2026-11-30)


### Features

* an agent door a script can rely on: outcomes, readiness, numbers and a deeper Agent folder ([#524](https://github.com/EMSuite/4DSTEM-Studio/issues/524)) ([25178cc](https://github.com/EMSuite/4DSTEM-Studio/commit/25178cceecd014e57f5093cd2e911974a3874afb))
* an update renames an installed mac4DSTEM.app to 4DSTEM Studio.app ([#529](https://github.com/EMSuite/4DSTEM-Studio/issues/529)) ([6bd1761](https://github.com/EMSuite/4DSTEM-Studio/commit/6bd17611046ca107f68fee6d0a8afd6af04436a2))
* honest origin, probe and help texts, and the spot pattern's origin in one step ([#521](https://github.com/EMSuite/4DSTEM-Studio/issues/521)) ([da469b9](https://github.com/EMSuite/4DSTEM-Studio/commit/da469b9ddb4e8a88552954d7b978c5b1498110da))
* precipitate variants for any material, and phases from the shared phase library ([#523](https://github.com/EMSuite/4DSTEM-Studio/issues/523)) ([d59b821](https://github.com/EMSuite/4DSTEM-Studio/commit/d59b821c965147b41e2a03c208b7bd2e1d4dbaf4))


### Bug Fixes

* exports from the File menu land on an exFAT drive ([#528](https://github.com/EMSuite/4DSTEM-Studio/issues/528)) ([4cea6a8](https://github.com/EMSuite/4DSTEM-Studio/commit/4cea6a8c9d353a4f059889b73d9eab0575c78e39))
* the EDX energy-axis refinement reads from 0.6 keV (SpectroKit 0.17.2, FormatoKit 0.22.0, ImagoKit 0.12.0, CuboKit 0.13.0) ([#534](https://github.com/EMSuite/4DSTEM-Studio/issues/534)) ([0341209](https://github.com/EMSuite/4DSTEM-Studio/commit/034120989fa59d03484bc13189a9f87abf0e4e25))

## [5.4.3](https://github.com/EMSuite/4DSTEM-Studio/compare/v5.4.2...v5.4.3) (2026-11-18)


### Bug Fixes

* the website download is named 4DSTEM Studio, on screen and in its files ([#498](https://github.com/EMSuite/4DSTEM-Studio/issues/498)) ([4160928](https://github.com/EMSuite/4DSTEM-Studio/commit/4160928e2137a8844341e2e10fd43d99b39b554a))

## [5.4.2](https://github.com/EMSuite/4DSTEM-Studio/compare/v5.4.1...v5.4.2) (2026-11-18)


### Bug Fixes

* a Grains and phases run writes its counts like the other sources ([#486](https://github.com/EMSuite/4DSTEM-Studio/issues/486)) ([e08097b](https://github.com/EMSuite/4DSTEM-Studio/commit/e08097baa24e7072e1f847a115570700350675fa)), closes [#480](https://github.com/EMSuite/4DSTEM-Studio/issues/480)
* saved disk-centre labels come back after the dataset's folder moved ([#489](https://github.com/EMSuite/4DSTEM-Studio/issues/489)) ([a595cbe](https://github.com/EMSuite/4DSTEM-Studio/commit/a595cbe0342af370d825f7157940c54766f927bc))
* take CuboKit 0.12.1 and DiffractoKit 0.18.1 (SiGe Bragg origin, ellipse on crystalline rings) ([#492](https://github.com/EMSuite/4DSTEM-Studio/issues/492)) ([d7ccc0f](https://github.com/EMSuite/4DSTEM-Studio/commit/d7ccc0f91a218c80608de9509c28a1554a634b43))
* take EMSuiteUI 0.12.4 (run bar follows its count, EDS Auto ID Kα rule, sidebar rows press to VoiceOver) ([#491](https://github.com/EMSuite/4DSTEM-Studio/issues/491)) ([0e7d228](https://github.com/EMSuite/4DSTEM-Studio/commit/0e7d228c743efce6ef78637b3507b805cdb07ccf))
* take FormatoKit 0.18.0, SpectroKit 0.16.0 and EMSuiteUI 0.13.0 (DM4 read memory, Auto ID near misses) ([#493](https://github.com/EMSuite/4DSTEM-Studio/issues/493)) ([2c16eb6](https://github.com/EMSuite/4DSTEM-Studio/commit/2c16eb63cfb7916177809bbe2928dd0ee46ef2f5))

## [5.4.1](https://github.com/macEMSuite/mac4DSTEM/compare/v5.4.0...v5.4.1) (2026-11-16)


### Bug Fixes

* the store build's Copy Connection Command registers 4DSTEM Studio as one word ([#478](https://github.com/macEMSuite/mac4DSTEM/issues/478)) ([3f3e501](https://github.com/macEMSuite/mac4DSTEM/commit/3f3e501c3943e80e30506c5114fbcb68d2eaa0ce)), closes [#477](https://github.com/macEMSuite/mac4DSTEM/issues/477)

## [5.4.0](https://github.com/macEMSuite/mac4DSTEM/compare/v5.3.1...v5.4.0) (2026-11-16)


### Features

* an orientation map per phase for phase mapping from the structures ([#393](https://github.com/macEMSuite/mac4DSTEM/issues/393)) ([ef013da](https://github.com/macEMSuite/mac4DSTEM/commit/ef013da36d8d67b2355945ac86f2a91984977f05))
* claimed disks for a phase map made from the structures ([#419](https://github.com/macEMSuite/mac4DSTEM/issues/419)) ([39ff0b8](https://github.com/macEMSuite/mac4DSTEM/commit/39ff0b8596b733fbe1af86a701f59c3ecb6522b1))
* closing, opening another file or quitting asks before it stops a running analysis ([#401](https://github.com/macEMSuite/mac4DSTEM/issues/401)) ([93bea93](https://github.com/macEMSuite/mac4DSTEM/commit/93bea933fb08ada0c7b8eb593ba83a6de1229f4d))
* Grains and phases (no matrix), the best phase per position with its reliability ([#420](https://github.com/macEMSuite/mac4DSTEM/issues/420)) ([bfe0f01](https://github.com/macEMSuite/mac4DSTEM/commit/bfe0f0152a125849d18933e0cb70fc6f52661684))
* Keep in memory by default when the cube fits a quarter of the RAM ([#407](https://github.com/macEMSuite/mac4DSTEM/issues/407)) ([f60e6c2](https://github.com/macEMSuite/mac4DSTEM/commit/f60e6c20ec611820f03caf30a68146ef4e6c2fe6))
* Keep in memory holds the cube at its stored bit depth ([#392](https://github.com/macEMSuite/mac4DSTEM/issues/392)) ([23e2822](https://github.com/macEMSuite/mac4DSTEM/commit/23e28222a5f3a45973e1e8d59f26332e3c7e9864))
* Materials Project lookup through the agent door ([#382](https://github.com/macEMSuite/mac4DSTEM/issues/382)) ([4389fbe](https://github.com/macEMSuite/mac4DSTEM/commit/4389fbe50707af01409e5664e84a5a7435f11e67))
* the agent door reaches Settings, Clear Calibration, Remove Fine-Tuned Model, Reopen Without This Session, Release cube and the demo ([#380](https://github.com/macEMSuite/mac4DSTEM/issues/380)) ([4ce2014](https://github.com/macEMSuite/mac4DSTEM/commit/4ce201436416c781e5ba8b680baadff7f59a2c83))
* the agent door reaches the EDS room: get_eds, set_eds, run_eds, and run_task quantifies a spectrum image alone ([#375](https://github.com/macEMSuite/mac4DSTEM/issues/375)) ([1374f67](https://github.com/macEMSuite/mac4DSTEM/commit/1374f67c67a3ba7bbe6e7cbaf678f8826b9d9de8))
* the agent door sets the view: pane zoom, display orientation and mirror, fit overlay, Same scale ([#384](https://github.com/macEMSuite/mac4DSTEM/issues/384)) ([7891e2d](https://github.com/macEMSuite/mac4DSTEM/commit/7891e2db7db32d6e429f8be7e121cf5140bc3cfc))
* type the R–Q rotation and transpose in Prepare and set_calibration, as py4DSTEM's QR_rotation and QR_flip ([#417](https://github.com/macEMSuite/mac4DSTEM/issues/417)) ([1267cc5](https://github.com/macEMSuite/mac4DSTEM/commit/1267cc5e2a945223f57f1cb2b3b1ab9630e9fedf))


### Bug Fixes

* a crafted sidecar crop or RGBA map is refused or clipped instead of trapping ([#383](https://github.com/macEMSuite/mac4DSTEM/issues/383)) ([cbfe69d](https://github.com/macEMSuite/mac4DSTEM/commit/cbfe69d48930d7b74c765ab665f1859fbecbf912))
* a dataset switch during a residency or open await publishes nothing onto the new dataset ([#395](https://github.com/macEMSuite/mac4DSTEM/issues/395)) ([ea91348](https://github.com/macEMSuite/mac4DSTEM/commit/ea913488436f7bc151ec09c50b176ef9d5fbf154))
* a malformed precipitate class map is refused with a sentence instead of trapping ([#387](https://github.com/macEMSuite/mac4DSTEM/issues/387)) ([97c9641](https://github.com/macEMSuite/mac4DSTEM/commit/97c9641f6b08ff0ad240e918b1a0dc1304851d54))
* a phase map with the matrix mostly not indexed names the origin and the distortion fit ([#394](https://github.com/macEMSuite/mac4DSTEM/issues/394)) ([c52f54b](https://github.com/macEMSuite/mac4DSTEM/commit/c52f54b2193e78f9d156b413818eeec8109a984d)), closes [#298](https://github.com/macEMSuite/mac4DSTEM/issues/298)
* a release run in a fresh tag checkout creates its dmgbuild venv ([70d9208](https://github.com/macEMSuite/mac4DSTEM/commit/70d9208d0449109ac5940822007ddd3561b57999))
* a scattered centre-of-mass origin points to Origin from Bragg Peaks ([#436](https://github.com/macEMSuite/mac4DSTEM/issues/436)) ([f273a35](https://github.com/macEMSuite/mac4DSTEM/commit/f273a35722b34a84d0c21eb0fdbe0376f1d14521))
* a sidecar write returns its own lineage omission instead of leaving it in a global ([#399](https://github.com/macEMSuite/mac4DSTEM/issues/399)) ([44f8b1a](https://github.com/macEMSuite/mac4DSTEM/commit/44f8b1a78307dcb92818b6e8481dfb457193f7ca))
* a stale parallax depth index names no depth instead of trapping ([#389](https://github.com/macEMSuite/mac4DSTEM/issues/389)) ([718f5f3](https://github.com/macEMSuite/mac4DSTEM/commit/718f5f3fdcbbb347900a7c0036e69f791d4bef21))
* a strain map computed without the ellipse says so beside its Quantitative badge ([#403](https://github.com/macEMSuite/mac4DSTEM/issues/403)) ([e9ddb81](https://github.com/macEMSuite/mac4DSTEM/commit/e9ddb81f62f34e703f08a237efcbcbef22c4237d))
* a typed-zones phase map records the excitation slab of each phase ([#433](https://github.com/macEMSuite/mac4DSTEM/issues/433)) ([6643cf1](https://github.com/macEMSuite/mac4DSTEM/commit/6643cf1ca434ef89e28580deafeb737f40f8164a))
* a virtual-detector run lands at most once ([#400](https://github.com/macEMSuite/mac4DSTEM/issues/400)) ([77f5744](https://github.com/macEMSuite/mac4DSTEM/commit/77f57442bb31dfef534920a4b3d1a3d5165b389c))
* Build Kernel keeps an origin set by hand ([#432](https://github.com/macEMSuite/mac4DSTEM/issues/432)) ([4937049](https://github.com/macEMSuite/mac4DSTEM/commit/4937049071af2bab99d6202d9cff3693ad6478f1))
* closing a dataset window releases its resident cube and the file at once ([#429](https://github.com/macEMSuite/mac4DSTEM/issues/429)) ([a6b9545](https://github.com/macEMSuite/mac4DSTEM/commit/a6b9545acf72e8e617dac295734106b2b6c99199))
* crafted 4D files are refused instead of trapping ([#379](https://github.com/macEMSuite/mac4DSTEM/issues/379)) ([db18fdd](https://github.com/macEMSuite/mac4DSTEM/commit/db18fdda7a3bd65c45f77c4ba159499de816b211))
* DPC guidance no longer asks for an origin that is already set ([#431](https://github.com/macEMSuite/mac4DSTEM/issues/431)) ([b732011](https://github.com/macEMSuite/mac4DSTEM/commit/b732011706234c16d7724fa0e285aa9bdcb98848))
* File › Open offers .hspy files, which the HDF5 reader opens ([#463](https://github.com/macEMSuite/mac4DSTEM/issues/463)) ([ee4c87e](https://github.com/macEMSuite/mac4DSTEM/commit/ee4c87e4989bb6823684333e024745f06eba2970))
* Grains and phases offers no claimed-disks overlay instead of asking for a new run ([#456](https://github.com/macEMSuite/mac4DSTEM/issues/456)) ([b2cd3a1](https://github.com/macEMSuite/mac4DSTEM/commit/b2cd3a146cff9818b5ebd2bb941ea4aea21f0b79))
* Grains and phases offers no claimed-disks overlay instead of asking for a new run ([#462](https://github.com/macEMSuite/mac4DSTEM/issues/462)) ([b2cd3a1](https://github.com/macEMSuite/mac4DSTEM/commit/b2cd3a146cff9818b5ebd2bb941ea4aea21f0b79))
* hold back Grains and phases for 5.4.0 ([#475](https://github.com/macEMSuite/mac4DSTEM/issues/475)) ([081021b](https://github.com/macEMSuite/mac4DSTEM/commit/081021b0ded1f3db2a147ca59969d27efa514268))
* NaN or empty data in DPC, parallax, fit overlays and Quick Look no longer traps ([#385](https://github.com/macEMSuite/mac4DSTEM/issues/385)) ([70c0234](https://github.com/macEMSuite/mac4DSTEM/commit/70c02346ef4faeec4ad52192b07e65fb5e5afc19))
* NaN, infinite or empty data in DPC, parallax, fit overlays and Quick Look is refused or drawn black instead of trapping ([70c0234](https://github.com/macEMSuite/mac4DSTEM/commit/70c02346ef4faeec4ad52192b07e65fb5e5afc19))
* one open at a time, claimed before the open's first await ([#405](https://github.com/macEMSuite/mac4DSTEM/issues/405)) ([65b3772](https://github.com/macEMSuite/mac4DSTEM/commit/65b37726363d0de4b5d0f8b65032d0282f6f5ddc))
* phase mapping progress moves through both passes ([#381](https://github.com/macEMSuite/mac4DSTEM/issues/381)) ([288ac3b](https://github.com/macEMSuite/mac4DSTEM/commit/288ac3b88f40a032c2ff28c7b913df91d9a63953))
* preparing the learned detector loads a package once however many callers wait ([#398](https://github.com/macEMSuite/mac4DSTEM/issues/398)) ([30a2df6](https://github.com/macEMSuite/mac4DSTEM/commit/30a2df68fe958749f78c0a7896d323d33eaf5c1e))
* real-data acceptance pins follow the py4DSTEM disk-detection defaults ([#444](https://github.com/macEMSuite/mac4DSTEM/issues/444)) ([35ed281](https://github.com/macEMSuite/mac4DSTEM/commit/35ed281a91aca932afbdef941ac28332970c3ad3))
* Settings &gt; Agents &gt; Folder &gt; Choose… opens a folder panel ([#457](https://github.com/macEMSuite/mac4DSTEM/issues/457)) ([3321d67](https://github.com/macEMSuite/mac4DSTEM/commit/3321d67949c14f75b371b9dbe7a692b10031ae27))
* Settings &gt; Agents &gt; Folder &gt; Choose… opens a folder panel ([#465](https://github.com/macEMSuite/mac4DSTEM/issues/465)) ([3321d67](https://github.com/macEMSuite/mac4DSTEM/commit/3321d67949c14f75b371b9dbe7a692b10031ae27))
* the ACOM full-scan estimate counts a monoclinic phase's 4x library ([#418](https://github.com/macEMSuite/mac4DSTEM/issues/418)) ([d2c0eea](https://github.com/macEMSuite/mac4DSTEM/commit/d2c0eea62aa24d6bce07d96ed933028f752ea6ef))
* the agent door refuses an open during a run, naming the run ([#409](https://github.com/macEMSuite/mac4DSTEM/issues/409)) ([def0b0a](https://github.com/macEMSuite/mac4DSTEM/commit/def0b0a6275f1acf9fa42f759712c19a765b355c))
* the agent door's busy, failure and open answers agree with the window ([#378](https://github.com/macEMSuite/mac4DSTEM/issues/378)) ([10e4642](https://github.com/macEMSuite/mac4DSTEM/commit/10e46425fbe1b56a9f5b9461772e60ed33cfd47b))
* the agent door's tool layer reads bounded files, creates files exclusively, finds a moved Agent folder, quotes agent text ([#376](https://github.com/macEMSuite/mac4DSTEM/issues/376)) ([f527167](https://github.com/macEMSuite/mac4DSTEM/commit/f5271670de17f46f083e874e7c3dc3e698227f71))
* the App Store build is named 4DSTEM Studio (guideline 5.2.5) ([#474](https://github.com/macEMSuite/mac4DSTEM/issues/474)) ([eeea697](https://github.com/macEMSuite/mac4DSTEM/commit/eeea69733bb856176706cebe6bef473594104eab))
* the Bragg vector map shows the disks whatever the intensity scale ([#448](https://github.com/macEMSuite/mac4DSTEM/issues/448)) ([7c181a6](https://github.com/macEMSuite/mac4DSTEM/commit/7c181a62b47f06f0fa9d2d9a3c39787a1b203e31))
* the Bragg vector map shows the disks whatever the intensity scale ([#450](https://github.com/macEMSuite/mac4DSTEM/issues/450)) ([7c181a6](https://github.com/macEMSuite/mac4DSTEM/commit/7c181a62b47f06f0fa9d2d9a3c39787a1b203e31))
* the door's virtual detector keeps both radii when the new inner is beyond the old outer ([#449](https://github.com/macEMSuite/mac4DSTEM/issues/449)) ([b1256ca](https://github.com/macEMSuite/mac4DSTEM/commit/b1256ca2e65667c44449dd227371fd6118643e8a))
* the door's virtual detector keeps both radii when the new inner is beyond the old outer ([#451](https://github.com/macEMSuite/mac4DSTEM/issues/451)) ([b1256ca](https://github.com/macEMSuite/mac4DSTEM/commit/b1256ca2e65667c44449dd227371fd6118643e8a))
* the door's workflow guide says to act on a flagged result before the next step ([#447](https://github.com/macEMSuite/mac4DSTEM/issues/447)) ([ec34868](https://github.com/macEMSuite/mac4DSTEM/commit/ec34868c451200302dfd510d0fba307b52abdf1a))
* the latest saved-result pick wins when two finish out of order ([#397](https://github.com/macEMSuite/mac4DSTEM/issues/397)) ([896f09d](https://github.com/macEMSuite/mac4DSTEM/commit/896f09d341d473a99764b9f328f79a3a7bbd1065))
* the open preview's stride counts the bytes a binned view reads ([#424](https://github.com/macEMSuite/mac4DSTEM/issues/424)) ([48f9c09](https://github.com/macEMSuite/mac4DSTEM/commit/48f9c09c546cc1ac3a9cc8c1f9155e843b3e7c72))
* the phase-contrast memory budget counts the products it holds after the fit ([#425](https://github.com/macEMSuite/mac4DSTEM/issues/425)) ([a604f16](https://github.com/macEMSuite/mac4DSTEM/commit/a604f168fe31590b2049bbb298ff8b9f61423fd7))
* the scattered centre-of-mass hint says it is for spot patterns ([#459](https://github.com/macEMSuite/mac4DSTEM/issues/459)) ([3927fd7](https://github.com/macEMSuite/mac4DSTEM/commit/3927fd75562c2bb4288616632abefe49103a78bd))
* the scattered centre-of-mass hint says it is for spot patterns ([#464](https://github.com/macEMSuite/mac4DSTEM/issues/464)) ([3927fd7](https://github.com/macEMSuite/mac4DSTEM/commit/3927fd75562c2bb4288616632abefe49103a78bd))
* the Thronsen parity test states the parabolic subpixel fit its pins were recorded with ([#443](https://github.com/macEMSuite/mac4DSTEM/issues/443)) ([0032f09](https://github.com/macEMSuite/mac4DSTEM/commit/0032f09288b491ffedf4f1df4cfb04918338c6bd))
* the Thronsen parity test states the parabolic subpixel fit its pins were recorded with ([#453](https://github.com/macEMSuite/mac4DSTEM/issues/453)) ([0032f09](https://github.com/macEMSuite/mac4DSTEM/commit/0032f09288b491ffedf4f1df4cfb04918338c6bd))
* the update window shows the short release notes, not raw CHANGELOG lines ([#434](https://github.com/macEMSuite/mac4DSTEM/issues/434)) ([1acc52b](https://github.com/macEMSuite/mac4DSTEM/commit/1acc52b2460732a8ae1b9f181f32bb7e3e6b5f66))
* the virtual detector and the mean and max patterns are computed off the main thread ([#428](https://github.com/macEMSuite/mac4DSTEM/issues/428)) ([0690030](https://github.com/macEMSuite/mac4DSTEM/commit/0690030d0ee897c9183227f92ee869297a7b9c6e))
* under a beam stop the origin row gives only the stop's remedy ([#454](https://github.com/macEMSuite/mac4DSTEM/issues/454)) ([647a9ad](https://github.com/macEMSuite/mac4DSTEM/commit/647a9adaca3194b44c71f6334876c0b4f01dd16d))
* under a beam stop the origin row gives only the stop's remedy ([#455](https://github.com/macEMSuite/mac4DSTEM/issues/455)) ([647a9ad](https://github.com/macEMSuite/mac4DSTEM/commit/647a9adaca3194b44c71f6334876c0b4f01dd16d))
* whole counts are written without a grouping separator ([#430](https://github.com/macEMSuite/mac4DSTEM/issues/430)) ([6cd0168](https://github.com/macEMSuite/mac4DSTEM/commit/6cd0168114b2a4d5c81a1dcc59b31b56a3a7b4fe))


### Performance Improvements

* phase-contrast alignment re-centres its stacks in place ([#440](https://github.com/macEMSuite/mac4DSTEM/issues/440)) ([3805fc2](https://github.com/macEMSuite/mac4DSTEM/commit/3805fc2a3f38e0cb33d1ff3b9eebef887d735b65))
* the Keep-in-memory fill reads in 64 MiB tiles and drops a stale cube before allocating ([#406](https://github.com/macEMSuite/mac4DSTEM/issues/406)) ([5372a2a](https://github.com/macEMSuite/mac4DSTEM/commit/5372a2a2a73d5eff901237f1250fd5204ff1b1de))

## [5.3.1](https://github.com/macEMSuite/mac4DSTEM/compare/v5.3.0...v5.3.1) (2026-11-14)


### Bug Fixes

* a cube from another file no longer shows the previous file's EDS maps ([#327](https://github.com/macEMSuite/mac4DSTEM/issues/327)) ([345776b](https://github.com/macEMSuite/mac4DSTEM/commit/345776b98d04afa6e5db52790e9543d26adbdd29)), closes [#322](https://github.com/macEMSuite/mac4DSTEM/issues/322)
* a file the app may not read is refused as unreadable; StaleTaskJourney opens its fixture in place ([#359](https://github.com/macEMSuite/mac4DSTEM/issues/359)) ([bf36437](https://github.com/macEMSuite/mac4DSTEM/commit/bf364375850d5ec4d69a87b979061e513ebea27f))
* a new dataset starts with an empty phase list ([#317](https://github.com/macEMSuite/mac4DSTEM/issues/317)) ([20b4414](https://github.com/macEMSuite/mac4DSTEM/commit/20b4414c01a483cd92e5d5cb21691e4e0f5dfceb))
* a typed orientation relationship stands for all its variants in the matrix ([#358](https://github.com/macEMSuite/mac4DSTEM/issues/358)) ([8c81635](https://github.com/macEMSuite/mac4DSTEM/commit/8c816359bb425606ca9eb4ff67ab27abd44cb673))
* an empty virtual detector and an origin with no measured position are refused ([#343](https://github.com/macEMSuite/mac4DSTEM/issues/343)) ([37e71e7](https://github.com/macEMSuite/mac4DSTEM/commit/37e71e76e3d86ac0da9eb5d04f4fcf5fb21ff6d9))
* Calibrate Q from crystal reads diamond [110] rings from {111} (double-diffraction shells, DiffractoKit 0.16.0) ([#352](https://github.com/macEMSuite/mac4DSTEM/issues/352)) ([28daf6b](https://github.com/macEMSuite/mac4DSTEM/commit/28daf6b3f1be3d75649ba544ffce08f2d40a4176))
* calibrated Bragg vectors keep the count of positions where detection failed ([#328](https://github.com/macEMSuite/mac4DSTEM/issues/328)) ([8042c20](https://github.com/macEMSuite/mac4DSTEM/commit/8042c20e4ac5e7022440c86a08ebd75a6e167039)), closes [#302](https://github.com/macEMSuite/mac4DSTEM/issues/302)
* fine-tuning scales a windowed pattern's dose as inference does ([#335](https://github.com/macEMSuite/mac4DSTEM/issues/335)) ([fc654dd](https://github.com/macEMSuite/mac4DSTEM/commit/fc654dd934f7907482b9ebf5ede8574a7a6a6f63))
* Fit Distortion from Spots fits Phase mapping's matrix, not the last added phase ([#316](https://github.com/macEMSuite/mac4DSTEM/issues/316)) ([e174530](https://github.com/macEMSuite/mac4DSTEM/commit/e174530878712855cc03320317b52182ea014979))
* opening a dataset writes nothing on its volume (read-only Recents bookmark) ([#329](https://github.com/macEMSuite/mac4DSTEM/issues/329)) ([4d23857](https://github.com/macEMSuite/mac4DSTEM/commit/4d2385712aad9dc27c3cbe1a0681a992b6e1e3bb))
* phase mapping refuses an origin that is not a measured beam centre ([#346](https://github.com/macEMSuite/mac4DSTEM/issues/346)) ([7e14151](https://github.com/macEMSuite/mac4DSTEM/commit/7e1415191155879d72bac273467a0ae7670b04b1))
* placing a virtual detector no longer moves the origin; Prepare sets a centre by hand ([#360](https://github.com/macEMSuite/mac4DSTEM/issues/360)) ([899a12a](https://github.com/macEMSuite/mac4DSTEM/commit/899a12a90759dbcbaf48fdf4cefcfdfd585889a1))
* **release:** new Sparkle update key after the keychain loss ([#287](https://github.com/macEMSuite/mac4DSTEM/issues/287)) ([9252fb1](https://github.com/macEMSuite/mac4DSTEM/commit/9252fb173907bfddc76e8c3d3951700c964685d3)), closes [#285](https://github.com/macEMSuite/mac4DSTEM/issues/285)
* sidebar task rows and Workspace › Next/Previous Task choose the task through accessibility and the keyboard ([#319](https://github.com/macEMSuite/mac4DSTEM/issues/319)) ([5db2ba1](https://github.com/macEMSuite/mac4DSTEM/commit/5db2ba1041c2261ff8e6eb82e37a351b6a0580e7))
* the task bar shows one ellipsis, no rate, and a spaced Cancel ([#362](https://github.com/macEMSuite/mac4DSTEM/issues/362)) ([d9ac2cf](https://github.com/macEMSuite/mac4DSTEM/commit/d9ac2cf3c4fcdb56e1072f72c218d1e726fde8eb))
* the UI test runner keeps one signature in gate and drive runs ([#331](https://github.com/macEMSuite/mac4DSTEM/issues/331)) ([0b35b25](https://github.com/macEMSuite/mac4DSTEM/commit/0b35b25704b8b6c5b51575c420ab97337e431dfc))
* Thronsen A parity pin moves to the 98.59 % main reads (accepted drift) ([#354](https://github.com/macEMSuite/mac4DSTEM/issues/354)) ([aae9cc8](https://github.com/macEMSuite/mac4DSTEM/commit/aae9cc845125a1385a0cd5e4faedefc9d53537b5))
* Thronsen A parity pin moves to the 98.59 % main reads (accepted, [#345](https://github.com/macEMSuite/mac4DSTEM/issues/345)) ([aae9cc8](https://github.com/macEMSuite/mac4DSTEM/commit/aae9cc845125a1385a0cd5e4faedefc9d53537b5))

## [5.3.0](https://github.com/mac4DSTEM/mac4DSTEM/compare/v5.2.0...v5.3.0) (2026-11-12)


### Features

* agent door pattern views: a cut of the pattern, the pattern without disk circles, raw counts around a pixel ([#234](https://github.com/mac4DSTEM/mac4DSTEM/issues/234)) ([3a4e3d5](https://github.com/mac4DSTEM/mac4DSTEM/commit/3a4e3d5800aeaab3031d5789882b73c77f5e0922))
* agent door pattern views: a cut of the pattern, the pattern without disk circles, raw counts around a pixel ([#248](https://github.com/mac4DSTEM/mac4DSTEM/issues/248)) ([3a4e3d5](https://github.com/mac4DSTEM/mac4DSTEM/commit/3a4e3d5800aeaab3031d5789882b73c77f5e0922))
* agent door phase list: add a phase from a CIF, mark the matrix, set a phase's excitation slab, read the last run ([#251](https://github.com/mac4DSTEM/mac4DSTEM/issues/251)) ([f32331b](https://github.com/mac4DSTEM/mac4DSTEM/commit/f32331b66006a142e5da243004755f6bdc0beb92))
* agent door sets the remaining disk detection fields: subpixel, upsampling, pattern smoothing, absolute threshold, reference peak ([#235](https://github.com/mac4DSTEM/mac4DSTEM/issues/235)) ([9fa0f91](https://github.com/mac4DSTEM/mac4DSTEM/commit/9fa0f91a811fac968ce8966a9e32b7dfb15ec176))
* agent door sets the remaining disk detection fields: subpixel, upsampling, pattern smoothing, absolute threshold, reference peak ([#241](https://github.com/mac4DSTEM/mac4DSTEM/issues/241)) ([9fa0f91](https://github.com/mac4DSTEM/mac4DSTEM/commit/9fa0f91a811fac968ce8966a9e32b7dfb15ec176))
* agent door setup notes, and a scan map frame an agent can find ([#237](https://github.com/mac4DSTEM/mac4DSTEM/issues/237)) ([3077449](https://github.com/mac4DSTEM/mac4DSTEM/commit/3077449480b9f60cf398463192e10a621bbecc51))
* agent door setup notes, and a scan map frame an agent can find ([#249](https://github.com/mac4DSTEM/mac4DSTEM/issues/249)) ([3077449](https://github.com/mac4DSTEM/mac4DSTEM/commit/3077449480b9f60cf398463192e10a621bbecc51))
* agent door workflow guide: how to work through a scan and judge each step ([#236](https://github.com/mac4DSTEM/mac4DSTEM/issues/236)) ([0c985da](https://github.com/mac4DSTEM/mac4DSTEM/commit/0c985daaec49aad1c7fef7afffae408b7a3af7d7))
* agent door workflow guide: how to work through a scan and judge each step ([#247](https://github.com/mac4DSTEM/mac4DSTEM/issues/247)) ([0c985da](https://github.com/mac4DSTEM/mac4DSTEM/commit/0c985daaec49aad1c7fef7afffae408b7a3af7d7))
* agent door: an Agent folder for batches: an agent lists, opens and saves results in one folder the person chooses ([#205](https://github.com/mac4DSTEM/mac4DSTEM/issues/205)) ([324bf74](https://github.com/mac4DSTEM/mac4DSTEM/commit/324bf74ff9b5eaa49d049e32e10501cc0f816aff))
* agent door: Claude and other agents on this Mac look at mac4DSTEM's windows over MCP ([#157](https://github.com/mac4DSTEM/mac4DSTEM/issues/157)) ([1b325f7](https://github.com/mac4DSTEM/mac4DSTEM/commit/1b325f7343404b92f05a4e7755e0e667dfa5ae67))
* agent door: get_scan_map, the scan map in scan coordinates, so an agent picks a precipitate's position ([#213](https://github.com/mac4DSTEM/mac4DSTEM/issues/213)) ([52520e7](https://github.com/mac4DSTEM/mac4DSTEM/commit/52520e78b5d4bf8ce8c4eb7948ee68d52413d1bc))
* agent door: probe kernel tools: an agent reads and sets the probe radius, builds the kernel and picks the detector ([#212](https://github.com/mac4DSTEM/mac4DSTEM/issues/212)) ([4b470b9](https://github.com/mac4DSTEM/mac4DSTEM/commit/4b470b92963da8c42d15a808c3f34ac09f2290a2))
* agent door: run and tune: an agent moves to a scan position, tunes disk detection, and presses Run and Stop ([#202](https://github.com/mac4DSTEM/mac4DSTEM/issues/202)) ([e85eb30](https://github.com/mac4DSTEM/mac4DSTEM/commit/e85eb30c7c3711a267a1ba4893aa423df8f4016f))
* agent door: select_task, and Phase mapping's settings for an agent to read and set ([#215](https://github.com/mac4DSTEM/mac4DSTEM/issues/215)) ([5743f93](https://github.com/mac4DSTEM/mac4DSTEM/commit/5743f9313689a97853deb3c17c848f59ecf4319b))
* agent door: set_calibration and run_calibration, Prepare's calibration for an agent ([#216](https://github.com/mac4DSTEM/mac4DSTEM/issues/216)) ([662d153](https://github.com/mac4DSTEM/mac4DSTEM/commit/662d1535a0695aca59c22c24ad7351ea7548f5a5))
* Check for Updates… in the website download (Sparkle) ([#182](https://github.com/mac4DSTEM/mac4DSTEM/issues/182)) ([a5cd2fb](https://github.com/mac4DSTEM/mac4DSTEM/commit/a5cd2fb947b008a28f51ab149f1929f57be9fb2e))
* Count variants on a phase map made from the structures ([#253](https://github.com/mac4DSTEM/mac4DSTEM/issues/253)) ([1b7addc](https://github.com/mac4DSTEM/mac4DSTEM/commit/1b7addc924905a8dea9d0bbc88a4766fabe3e35b))
* Fit Distortion from Spots in Prepare, for a scan of one crystal ([#220](https://github.com/mac4DSTEM/mac4DSTEM/issues/220)) ([b08c0ba](https://github.com/mac4DSTEM/mac4DSTEM/commit/b08c0ba6de024c1ad3d14b8129f856b23d7b182e))
* Map Phases finds the orientations from the structures; typed zone axes become an Advanced switch ([#243](https://github.com/mac4DSTEM/mac4DSTEM/issues/243)) ([0270842](https://github.com/mac4DSTEM/mac4DSTEM/commit/027084252ab099bd6014e5189a018e0aeb201a8c))
* open Merlin's multi-file save and EMPAD pairs of other names, asking once for the folder under the sandbox ([#183](https://github.com/mac4DSTEM/mac4DSTEM/issues/183)) ([61f5a4d](https://github.com/mac4DSTEM/mac4DSTEM/commit/61f5a4d68cd6294cb109f7128da669e0b4578380))
* Settings shows how much the learned detector's model caches hold ([#181](https://github.com/mac4DSTEM/mac4DSTEM/issues/181)) ([1c7921f](https://github.com/mac4DSTEM/mac4DSTEM/commit/1c7921f37bd72d6bb4172c599b53c086185b458c))
* the agent door reaches every analysis ([#255](https://github.com/mac4DSTEM/mac4DSTEM/issues/255)) ([011762c](https://github.com/mac4DSTEM/mac4DSTEM/commit/011762c0749f2e858a8b2c25b4cdea9790b9d6a8))
* the Al–Mg–Si preset leaves the Add Phase menu ([#250](https://github.com/mac4DSTEM/mac4DSTEM/issues/250)) ([6cb9b24](https://github.com/mac4DSTEM/mac4DSTEM/commit/6cb9b248e5f582b3065249ef71b287b4d7b8b261))


### Bug Fixes

* a Cancel at the companion folder prompt is a status line, not an error, and a granted folder is remembered across launches ([#187](https://github.com/mac4DSTEM/mac4DSTEM/issues/187)) ([70816d0](https://github.com/mac4DSTEM/mac4DSTEM/commit/70816d00893bee9f7d04785ad0a21c234aa33cb5))
* a cleared or typed Q scale stays cleared on a rewind, and ptychography reads stale after a new origin or Q ([#154](https://github.com/mac4DSTEM/mac4DSTEM/issues/154)) ([39064d6](https://github.com/mac4DSTEM/mac4DSTEM/commit/39064d61805fd051075da80dc5d0afb6abac8fd6))
* a file opened from Finder fills the empty window instead of opening a second one ([#166](https://github.com/mac4DSTEM/mac4DSTEM/issues/166)) ([45ad430](https://github.com/mac4DSTEM/mac4DSTEM/commit/45ad430605c7cc67b818ab07aae32f0f2a15d2f6))
* a HyperSpy file's Q and R pixel scale are read from its axes ([#214](https://github.com/mac4DSTEM/mac4DSTEM/issues/214)) ([a9585d2](https://github.com/mac4DSTEM/mac4DSTEM/commit/a9585d2c6baa3d5d0edbb9e26d064d1a11842344))
* a reopened session has its imported phases and phase-mapping settings back ([#152](https://github.com/mac4DSTEM/mac4DSTEM/issues/152)) ([be6c77c](https://github.com/mac4DSTEM/mac4DSTEM/commit/be6c77cca25d4d398c8169acc88b544e5bea852f))
* a reopened session's phase-mapping run is named in the Phases section ([#149](https://github.com/mac4DSTEM/mac4DSTEM/issues/149)) ([8e9f7aa](https://github.com/mac4DSTEM/mac4DSTEM/commit/8e9f7aa6adc1891abc7f7b7bd60704acdcd4d93b))
* agent door answers agree: a point in numbers, one subpixel name, can_run, unreadable sidecar named ([#233](https://github.com/mac4DSTEM/mac4DSTEM/issues/233)) ([18a1168](https://github.com/mac4DSTEM/mac4DSTEM/commit/18a116866c1c9a2af68bfc76c44bcd95c7d48654))
* agent door answers agree: a point in numbers, one subpixel name, can_run, unreadable sidecar named ([#240](https://github.com/mac4DSTEM/mac4DSTEM/issues/240)) ([18a1168](https://github.com/mac4DSTEM/mac4DSTEM/commit/18a116866c1c9a2af68bfc76c44bcd95c7d48654))
* agent door says when a kernel or probe radius moves a disk setting, and logs every agent action ([#232](https://github.com/mac4DSTEM/mac4DSTEM/issues/232)) ([929b655](https://github.com/mac4DSTEM/mac4DSTEM/commit/929b65594312acfd1a06496cd27b896af6fa63eb))
* agent door says when a kernel or probe radius moves a disk setting, and logs every agent action ([#239](https://github.com/mac4DSTEM/mac4DSTEM/issues/239)) ([929b655](https://github.com/mac4DSTEM/mac4DSTEM/commit/929b65594312acfd1a06496cd27b896af6fa63eb))
* agent door: the pattern picture shows the detected disks as a Retina pane does ([#188](https://github.com/mac4DSTEM/mac4DSTEM/issues/188)) ([76cf9c6](https://github.com/mac4DSTEM/mac4DSTEM/commit/76cf9c6ecadb7f864eb67f7c86b74ae1b3d2eacb))
* Calibrate Q from crystal asks for an approximate pixel size when the rings fit two shells ([#177](https://github.com/mac4DSTEM/mac4DSTEM/issues/177)) ([52b32ef](https://github.com/mac4DSTEM/mac4DSTEM/commit/52b32efb7cc559928699d7a8fa2a5478e73254ba))
* Calibrate Q from crystal lets the file's pixel size decide between two ring assignments ([#171](https://github.com/mac4DSTEM/mac4DSTEM/issues/171)) ([0261651](https://github.com/mac4DSTEM/mac4DSTEM/commit/026165102d1be3ee17e3a51e8a82ebc14db405b2))
* Calibrate Q from crystal uses DiffractoKit 0.12.1 and asks which ring when two assignments fit equally ([#170](https://github.com/mac4DSTEM/mac4DSTEM/issues/170)) ([89c5729](https://github.com/mac4DSTEM/mac4DSTEM/commit/89c5729dbf0f150857490e33f103441290513927))
* composition per object is fitted with the method the room's fit ran with ([#172](https://github.com/mac4DSTEM/mac4DSTEM/issues/172)) ([a129335](https://github.com/mac4DSTEM/mac4DSTEM/commit/a1293359de64c107859a671c5776eff709b10635))
* composition per object is one pooled fit of the object's summed spectrum ([#158](https://github.com/mac4DSTEM/mac4DSTEM/issues/158)) ([d727e78](https://github.com/mac4DSTEM/mac4DSTEM/commit/d727e7815e272217afd497524d6c05ebac5d7269))
* Crystal Maps and DPC controls say what they mean; Advanced rows open on the whole row ([#277](https://github.com/mac4DSTEM/mac4DSTEM/issues/277)) ([20bd1ac](https://github.com/mac4DSTEM/mac4DSTEM/commit/20bd1ac32e890088fa26c1889da3244c45707b4e))
* disk detection uses py4DSTEM's defaults (minimum relative intensity 0.5 %, multicorr) ([#270](https://github.com/mac4DSTEM/mac4DSTEM/issues/270)) ([6658a95](https://github.com/mac4DSTEM/mac4DSTEM/commit/6658a9586042de3cab8d9ff016591e74781d8a5c)), closes [#269](https://github.com/mac4DSTEM/mac4DSTEM/issues/269)
* emptying the thickness field removes the thickness and its N_V ([#146](https://github.com/mac4DSTEM/mac4DSTEM/issues/146)) ([c72f023](https://github.com/mac4DSTEM/mac4DSTEM/commit/c72f023930be4af7e3c6dff7ed1fe53b7aaa8d2a))
* Map Phases ignores peaks beyond the reference library's reach ([#222](https://github.com/mac4DSTEM/mac4DSTEM/issues/222)) ([3b47c5e](https://github.com/mac4DSTEM/mac4DSTEM/commit/3b47c5e215212ee3d5d1403677dc3945193de7bf)), closes [#221](https://github.com/mac4DSTEM/mac4DSTEM/issues/221)
* no probe radius is stored when the pattern holds several disks as bright as the beam ([#217](https://github.com/mac4DSTEM/mac4DSTEM/issues/217)) ([80f7d5e](https://github.com/mac4DSTEM/mac4DSTEM/commit/80f7d5ec9a8be6d879c8b4ce09fc02f8537bbd06))
* on a spot pattern the Origin & probe row points to Origin from Bragg Peaks ([#219](https://github.com/mac4DSTEM/mac4DSTEM/issues/219)) ([7e9e85d](https://github.com/mac4DSTEM/mac4DSTEM/commit/7e9e85dfcdce8cc12f812765d1d5bd33adc34528))
* on-screen numbers follow the Mac's Region everywhere ([#268](https://github.com/mac4DSTEM/mac4DSTEM/issues/268)) ([7fe3cbf](https://github.com/mac4DSTEM/mac4DSTEM/commit/7fe3cbfa91354c788e043384fefb6ef223510215)), closes [#267](https://github.com/mac4DSTEM/mac4DSTEM/issues/267)
* status lines and messages say what happened ([#272](https://github.com/mac4DSTEM/mac4DSTEM/issues/272)) ([cd31fd5](https://github.com/mac4DSTEM/mac4DSTEM/commit/cd31fd55bfa32a3ea84ea275a20f3d69a6d6c5e6))
* the ACOM scale slider keeps the orientation map, and a rewind puts ptychography controls back ([#167](https://github.com/mac4DSTEM/mac4DSTEM/issues/167)) ([6a6e00c](https://github.com/mac4DSTEM/mac4DSTEM/commit/6a6e00c485c35978371be8b8ef16b9e7d39feab5))
* the Dataset menu says Session, and four more texts from the final 5.3.0 check ([#281](https://github.com/mac4DSTEM/mac4DSTEM/issues/281)) ([98a170d](https://github.com/mac4DSTEM/mac4DSTEM/commit/98a170dd41680c4d818deefc98e4e713819b1705))
* the detector model is compiled once and kept, so Core ML's cache stops growing ([002e31f](https://github.com/mac4DSTEM/mac4DSTEM/commit/002e31f0261f4ba91ea80ac17506d5299d56a7cc))
* the disk detector model is compiled once and kept, so the Core ML cache stops growing ([#151](https://github.com/mac4DSTEM/mac4DSTEM/issues/151)) ([002e31f](https://github.com/mac4DSTEM/mac4DSTEM/commit/002e31f0261f4ba91ea80ac17506d5299d56a7cc))
* the Help menu opens the support page and Send Feedback ([#150](https://github.com/mac4DSTEM/mac4DSTEM/issues/150)) ([ba76b66](https://github.com/mac4DSTEM/mac4DSTEM/commit/ba76b664928bb007aaefd794c66dc68a176708f2))
* the object table updates when the per-object fits land and shows composition in the user's number format ([#174](https://github.com/mac4DSTEM/mac4DSTEM/issues/174)) ([57c7bbb](https://github.com/mac4DSTEM/mac4DSTEM/commit/57c7bbb4f2e98c51f499e8e8f97078f4bc9b3e0c))
* the phase map title counts the listed candidates after a session is reopened ([#176](https://github.com/mac4DSTEM/mac4DSTEM/issues/176)) ([387f986](https://github.com/mac4DSTEM/mac4DSTEM/commit/387f986f9c64b594afc5bdb2902d8bc8f3b84c02))
* the sidebar's Allow Access… button takes its own press again ([#165](https://github.com/mac4DSTEM/mac4DSTEM/issues/165)) ([2b0dfdf](https://github.com/mac4DSTEM/mac4DSTEM/commit/2b0dfdfbac8e68481c4a72c49531709cbae6d5fe))
* two files of one name (scan.h5, scan.dm4) never share or overwrite a session ([#147](https://github.com/mac4DSTEM/mac4DSTEM/issues/147)) ([7fe1205](https://github.com/mac4DSTEM/mac4DSTEM/commit/7fe1205b75f5dce57c7226c57662f73a6476a306))
* two sources of one stem never share or overwrite a session ([7fe1205](https://github.com/mac4DSTEM/mac4DSTEM/commit/7fe1205b75f5dce57c7226c57662f73a6476a306))
* variant numbers do not depend on which equivalent matrix angle the matcher returns ([#159](https://github.com/mac4DSTEM/mac4DSTEM/issues/159)) ([7bcf0f2](https://github.com/mac4DSTEM/mac4DSTEM/commit/7bcf0f29646cbeed40aac1950289354df9cb749c))

## [5.2.0](https://github.com/mac4DSTEM/mac4DSTEM/compare/v5.1.1...v5.2.0) (2026-11-05)


### Features

* Origin from Bragg Peaks, an opt-in origin for crystals whose disks pull the centre of mass ([#139](https://github.com/mac4DSTEM/mac4DSTEM/issues/139)) ([8266df0](https://github.com/mac4DSTEM/mac4DSTEM/commit/8266df06f8ffbccce0459731c7a034fdcb56db18))


### Bug Fixes

* Known variants shows the detector-scale warning and Scale to This Detector ([#101](https://github.com/mac4DSTEM/mac4DSTEM/issues/101)) ([4b78487](https://github.com/mac4DSTEM/mac4DSTEM/commit/4b78487ebd2d2381de7a100c5e2bfe19a9c4d13c)), closes [#100](https://github.com/mac4DSTEM/mac4DSTEM/issues/100)
* read a .mib's .hdr and an EMPAD pair under the App Sandbox ([#126](https://github.com/mac4DSTEM/mac4DSTEM/issues/126)) ([6347b09](https://github.com/mac4DSTEM/mac4DSTEM/commit/6347b09a4042e2fd67a5b159fa15fd4f412e0732))
* remember files the sandbox grants read-only (recent-file bookmark 256) ([#132](https://github.com/mac4DSTEM/mac4DSTEM/issues/132)) ([18eb06a](https://github.com/mac4DSTEM/mac4DSTEM/commit/18eb06a54ad16c4e79079c38681dddd0b4ae9015))
* the object table and Precipitates section say which elements the composition covers ([#112](https://github.com/mac4DSTEM/mac4DSTEM/issues/112)) ([ab34b5b](https://github.com/mac4DSTEM/mac4DSTEM/commit/ab34b5b9d888929add2a5d3bfeb5d2ac05a48cb6))
* the object table and Precipitates section say which elements the per-object composition covers ([ab34b5b](https://github.com/mac4DSTEM/mac4DSTEM/commit/ab34b5b9d888929add2a5d3bfeb5d2ac05a48cb6))
* the object table says "no scan scale" only when the scan has no scale ([#105](https://github.com/mac4DSTEM/mac4DSTEM/issues/105)) ([3cbcdb9](https://github.com/mac4DSTEM/mac4DSTEM/commit/3cbcdb9815e51e7e2aba9bfbb3f36a30c6995b6b)), closes [#104](https://github.com/mac4DSTEM/mac4DSTEM/issues/104)
* the object table says to show wt% or at% when the spectrum image is quantified without composition maps ([#102](https://github.com/mac4DSTEM/mac4DSTEM/issues/102)) ([354d585](https://github.com/mac4DSTEM/mac4DSTEM/commit/354d585974604bfa3ee51f3dc57719d3ef859445))
* the object table shows the composition and strain columns beside the phase ([#109](https://github.com/mac4DSTEM/mac4DSTEM/issues/109)) ([05448ae](https://github.com/mac4DSTEM/mac4DSTEM/commit/05448aee2e1794516190b4d686286b2461e85abe))
* the object table shows the composition and strain columns beside the phase, wide enough for their text ([05448ae](https://github.com/mac4DSTEM/mac4DSTEM/commit/05448aee2e1794516190b4d686286b2461e85abe))
* the synthetic probe kernel's radius can be typed in Bragg Disks ([#116](https://github.com/mac4DSTEM/mac4DSTEM/issues/116)) ([de6e5f7](https://github.com/mac4DSTEM/mac4DSTEM/commit/de6e5f7625eac36cb73fa289b2c57bbb0349c76a))
* the toolbar is busy while the EDS room fits and checks ([#135](https://github.com/mac4DSTEM/mac4DSTEM/issues/135)) ([67bda36](https://github.com/mac4DSTEM/mac4DSTEM/commit/67bda3629b9185ce552e27b191d752256ca9f742))

## [5.1.1](https://github.com/mac4DSTEM/mac4DSTEM/compare/v5.1.0...v5.1.1) (2026-11-02)


### Bug Fixes

* the app builds from a checkout in any folder ([#96](https://github.com/mac4DSTEM/mac4DSTEM/issues/96)) ([088120a](https://github.com/mac4DSTEM/mac4DSTEM/commit/088120af34bfdafb7b0b4d5e7b5a993c85cd6cdd))
* the app version comes from the release tag ([#97](https://github.com/mac4DSTEM/mac4DSTEM/issues/97)) ([d3a1cdb](https://github.com/mac4DSTEM/mac4DSTEM/commit/d3a1cdbc5517abaf18e8650299871198051bd71b))

## [5.1.0](https://github.com/mac4DSTEM/mac4DSTEM/compare/v5.0.1...v5.1.0) (2026-11-01)


### Features

* an HDF5 helper XPC service opens and describes files out of process (off by default) ([#56](https://github.com/mac4DSTEM/mac4DSTEM/issues/56)) ([6299988](https://github.com/mac4DSTEM/mac4DSTEM/commit/6299988a6efd5d8278dbae8f47e49452210fb9d4))
* parallax joins the replay record ([#46](https://github.com/mac4DSTEM/mac4DSTEM/issues/46)) ([feba068](https://github.com/mac4DSTEM/mac4DSTEM/commit/feba06821072f5eee2bc41b7e964a8ffe5c2d93a))
* results no longer carry an unvalidated badge ([#91](https://github.com/mac4DSTEM/mac4DSTEM/issues/91)) ([6f62761](https://github.com/mac4DSTEM/mac4DSTEM/commit/6f62761b4b8d000d6226435e312061641813b3dc))
* single-slice ptychography joins the replay record ([#42](https://github.com/mac4DSTEM/mac4DSTEM/issues/42)) ([2ecffa3](https://github.com/mac4DSTEM/mac4DSTEM/commit/2ecffa3da5ccd45f50874794d7eae540b8a48be9))
* the EDS room comes from MacEMUI ([#23](https://github.com/mac4DSTEM/mac4DSTEM/issues/23)) ([16bf151](https://github.com/mac4DSTEM/mac4DSTEM/commit/16bf1518c9b59930e33bf6805814b1dd6832d114))


### Bug Fixes

* a circular scan region is the py4DSTEM circle mask (R 5: 69 positions, was 97) ([#50](https://github.com/mac4DSTEM/mac4DSTEM/issues/50)) ([c26e44f](https://github.com/mac4DSTEM/mac4DSTEM/commit/c26e44fdb39a135f914329cd7c1584481d2e480b))
* a DM4 whose disk comes back reads again without reopening the dataset ([#34](https://github.com/mac4DSTEM/mac4DSTEM/issues/34)) ([8f1e315](https://github.com/mac4DSTEM/mac4DSTEM/commit/8f1e315ce6722e84bfdd61366b253263edb8bc8f))
* a partial parallax alignment replays to the bin it stopped at, not a level count ([#60](https://github.com/mac4DSTEM/mac4DSTEM/issues/60)) ([d18c882](https://github.com/mac4DSTEM/mac4DSTEM/commit/d18c88257880c912728b12f4c044557e3a9dcb16))
* a reopened session keeps the origin gate's window pull ([#79](https://github.com/mac4DSTEM/mac4DSTEM/issues/79)) ([70d593c](https://github.com/mac4DSTEM/mac4DSTEM/commit/70d593cf805fa593b0984f5ceb478e646d50580e))
* a room shows its own result again after a visit to a room with none ([#52](https://github.com/mac4DSTEM/mac4DSTEM/issues/52)) ([4db7385](https://github.com/mac4DSTEM/mac4DSTEM/commit/4db7385f3d213ced1a6535c26c3d32a5bba10e3c))
* a schema-5 session gives its stored Bragg disks back on the whole file ([#62](https://github.com/mac4DSTEM/mac4DSTEM/issues/62)) ([01d0133](https://github.com/mac4DSTEM/mac4DSTEM/commit/01d0133272c61692dda8f177c5abca16cd0b908a))
* a session sidecar names its source, and another file of the same stem does not adopt it ([#35](https://github.com/mac4DSTEM/mac4DSTEM/issues/35)) ([c40142c](https://github.com/mac4DSTEM/mac4DSTEM/commit/c40142c30a5a0954ac5c9e9d324b40694c132695))
* a session voltage above 1000 kV reopens as written ([#36](https://github.com/mac4DSTEM/mac4DSTEM/issues/36)) ([d1b7df9](https://github.com/mac4DSTEM/mac4DSTEM/commit/d1b7df95dab818fd5a5b4d772e01c6e613202a87))
* ACOM Euler angles are reported in the py4DSTEM frame ([#85](https://github.com/mac4DSTEM/mac4DSTEM/issues/85)) ([ebd69be](https://github.com/mac4DSTEM/mac4DSTEM/commit/ebd69be74e745d5839b80b8c9a8fafc874495773))
* build the ACOM plan to the detector reach, not a fixed 1.2 1/A ([#76](https://github.com/mac4DSTEM/mac4DSTEM/issues/76)) ([a346523](https://github.com/mac4DSTEM/mac4DSTEM/commit/a346523945dea11af5206646e027dee1c69eb44b))
* build the phase-mapping library to the detector reach, not a fixed 1.6 1/A ([#77](https://github.com/mac4DSTEM/mac4DSTEM/issues/77)) ([f60586a](https://github.com/mac4DSTEM/mac4DSTEM/commit/f60586a5578ea1d4755f94b92731a2c633446eb2))
* Clear Calibration is a lineage node; thinned or cropped exports carry the recipe ([#38](https://github.com/mac4DSTEM/mac4DSTEM/issues/38)) ([16c9ac1](https://github.com/mac4DSTEM/mac4DSTEM/commit/16c9ac1903ea5ec18c51ab3e8f8e11711d2d0b0d))
* disks restored from a schema-5 session survive the next save and reopen ([#68](https://github.com/mac4DSTEM/mac4DSTEM/issues/68)) ([a8d7f3d](https://github.com/mac4DSTEM/mac4DSTEM/commit/a8d7f3dea3dacccc8269fdd17cb9286be6edc2e8))
* harness runner reports every red harness; no stale kit objects after a pin change ([#29](https://github.com/mac4DSTEM/mac4DSTEM/issues/29)) ([5250e34](https://github.com/mac4DSTEM/mac4DSTEM/commit/5250e34ee14bb63f49c504968cf9e3898a1afd79))
* hold a Friedel origin run to 1 px, read a wide NaN core as a beam, move the bar during the fallback ([#80](https://github.com/mac4DSTEM/mac4DSTEM/issues/80)) ([b7123f5](https://github.com/mac4DSTEM/mac4DSTEM/commit/b7123f59c51cea408b890c351fa346eb13d1f034))
* Imaging shows its virtual image again after another room's map ([#54](https://github.com/mac4DSTEM/mac4DSTEM/issues/54)) ([bc2836f](https://github.com/mac4DSTEM/mac4DSTEM/commit/bc2836faae69e4ed4c1cf1353adb241c89b4d6c0))
* learned disks read current before the bundled model loads ([#67](https://github.com/mac4DSTEM/mac4DSTEM/issues/67)) ([ed2c99e](https://github.com/mac4DSTEM/mac4DSTEM/commit/ed2c99e8b4dfb28f478e5a3884f50dc331f6763a))
* lineage state — a Q edit keeps ACOM stale, restored maps get a verdict, Cancel stays with the promote run ([#40](https://github.com/mac4DSTEM/mac4DSTEM/issues/40)) ([093584f](https://github.com/mac4DSTEM/mac4DSTEM/commit/093584f941a83f08e09ec2a8076c778ed7173301))
* numbers in pane overlays, the status line and the inspector use the locale decimal mark ([#49](https://github.com/mac4DSTEM/mac4DSTEM/issues/49)) ([0e10b1a](https://github.com/mac4DSTEM/mac4DSTEM/commit/0e10b1a75e2db68fbbce731e08d3c2f8455c400a))
* phase mapping refuses stale Bragg disks, as strain and ACOM do ([#70](https://github.com/mac4DSTEM/mac4DSTEM/issues/70)) ([15c830a](https://github.com/mac4DSTEM/mac4DSTEM/commit/15c830aa743b1647e8f92a2f6158ea0187dea3ce))
* refuse a file ellipse with a non-positive semi-axis by name ([#82](https://github.com/mac4DSTEM/mac4DSTEM/issues/82)) ([1b31cec](https://github.com/mac4DSTEM/mac4DSTEM/commit/1b31cec5b503568959fdd6ccf58a94fa24256869))
* Spectroscopy is unavailable until the window holds a spectrum image ([#53](https://github.com/mac4DSTEM/mac4DSTEM/issues/53)) ([8d3fa83](https://github.com/mac4DSTEM/mac4DSTEM/commit/8d3fa83022ef498518e036f2bf9537b5cade402d))
* stored Bragg disks are not restored at a same-size crop they were not detected on ([#64](https://github.com/mac4DSTEM/mac4DSTEM/issues/64)) ([29f2a43](https://github.com/mac4DSTEM/mac4DSTEM/commit/29f2a439120ab15b26da7bfd495c6a2fc998ddc8))
* Streamed counts the bytes a binned load reads, not the bytes it keeps ([#51](https://github.com/mac4DSTEM/mac4DSTEM/issues/51)) ([ffb0e1e](https://github.com/mac4DSTEM/mac4DSTEM/commit/ffb0e1ee17f244e2a588254028009d04b7424a5e))
* the calibrated-cube export keeps the origin gate fields, so a refused origin reopens refused ([#84](https://github.com/mac4DSTEM/mac4DSTEM/issues/84)) ([7e4a656](https://github.com/mac4DSTEM/mac4DSTEM/commit/7e4a656e7b578bdfe07e2a09f34f467feb7ac7fe))
* the origin gate refuses a centre-of-mass origin under a beam stop ([#78](https://github.com/mac4DSTEM/mac4DSTEM/issues/78)) ([b4caa37](https://github.com/mac4DSTEM/mac4DSTEM/commit/b4caa37e37499ceda5d1045a5b7d9ab5a9ddde00))
* the origin gate refuses a fit biased by background in its window ([#75](https://github.com/mac4DSTEM/mac4DSTEM/issues/75)) ([0ff9139](https://github.com/mac4DSTEM/mac4DSTEM/commit/0ff9139af2b9623f1446f31a6a2aee4cda9e613b))
* the ptychography pane is titled for ptychography before a run, not Parallax aligned BF ([#63](https://github.com/mac4DSTEM/mac4DSTEM/issues/63)) ([66e8f78](https://github.com/mac4DSTEM/mac4DSTEM/commit/66e8f78843b1e5b541a36be47aa56a8a916e5097))
* **tools:** scientific harnesses build kits at the app pins and find SessionSidecarFormat ([#94](https://github.com/mac4DSTEM/mac4DSTEM/issues/94)) ([ed83f65](https://github.com/mac4DSTEM/mac4DSTEM/commit/ed83f658d6be7aabebd0bf03e0bab6e3be577479))
* UI journeys open a file with --open, and the stale glyph keeps its own identifier ([#57](https://github.com/mac4DSTEM/mac4DSTEM/issues/57)) ([11f411d](https://github.com/mac4DSTEM/mac4DSTEM/commit/11f411ddc8361127fe0d45f08c4db21bf69be080))

## v5.0.1 — 2026-10-23

v5.0.0 as described below, notarized: the two Quick Look extensions now run with the hardened runtime, which Apple's notary service
requires (v5.0.0 was tagged but never released; its build was refused). Nothing else changes.

## v5.0.0 — 2026-10-23

**Requires macOS 27 on Apple Silicon**, as v4.5.0. A major release: mac4DSTEM now runs on the six macEM kits at exact released tags
(CuboKit 0.9.0, DiffractoKit 0.10.0, SpectroKit 0.12.0, FormatoKit 0.11.0, ImagoKit 0.8.0, MacEMUI 0.3.0) and gains an **EDS room**,
the same room macTEM 1.0 ships, joined to the 4D scan.

- **The EDS room** (Spectroscopy › EDS) replaces the Spectroscopy room built during v5 development. It is macTEM 1.0's room: maps over
  the spectrum, Auto ID with its reasons in the results footer, the results table with net counts and at% and wt% each ± σ, pins
  (kept regions) with their own CSV, line profiles, composition maps (Cliff-Lorimer, zeta, cross section), and Export (Results CSV,
  Method JSON, Spectrum CSV and MSA, Regions CSV, Maps). mac4DSTEM adds what the 4D scan brings: with a cube and a stated
  registration (a GMS joint 4D + EDS file) the scan's phases, diffraction groups and not-indexed pixels are regions in a Source row;
  Composition by Class fits every phase pool; the precipitate objects take their composition from the room's maps; each Quantify is
  a step in the session's lineage and a row in Results. Auto ID refines the energy axis before it proposes, as macTEM does.
- **What changes for you.** The room's controls sit where macTEM's do (the control placement standard). The at%/wt% unit menu is
  gone (both columns show); the Profile and Table tabs are now the profile inset and the pins table; pins are not limited to three.
  Steps recorded by earlier v5 development builds still read in Results.

### Added

- **Precipitate objects** on ImagoKit: the object table and CSV carry axis major length, perimeter, equivalent diameter
  and solidity, and a Composition column (each element's mean at% and wt% under the object) and a Strain column (mean
  rr, cc, rc and rotation, with their spread). "Objects on panes" draws each object as an ellipse glyph over the scan
  panes and the EDS map tiles; hovering names the object.
- **Number density N_V** per phase in /µm³ with its σ, from the edge-corrected areal density and a typed thickness
  (its source can be read from macTEM's EELS method JSON). `validation: none`.
- **Variant map and per-variant counts**: count the variants of a phase in an orientation relationship to the matrix
  (β″ in Al by default; θ′ in Al and T1 in Al as presets), with the plates grouped by their plate normal in the legend,
  the object table, the CSV and the glyph colours.
- **ACOM**: a "Mirrored match" map and a `mirrored` quality plane on every ACOM product, and an opt-in "Refine in-plane
  angle" switch.
- **Quick Look** for 4D-STEM HDF5 files: Finder thumbnails and the spacebar preview of `.h5` and `.hdf5` files.
- **Opening by content**: a file goes where its content says, not its extension. An `.msa` spectrum or a Velox file of
  single EDS spectra opens in the EDS room as a one-pixel spectrum image; a TIFF, an MRC or an unrecognised file is
  refused with a sentence naming it.

### Changed

- The window shell (image view, zoom and pan, number fields, scale bar, colorbar, histogram, inspector, toolbar,
  sidebar) is the MacEMUI package macTEM uses, so the two apps look and behave alike.
- Numbers follow the Mac's locale on screen everywhere (colorbar ranges, histogram readouts, the inspector and the
  status line), as the scale bars already did; recorded values in sidecars and exports stay locale-free.
- Selected-area diffraction runs on CuboKit's Metal path (relative 1e-5 of the old kernel; the same pane and the same
  numbers to display precision).
- The status bar keeps its message longer than its other columns when the window is narrow; Imaging's region shapes
  have word labels (Point, Rectangle, Circle) and the section is titled "Region to diffraction".

### Fixed

- Known-crystal Q calibration no longer assumes the first visible ring is the crystal's first shell: on Al [001] the
  first ring is {200}, and the scale came out 13 % low. The first three rings now decide which shell the first is.
- Re-calibrate Origin no longer overwrites a file's probe radius. The stored probe radius is measured on the mean
  pattern, as py4DSTEM's `get_probe_size` does, and only when no file, session or typed value states one.

### Migration

Where a kit's arithmetic replaced the app's own, some numbers can move at rounding level or by a stated amount:

- Embedding PCA components take the kit's sign (largest entry positive), so a saved embedding's maps and colours can
  flip against earlier runs.
- Parallax alignment moved from Float to Double correlation: group shifts at the finest levels can move by up to 0.17 px
  on noisy, nearly aligned stacks (closer to planted truth: 0.038 px against 0.053 px).
- iDPC, Friedel origins and the beamstop mask are computed in Double instead of Float32 (rounding-level differences).
- A CIF that names its group by Hermann-Mauguin symbol alone and lists an incomplete operation set is refused.
- The hot-pixel filter and the beamstop mask refuse a non-finite pattern with a sentence where they used to compute
  with it.

## v4.5.0 — 2026-10-05

**Requires macOS 27 on Apple Silicon**, as v4.0.0. Cut 2026-10-02 as 4.1.0 and never published; released as v4.5.0 as it stands (owner, 2026-10-05). This release finishes and removes more than it adds: the workspaces follow the data, the loose ends of v4.0.0 are closed, and several numbers moved (see "Science changes"). Every item passed the unit, core and inventory gates; "unverified on screen" means exactly that. Anything labelled unvalidated has not passed on a dataset with truth.

### Workspaces and data

- **Workspaces follow the data:** Prepare · Imaging · Bragg Disks · Crystal Maps · Reconstruction · Results.
- **Preprocess Raw Data… (File menu).** One sheet for a raw file or the open view: scan stride, detector crop and a port of py4DSTEM's hot-pixel filter, matched against py4DSTEM's own chain on one test cube. It refuses to write over the source, a link to it, or its sidecar.
- **Keep in memory** switch in the load configurator. The phase-contrast memory budget is the larger of 1 GiB and half the RAM minus the resident cube.
- **Results › Export Data…** writes the scalar product as an EMD RealSlice `.h5`.
- **Detected Bragg disks are restored** from the session sidecar. **Allow Access…** grants a sidecar the sandbox refused.
- **Lineage:** products name the run that made them, go stale when off the active path, and **Rewind to Here** restores a run's settings and marks later results stale. A calibration change marks strain, ACOM, phase and DPC results stale.
- DM4 files are memory-mapped on every local volume.

### Bragg disks

- **On-device training (MPSGraph).** Train a disk detector in the app; **Import Labels…** and **Export Labels…** (a Save panel). The Train Model… flow is unverified on screen.
- **The learned detector is back on the Neural Engine.** On a Mac without one it refuses rather than run elsewhere.
- Manual detector-ellipse field (a, b, θ). Ring-probe hint "Use N px". Origin-trim wash in Prepare.

### Crystal maps

- **ACOM mirror pass** (py4DSTEM's inversion symmetry) with a Mirrored Yes/No readout and a note saying the in-plane angle is relative to the matched template.
- **Phase mapping** (unvalidated): claimed-disks overlay, Al-Mg-Si preset, per-phase excitation slab, one structure at two zone axes, a known-variants evidence guard and precipitate objects.
- Add Phase marks an already-added CIF "(another zone axis)".

### Reconstruction

- Single-slice ptychography probe takes defocus, C12a/b and the parallax aberration fit, recorded in provenance and restored on replay. The ptychography harness is scored against a known object.

### Science changes (numbers can move)

- **Default disk-detection floor 0.5 % → 0.15 %**, a documented deviation from py4DSTEM.
- **R–Q rotation is shown and written in py4DSTEM's convention**. Exports made before 2026-09-28 say the sign is unrecorded.
- **Areal precipitate density is edge-corrected** (Miles–Lantuéjoul). The map is unvalidated.
- Parallax: the bin schedule repeats the finest bin; the aligned-BF vignette is fixed; the stack mean is summed in Double. Ptychography re-centres on the fitted origin, clamps |O| ≤ 1 by default, and loses its difference map and "Take higher-order terms".
- Strain: a circle ROI is centred; empty positions are out of the median; non-finite pixels are filled; central-beam-only positions no longer enter the strain basis.
- Learned detector above 256 px: seam margins and one dose scale. Odd-N DFT upsampling wrap fixed. Bin-2 aperture default.
- Virtual detector presets: BF 0…r and ADF 3r–6r from the measured beam.
- CIF import refuses a short symmetry list and a multi-structure file.
- Number entry: a period is no longer a thousands separator in comma locales.

### Fixes

- A launch crash at a 915-pt window and an abort when opening the then AI Analysis room. Disk-detection GPU memory is flat per tile. A bf16 pooling crash on M5 and a training step-loop leak.
- A map that finishes after a room switch keeps its own room's label (see "Results in the right place" below; other room-switch gaps are under Known limitations).
- The hexagonal IPF key names its corners the right way round (labels only; the v4.0.0 known issue). A radius-only aperture drag keeps the fitted origin. Single-slice ptychography exports carry the object sampling, not the scan pixel size. The ACOM plan is rebuilt after a CIF re-import or a voltage edit.
- Graphene real-space preview no longer black; parallax and ptychography colour maps.
- The strain line reads "Components along detector x/y — R–Q rotation not calibrated".
- Three code-review rounds: replay provenance, Q unit guard, label-import checks, two-window and candidate data safety, sidecar attribute guard, cancel token, reopen.
- Wording and accessibility-label polish across the rooms.

### Found by the pre-release review (2026-10-02)

A whole-app review before this release (six independent reviewers, each finding checked by a second model)
found these, all fixed with a test that fails without the fix:

- **Your data.** The dataset itself could be chosen as the destination of a first session save, Change Session
  Sidecar… or Export Bundle and be replaced; it is now refused. A session file that HDF5 could not open (for example
  held open by HDFView) was replaced by an empty one; it is now an error. Hand-clicked labels that were not restored
  on reopen are kept through the next save. Opening another dataset while a session save runs is refused. A dataset
  already open in another window is not opened twice (owner's choice), and a save that would relabel results computed
  on another view is refused (owner's choice). The refusal at macOS's Replace prompt is unverified on screen.
- **Results in the right place.** A Bragg vector map, diffraction-groups or phase map that finished after a room switch
  was labelled and saved with that room's frame and units; a probe kernel built for one dataset could land on the next
  and crash. A saved map whose shape does not fit the opened view is no longer restored onto it.
- **Memory.** A binned view read up to bin² more than its memory budget (16× at bin 4) in every streaming pass, the virtual image and parallax preprocessing included. On binned views the mean
  pattern can differ from 4.0 in its last float32 bits (up to ~1e-6 relative, one cube measured); the max pattern and
  every unbinned view are bit-identical. The phase-contrast budget now counts stages already held.
- **Science display.** The ptychography seed line printed the R–Q rotation in the opposite sign to Prepare; both now use
  py4DSTEM's sign (measured against py4DSTEM). An exported PNG of an unvalidated product says UNVALIDATED on its face;
  DPC exports name their frame.
- **First run.** ⌘R did nothing in some rooms without saying why; Add Phase could add the wrong phase after a refused
  CIF; an offline Materials Project fetch printed a raw error dump; the error alert's "Open Another…" (which replaced the
  open dataset) is gone; Settings' unused "Log verbosity" is gone.
- **Quit.** Quitting while a file read was in progress could crash at quit; quit now waits for the read in flight. Malformed values in a session file are refused by name instead of overrunning memory.
- **Repository.** SECURITY.md now states the one network request (Materials Project, started by you); CI says what it runs.

### Polish before release (2026-10-04)

Rough edges left after the review, each fixed with a test that fails without it and checked by a second model:

- The status strip shows the app's memory (Activity Monitor's Memory column), not the pages of a memory-mapped cube
  (it read 23.1 GB for a 15.8 GiB cube). Open Dataset… and Preprocess Raw Data… work with no dataset window open — they
  open one. The fit overlay's key stays in the diffraction pane's corner when you zoom; the annulus' inner handle no longer
  touches the centre handle at inner radius 0.
- Removing a saved result no longer clears an unsaved image on screen, or a different saved result you are viewing. A session
  file macOS will not let the app read is explained by what to do (Allow Access…), not by an HDF5 error; the raw error is in the Log.
- Preprocess Raw Data… writes the accelerating voltage (the session's, or the raw file's own) into the exported file, so a
  reopened export no longer reads "Not set" and DPC, parallax and ACOM run on it.
- Opening a dataset shows its virtual image whatever task was last used (it ran that task, e.g. a whole-scan DPC). Go to <room>
  and the shortcuts show that room's own result; Diffraction groups shows its map again when you return to it.
- A number field no longer rounds its value when you merely click into it or leave the room: a Defocus seeded by Use Parallax
  Fit kept only 0.1 Å, and leaving Orientation after dragging the exploratory scale discarded the ACOM map. Preprocess's Write
  uses the threshold you just typed (a mouse click on Write wrote the previous one).
- A DM4 cube whose disk is disconnected (an SSD pulled while the cube streams) no longer crashes the app on the next read: it says
  "<file> is no longer reachable: its disk was disconnected. Reconnect it and reopen." and keeps refusing until reopened.
- The SCAN navigator sits in the diffraction pane's corner, beside the pattern it drives, instead of over the Bragg vector map or
  a reconstruction, and keeps to a 118-pt box on non-square scans (a 17 × 77 scan drew it 534 pt tall over the pattern).
- Dataset › Ignore Session Sidecar… (and the inspector's Reopen Without This Session) asks first and says what is lost. The sidebar's
  session warnings show their whole headline and put the way out first, with the full explanation on hover.
- The bottom Lineage/Output area keeps at least 140 pt when open (about three rows), on drag and on reopen; a drag below 70 pt
  closes it. Imaging › Virtual detector no longer offers Compute Image (the image updates as you drag; Group Patterns keeps its
  button, ⌘R follows). The promote caption no longer claims the Mac is kept awake (that is a setting, off by default).

### Removed

- The Settings engine picker, the unwired image-segmentation path, the ptychography difference map and the higher-order toggle.

### Known limitations

- **Phase mapping and everything derived from it are unvalidated.** The first scored run failed one metric (θ′ edge-on speckle 7, bar 5); the quantity ships, not a verdict.
- Known-crystal Q reads the (200) ring as (111) on an Al [001] majority, 12.5–13.5 % low; the shell ratio is shown beside it.
- ACOM's in-plane map mixes the mirrored +π convention; the export has no per-pixel flag.
- A crash right after Compute Strain was seen once (a layout loop inside the toolbar) and not reproduced in 12,000 stress cycles; the cause is not established.
- `scan.dm4` and `scan.h5` in one folder share one session file (named from the stem), so opening one can adopt the other's calibration (owner's decision for this release).
- Unverified on screen: Train Model…. Room switches still have gaps: Imaging can keep showing another room's map (Go to Imaging can show the Bragg vector map), Strain or Orientation can read "No Result Yet" while their result is held, Imaging reads "No Result Yet" after another room cleared its image until an aperture edit, and the ptychography pane can be titled "Parallax aligned BF" before a run (seen 2026-10-04; deferred).
- **Velox `.emd` files are not supported** (EDX is v5.0): the reader opens a Velox file as a meaningless one-row cube built from its HAADF image stack (reproduced at the reader on 9 of 10 public Velox test files, 2026-10-05, not driven in the app; a single-spectrum file is refused).
- After a save that relabels a view, a reopen can restore stored Bragg disks from the earlier view at the new view's positions (same shape, other offset).
- A 2H-WS₂-type reference shell on a [0001] zone can pick an invisible (0002) ring, a predicted 2.26× Q mis-scale with no warning.
- Small: the ptychography seed line cuts at "defo…" (hover shows it); the ACOM Q read-out uses a decimal point beside comma fields; shrinking the window to its floor can collapse the sidebar for good.
- On a beam whose 3r reaches the detector edge (e.g. a ptychography cube) the ADF preset falls back to detector fractions without saying so.
- Export Data… dimensions read as pixels in py4DSTEM; the true sampling is in the file's attributes.
- Annulus with inner radius 0 excludes the centre pixel; py4DSTEM's convention is unchecked.
- Quitting waits for a file read in flight: seconds from an internal SSD, longer from a slow external drive.
- A disk disconnected at the very instant a DM4 read is in flight can still crash the app.
- Macs without a Neural Engine cannot run the learned detector. The Neural Engine return was measured on one Mac (M5 Pro, macOS 27.0.1).
- A Q edit still deletes the ACOM map instead of marking it stale, and Clear Calibration records no calibration node.
- Preprocess deviations from py4DSTEM: the bin sum order is not bit-identical with numpy's float32, and the hot-pixel filter's mean is Double where numpy's is float32.

## v4.0.0 — 2026-09-23

**Requires macOS 27 on Apple Silicon.** The major version marks the system
requirement: v3.0.0 (macOS 14+) stays downloadable for older systems. This
release carries the v3.1 calibration foundation (on `main` since 2026-09-17)
and a rebuilt interface. Every item passed the unit, core and inventory
gates; "unverified on screen" means exactly that.

- **The interface, rebuilt on Apple's own guidance (2026-09-22 night).** A
  flat inspector — each section's title is its disclosure, labels on the
  left, controls and values at the edge, one button width, status colour on
  symbols only; the room's one prominent action is its toolbar verb. Image
  contrast (histogram, gamma, log) lives in each image's own popover;
  "Computed this session" in the Info tab; Bragg disks' probe kernel is one
  source picker and one Build button. The toolbar keeps the run verb and
  dataset menu as the window narrows; the window has a derived minimum
  (915 pt) so no pane is ever covered by the inspector. Driven and accepted
  by the owner on a real cube.

- **Known-variants phase classification (2026-09-21, experimental, unvalidated).** The rule from
  Thronsen et al.'s vector analysis — score every surviving vector against each phase's known
  variants, no floors — ships beside the search rule, off by default. Measuring it exposed that
  the T1 reference dropped its weak {014}/{214} reflections under the 5 % intensity floor; at
  floor 0 it scores 2.64 % on the published truth (search 3.77 %, was 4.21 %). Phase mapping
  gained a Classifier picker (Search / Known variants), and every map now feeds the class-map →
  objects bridge: object count, median length and areal density per precipitate phase in Results,
  density only when the scan is calibrated. Probe flags `--rule`, `--min-intensity`, `--dump-entry`,
  `--residual-detail`, `--survivor-detail`, `--slab`.

- **Materials Project importer (2026-09-21).** The default phase source: an API key entered once
  in Settings (Keychain), then any material by mp-id. `MaterialsProjectImport` decodes a
  `materials/summary` document, standardises a centred primitive cell to the conventional cell
  (F/I/C/A/B/R; refuses what its metric, volume and site guards cannot verify), classifies the
  family with the CIF importer's own function, and refuses a material whose formula matches but
  whose space group does not (mp-1185307 vs T1 is a test). Provenance keeps the mp-id, fetch
  date and cell note; `spaceGroupNumber` is also read from CIFs. Pickers now offer only
  "Materials Project…" and "Import CIF…"; presets stay resolvable for replay. The Keychain is read
  only when a view shows the key state, never when a window or a test builds `AppState` (the owner
  saw the access prompt storm from a test run, 2026-09-21, fixed). Unverified on screen.
- **Origin validity mask.** The robust origin fit now keeps the positions it
  excluded (`OriginMaps.originValidity`), and Prepare shows "N of M
  positions". No fitted number moved. The spatial overlay is still owed.
- **Beamstop-tolerant origin.** `get_origin_friedel` and `get_beamstop_mask`
  ported (parity ~1e-6 px; mask pixel-identical to scipy on the Au_ref cube),
  behind a Prepare "Origin method" picker — additive, the default is unchanged.
  Unverified on screen.
- **Vacuum probe from a separate scan.** MapSettings "Vacuum Scan…" imports a
  vacuum cube and builds the probe kernel from its mean pattern; refuses a
  detector mismatch. Unverified on screen.
- **Speed.** Friedel full-scan and the R–Q rotation solve run across cores;
  both proven bit-identical to the serial code.
- **Repository.** One branch, `main`; a pre-push hook that builds the app
  target; a size guard on tracked files; `SECURITY.md`.
- **AppState split, step one.** Calibration and phase-contrast orchestration
  moved verbatim into their own files (AppState.swift 5476 → 4699 lines);
  no logic changed, 17 members widened from `private` for the move.
- **AppState seams 1–4.** Phase contrast, ACOM, disk detection and DPC state
  moved to feature owners; their cross-owner orchestration moved to focused
  extensions. AppState.swift 4699 → 3676; All four were later owner-driven with seam 5.
- **AppState seam 5: `ResultPresentation`.** Shared product/display state moved to one owner and cross-owner orchestration to `AppState+ResultPresentation.swift`; AppState.swift 3676 → 3240. Seven tests pin version bumps; unit 727/0/2 and rotation/strain-frame parity passed; the owner drove `sim_Au` normally.
- **AppState seam 6: `DatasetSession`.** Reader/array, datasets, preview, loading state and stale-publish epoch moved to one owner and lifecycle orchestration to `AppState+DatasetSession.swift`; AppState.swift 3240 → 3054. Five tests pin ownership/epoch; unit 732/0/2 passed; the owner drove open → switch dataset → reopen ignoring sidecar normally.
- **AppState seam 7: the load pipeline, and the seams plan is complete.** Configured-open split into `AppState+Open.swift`/`+Promote.swift`/`+Replay.swift`; the pending-load owner is `Session/PromotionRun`. AppState.swift 3054 → 1474 — no longer the repo's largest file. Caught and fixed a regression before commit: the moved `commitPendingLoad` cleared its owner before finishing the refusal guard, so a beam-excluding crop silently dropped the configurator's pending load; a new test (`PromotionCommitTests`) pins the correct behaviour. Unit 741/0/2=743 passed. All seven AppState seams are now landed; not yet driven on screen.

### Known limitations

- **Phase mapping and the known-variants rule are unvalidated** and badged so
  in the app until they pass on a dataset with truth.
- **Unverified on screen:** the Friedel origin method, the vacuum-scan probe,
  the Materials Project importer's first live fetch, light mode on a real cube.
- **Deferred to the next cut (owner, 2026-09-22):** the remaining
  release-readiness checks.
- At the 915-pt minimum window width a long file name can push the toolbar's
  centre display out, and the toolbar's buttons then shift left.

## v3.0.0 — 2026-09-11

The first release with a machine-learned feature, and the first major version
since the SwiftUI rebuild. Everything below shipped through the repo's gates;
what is **not** verified is said so in "Known limitations" at the end of this
section rather than left for a user to discover.

### Learned disk detection on the Neural Engine — the first ML feature

- **Bragg disks can now be found by a trained model instead of template
  matching.** Disk detection gains a `Detector` picker (Classical / learned);
  the learned path runs as Core ML on the Apple Neural Engine. The model is a
  256-px detector, default confidence 0.7 (owner's decisions, 2026-09-08).
- **It earns its place on a frozen, hand-labelled test set**, never used for
  selection. **At the shipped default confidence of 0.7**, recall / precision is
  **0.768 / 0.712** against the classical detector's **0.487 / 0.485** on the
  same set. Raising the threshold to 0.9 trades recall for precision —
  **0.667 / 0.840** — and the whole sweep is in the evidence. Speed on the same
  cube is **1.44–1.64x** the classical path. Pre-registered before it was built.
- **No third-party model weights are distributed.** The model spec ships in the
  repository and its asset tree is hashed by the `unit` gate
  (`LearnedDiskDetectorTests.testCommittedAssetHashMatchesItsRecordAndTheFixture`),
  so a clone reproduces the shipped model exactly.
- **The app ships the GNU GPL v3 text and `NOTICE` inside the bundle**, beside
  the HDF5 and libaec licences that were already there. Until now the README
  inside the app pointed at two files the download did not contain.

### Fixes and robustness

- **mac4DSTEM now appears in Finder's "Open With" for h5 / hdf5 / emd / dm4 /
  dm3 / mib**, ranked `Alternate` so it never takes a format away from whatever
  already owns it. **Double-clicking a dataset launches the app but does not yet
  load the file** — the document types are declared, the URL handler that would
  receive them is not written. Open from the app instead. Listed again under
  Known limitations, because a declaration without a handler is exactly the kind
  of half-feature a user discovers the hard way.
- **The first session sidecar is no longer named `.mac4dstem.h5.h5`.** The save
  panel appends the extension it requires, and it was being handed a name that
  already had one.
- **A disk-detection warning is no longer below the fold.** When the median
  pattern keeps at most one peak — the direct beam only, which is what a
  too-strict relative threshold looks like — the warning explaining it now
  renders above the peak counts instead of after them.
- **The Info tab no longer describes a button that is not on it**: the
  "Reloads the whole cube" cost sentence moved to the Reopen at Full Extent
  button in Settings, and `Size (f32)` now reads `Size as float32`.
- **The real-data acceptance goldens are re-pinned, and a fifth cube joins
  them.** `run-tests.sh all` had been red since 2026-09-08 on
  `downsample_Si_SiGe_exp` candidate counts. Gate D established the cause:
  the 2026-09-05 correction of the probe estimator's threshold-slope median to
  `np.median`'s even-count rule moved the measured radius on two cubes, and the
  goldens — reachable only from `all`, which had not run in three days — were
  stale. **No behaviour changed**; the app already matched py4DSTEM. The
  even-count rule is now pinned by a unit test rather than by one harness in
  one gate, and `calibrationData_bullseyeProbe.h5` is pinned in
  `expected.json`, having drifted invisibly because nothing compared it.
- **Labels that could misstate a number, from the 2026-09-04 UI review.** The
  inspector's pattern statistics say "Mean pattern", "Max pattern" or
  "ROI-sum pattern" when that is what is on screen; the A/B/A−B comparison
  panels carry a colorbar with range, units and a zero mark; the cursor
  readout prints four significant digits instead of a raw float; a strain or
  orientation map computed from Bragg disks whose settings have since
  changed is flagged in the sidebar and the inspector with the same words as
  the result pane; the scale bar never prints a unitless sampling as "px";
  and without a probe kernel detected peaks are marked with a cross rather
  than circled at an invented radius.
- **Pane headers compress instead of clipping**, with an overflow menu for
  the controls that no longer fit, and the diffraction/real-space divider
  keeps its position across loads, trips to Results and reopening.
- **3.0.0 ships as Apple Silicon only, which is what the app has always said it
  requires.** v2.5.1's executable was a universal binary — `lipo -archs` reports
  `x86_64 arm64` — while the three HDF5 libraries inside it are arm64-only and
  are loaded at runtime rather than linked. On an Intel Mac running macOS 14 or
  later that build launches, and DM4, MIB and EMPAD data still load, but every
  `.h5`/`.emd` open and every EMD export fails with "Could not load the bundled
  HDF5 library". **That behaviour is predicted, not observed: no mac4DSTEM build
  has ever been run on Intel hardware.** The cause was simply that the v2.5.1
  project file pinned no architecture at all, so Release fell through to
  `ARCHS_STANDARD`. 3.0.0's executable, all three embedded libraries and its
  dSYM are `arm64` alone, measured with `lipo` on the archive's own product —
  and the packaging gate now builds the way the release builds and measures the
  result, instead of trusting a build setting that was already saying `arm64`
  while the archive compiled Intel.
- **`NOTICE` gains a machine-learned-models section**: no third-party model
  weights are distributed; the AGPL `yolov8n.mlpackage` briefly in the Xcode
  project was never in a shipped build and left the tree on 2026-09-07.

### Science — measured numbers that moved

- **A flat measured kernel, and the file's own probe as a kernel source.**
  py4DSTEM's `Probe.get_kernel` recommends the FLAT mode — the probe
  normalised and shifted, nothing subtracted — "for bullseye or other
  structured probes"; the app's measured kernel could only subtract the
  sine² trench, which at the estimator's under-read radius (7.4 px for a
  ring that ends at ~10–12) leaves the beam never the brightest correlation
  peak on the bullseye probe — flat needs no radius. Map ▸ Bragg disks gains
  a measured-kernel mode (flat by default / sigmoid trench) and **Use File's
  Probe**, which reads py4DSTEM's probe from the file on the cube's detector
  grid in both layouts: legacy v0.12 `probe_template` (Qx, Qy, N) and the
  modern `Probe` node (2, Qx, Qy), slice 0 either way. On
  `calibrationData_bullseyeProbe` the app's flat file-probe kernel
  reproduces py4DSTEM's flat route peak for peak — 878 of 878 within
  0.0013 px and 164 of 164 exactly at two thresholds, both sides pinned to
  the template's centre (125, 125), poly subpixel, 90 positions — and the
  kernel built at the app's own probe centre matches to 3e-6. Provenance
  records `kernel_mode` and `kernel_probe_path`; a file-probe kernel refuses
  to replay rather than substitute (the recipe names the path; rebuilding it
  is owed). Unverified on screen. The probe-size estimator still reads a
  ring-shaped probe small — open item.
- **The one-peak-per-pattern warning names the threshold.** When full-scan
  detection keeps at most one peak in the median pattern, the Bragg panel
  used to say "spacing or thresholds may be too restrictive". It now names
  Min relative intensity with its value, says that with Relative to peak 0
  the reference is the brightest peak — the central beam when it is in the
  pattern — and offers the two remedies. WS₂ is the case: its disks are
  ~0.2 % of the beam and the shipped 0.5 % rejects every one. Unverified on
  screen. The default itself is unchanged: measured on six training cubes,
  moving the reference to the brightest disk floods noise (WS₂ 1 → 45 peaks
  per position where ~13 are disks; sim_Au and MgO saturate the 70-peak cap),
  so the remedy stays a lower threshold per dataset.
- **The diffraction origin is measured where the beam is.** The per-pattern
  centre of mass took one pass in a window of 1.2 × the probe radius around a
  coarse block centre; on a small beam the window could not reach it and
  every position read 0.25 px toward the block (WS₂: 63.99 for a beam at
  63.74, which every radius, Q scale and strain number then carried). The
  window now recentres on its own estimate and is never smaller than the
  probe radius plus 1.5 px, so the beam's soft edge is inside it (Gate D
  and Gate B). How far an origin moves
  depends on where the beam sat in the coarse block grid, not on the disk
  size: across ten training cubes the mean origin shifts between 0.001 px
  and 0.77 px, single patterns by up to 1.3 px, and the new values track an
  independent wide-window reference within 0.02 px on every clean cube.
  Translating a pattern now moves the measured origin by exactly the
  translation (it was off by up to 0.65 px).
- **A legacy py4DSTEM v0.12 `realslices` stack is refused as a datacube.**
  The string-label rule applied only to `diffractionslices`, so a strain
  stack stored (R, R, 4) with label strings in `dim3` opened as a cube with a
  four-pixel detector. The check pinning this had been committed red on
  2026-09-05 and no gate ran after it; the `peak-overlay-test` harness had
  also stopped compiling the same day. Both fixed, the gate rerun in full.
- **Q calibration from a known crystal averages the innermost shell's
  equivalents instead of taking the smallest.** The smallest radius was the
  same spoke almost everywhere — a small origin offset makes one side of the
  ring read short — so the pixel size came out 2.1 % high on the WS₂ training
  set; the cluster mean cancels the offset for a symmetric set and agrees
  with the file's second shell to 0.001 px (Gate D and B). The estimate reports how many peaks it
  averaged. Known limit: on a single crystal whose Friedel pairs differ in
  radius the band can truncate the cluster (recorded).
- **A recipe cannot replay against the wrong CIF.** Imported phase models are
  identified by their file stem, so two different CIFs named alike shared an
  id and a saved recipe resolved either. The ACOM step now records a content
  fingerprint of the cell, symmetry and atomic basis, and replay refuses by
  name when the session's same-named import differs; older recipes without
  the key still resolve as before.
- **Origin calibration refuses instead of inventing a probe.** A mean pattern
  with no intensity above zero used to yield a 1 px probe at the detector's
  geometric centre, stored with "measured" provenance, and the calibration
  carried on against it. `probeSize` now reports nothing to measure, both
  calibration entry points refuse with a sentence, and a NaN or infinite pixel
  is one dead pixel rather than a poisoned maximum or a NaN centre (py4DSTEM's
  `np.max` would void the measurement; inline DEVIATION). The threshold-slope
  median now matches `np.median` for an even count — the port took the upper
  middle value alone, a Gate B finding; the probe radius can move by a
  fraction of a pixel on some patterns.
- **ACOM bundles carry the origin they were computed against.** The origin
  reference, fit residual and excluded fraction are snapshotted when the map
  is computed, as the strain bundle already did, instead of being omitted.
- **Selected-area diffraction's tile masks are pinned** by a ground-truth
  case whose region excludes whole scan rows; the mutation that survived every
  harness on 2026-08-27 now fails it.
- **Gatan STEM-SI DM4 files open with their axes in the calibrated roles.**
  Empty DM tag labels are resolved by physical sibling position (ncempy's
  rule), so the included `Si-SiGe.dm4` is discovered at all. Its calibration
  units name the leading pair real space and the trailing pair diffraction
  space, and the reader now uses that, so the file loads as a 77 × 17 scan of
  448 × 480 patterns with 2 nm and 0.062 nm⁻¹ pixels; before, the previews
  showed diffraction spots under "Scan" and the scan under "Diffraction", and
  py4DSTEM's reader loads the same file swapped, with pixel units (inline
  `DEVIATION`). **Whether the pattern's x and y are the right way round for
  this layout is not yet established** — the tags' x-first convention says
  448 wide, the reader currently says 480 wide — and awaits a check against GMS. A full-cube read
  of that file went from 19 s to under a second (a blocked transpose replaced
  the pattern-at-a-time gather). A DM4 whose four axis units cannot name one
  real and one reciprocal pair opens in the legacy layout with NO pixel
  sizes and a logged reason, instead of being refused. Ordinary
  detector-fastest DM4 files report their scan-crop pushdown again.
- **Manual Q and R pixel scales stay editable.** The field no longer vanishes
  when its row turns green: R is always editable, and Q is editable for every
  provenance except a value measured in the app from a known crystal, with
  the hover text saying which value an entry replaces. Both Prepare and the
  export sheet share the rule (`PrepareSettings.shouldShowManualScaleEditor`).
- **Discovery no longer takes any rank-3 array for a datacube.** py4DSTEM
  stacks (a strain map, a probe stack, any `_labels_` array) and this app's
  saved RGBA maps are refused by their own labels wherever they sit, and a
  genuine 4D cube anywhere in a file now outranks a rank-3 array anywhere —
  before, a shallow rank-3 sibling could be returned AS the data, and the
  pinned real files escaped only by where their nodes sorted alphabetically.
  Legacy py4DSTEM v0.12 slice stacks are refused too, by the string-typed
  label vector that format keeps. A file whose best node is an unlabelled
  rank-3 array still opens as one scan row, as before, and the v2.5.1 sidecar
  location guard stays. Gated by the new `tools/harnesses/datacube-discovery-test`
  harness (27 fixtures) and five unit tests. The unit gate passed with
  463/0/1 and the scientific gate passed all 43 harnesses on 2026-09-05.
- **A rank-3 EMD file's pixel sizes were read from the wrong axes.** For a
  file stored as (N, Qy, Qx) the reader took the detector spacing as the
  real-space pixel size and found no Q size; it now reads the scan axis and the
  detector axis. Found by the Gate B refuter on the change above; only files
  with rank-3 data and EMD dim vectors are affected.

### Known limitations at 3.0.0

Stated here because a user should not have to find them.

- **Parallax and single-slice ptychography are untested on real data.** Both
  are marked `Advanced`. On the owner's machine they refuse a 268 MB cube,
  asking for 8.2 GB and 11.6 GB of working set against a 1.07 GB limit — the
  refusal is correct and names its remedy (crop or bin first), but whether
  those estimates are right has not been established, and no run on a machine
  with more memory has happened.
- **VoiceOver is not supported.** Resolving an accessibility label crashes the
  app (a stack overflow inside SwiftUI's own label resolution). It affects any
  client that reads the accessibility tree, including UI automation. Deferred
  by the owner's decision of 2026-09-11.
- **Session sidecars written before 2026-09-11 keep the quantitative badge they
  were saved with.** The origin verdict that badge should depend on was not
  recorded before then and cannot be reconstructed, so older results are left
  as they are rather than re-judged on a guess.
- **The `Quantitative` badge does not check the origin a result was computed
  from.** It is decided from the product's kind and units alone, so a strain,
  DPC or iDPC map can read `Quantitative` even when the beam centre it was
  computed against was never measured — including on the same screen where
  Prepare reports that origin as `Not quantitative`. The provenance shipped
  beside every result is honest about this: check `origin_reference` and
  `origin_reference_is_measured` in the Info panel or the exported keys before
  relying on the badge. A fix was written for 3.0.0 and **rejected by the
  project's own adversarial review** — it changed no behaviour — so it was
  reverted rather than shipped looking like a fix.
- **macOS 14–25 is compile-verified, never executed.** Every machine here runs
  26. The first report from an older system is the test.
- **Opening a dataset by double-click is new and has not been driven on screen.**
  The URL handler landed with this release and is covered by the build, not by a
  human opening a file from Finder. If it misbehaves, File ▸ Open Dataset is the
  path every other release used.
- **Only one dataset can be loading at a time, and one window is the supported
  way to work.** The bundled HDF5 is built without thread safety, so the app now
  refuses a second open while one is in flight and disables "New Dataset Window"
  during a load. That removes the gesture that reached the hazard fastest; it
  does **not** make concurrent HDF5 safe. Two windows both computing can still
  abort the process. There is no autosave behind that, so save to a sidecar
  before starting a long run.
- **The hexagonal IPF colour key may be labelled the wrong way round.** The
  orientation *maps* are not in question; the small colour triangle beside them
  prints `11-20` and `10-10`, and the colour function makes green maximal along
  a₁ and blue along the 30° direction, which reads as the opposite assignment.
  Until it is settled against the convention, do not take crystal directions off
  the key — read them from the exported orientation data.
- **Single-slice ptychography's scale bar may report the scan step instead of
  the object sampling**, and its reconstruction parameters may be missing from
  the export. The two are physically independent. Treat a phase image's scale as
  unverified until this is resolved; the reconstruction itself is unaffected.
- **Intel Macs are not supported, and v2.5.1 offered them a slice by accident.**
  3.0.0 and later are arm64-only and will not launch on Intel hardware.
  mac4DSTEM has required Apple Silicon since v1.0.0 (`README.md`); if you are on
  an Intel Mac, v2.5.1 is the last build that starts at all, and HDF5 does not
  work in it. No one has reported hitting this.

## v2.5.1 — 2026-09-04

Lowers the system requirement and fixes a reader defect found by the gate on
release night.

- **macOS 14 or later**, down from 26. Exactly two symbols stood above the old
  floor, both cosmetic and both now behind an availability check: the toolbar's
  flexible spacer and the pane divider's resize cursor. Below macOS 15 the
  divider still drags, it just does not change the pointer. macOS 13 is not
  reachable — `@Observable` is macOS 14 and the application's state layer rests
  on it. **v2.5.0 cannot launch below macOS 26**; only this build reaches older
  systems. Development and testing are on macOS 26, and 14–25 has not been
  exercised on hardware, so a report naming your macOS version is useful.
- **A saved result is no longer mistaken for a datacube.** Opening a session
  sidecar directly — easy to do, since it sorts next to the dataset in the open
  panel — could return a saved RGBA orientation map as though it were the data,
  with a four-pixel detector, instead of saying what the file is. It now names
  the file and points at its dataset. The wider class behind this is
  not yet fixed: discovery still accepts any
  rank-3 array as a datacube.

### Verified by

- `tools/run-tests.sh all` — **exit 0**: 458 passed / 0 failed / 0 skipped,
  44 harnesses including `real-data-acceptance` and `package-test`, read from
  the gate's own exit line. This is the aggregate v2.5.0 could not claim.
- Gate B: four independent refuters, each building its own fixtures. They
  rejected the first version of the reader fix; what shipped is the reworked
  one, and what they left open is filed rather than quietly closed.
- **The shipped artefact.** Built from `a9a0437`, Developer ID archive,
  notarized twice as the procedure requires — the app
  (`fb693c50-c3c2-49a3-a851-b6da20668cff`, Accepted) and then the disk image
  built from that stapled app (`f3d05e79-0ede-4912-a52f-b35ad367db2c`,
  Accepted). Both stapled and validated; `spctl` on the DMG returns `accepted`,
  `source=Notarized Developer ID`. The app inside the shipped image declares
  `LSMinimumSystemVersion 14.0` — checked by mounting it, because that is the
  whole point of this release. `mac4DSTEM-2.5.1.dmg`, 6 157 051 bytes, SHA-256
  `302822063df22399d0fc4a8810fca6a55e53379df34ec4a37a0e0a738b8031af`.

## v2.5.0 — 2026-09-04

Rehearse an analysis on a cropped or binned view, then promote it to the
full cube unattended. Validated against py4DSTEM 0.14.19. (v2.0.0 was named
2026-09-02 and never built; this release supersedes it.)

### What is new

- **Load pipeline.** Open with options (scan crop, detector crop, detector
  bin), streaming residency for cubes larger than memory, and a promote run
  that replays the rehearsed recipe on the full cube, re-referencing
  detector-pixel parameters into the full frame. Reduced-file export carries
  the recipe.
- **Sidecar format.** Every session sidecar now names the oldest reader that
  interprets it without misreading. A v1.0.0 build silently restores
  reduced-view results against the full extent, which is why this is a major
  version, not 1.1.
- **Calibration honesty.** Q calibration from a known crystal, ellipse
  distortion, R–Q rotation; a fit that fails its gate reports "not
  quantitative" rather than a number. Probe radius is measured on the mean
  pattern. The DPC angle's 2π unit error is fixed and legacy sidecars migrate.
- **Refusals over guesses.** CIF import refuses what it cannot expand or was
  cut mid-row; ACOM replay refuses a phase model it cannot resolve by id and
  lattice constant; session calibration from a different frame is
  re-referenced or refused, never applied twice.
- **Workflow.** Prepare / Imaging / Strain & ACOM / Phase / Results, a system
  inspector column, a permanent status footer, colormaps on each pane's
  colorbar chip, detached long runs with live progress and Cancel.
- **Speed.** An exact Bluestein FFT for any detector size: Detect All Disks
  on a 250-px cube went from 14 min to under 15 s in Release, same peaks.
- **Consolidation (v2.5, 2026-09-02/03).** `Core/` and `Session/` are Swift
  packages; one product value carries pixels, units, frame, validity and
  provenance from compute to export; calibration, readiness, strain and ACOM
  state have single owners; the Phase workspace lists DPC & iDPC, Parallax and
  Single-slice ptychography as independent tasks with revisitable stages; each
  workspace has its own sidebar; the IPF map is confidence-gated with a slider
  on the colorbar chip. No scientific number changed. *(Amended 2026-09-04: the
  pane-focus routing described here — "the inspector follows the pane with the
  focus ring" — was deleted with the AppKit window. The rebuilt inspector has
  two tabs, Settings and Info, and renders both unconditionally.)*
- **The window is SwiftUI, and the AppKit one is gone (2026-09-04).** The
  hosted AppKit window's 32 files are deleted; `UI/` IS the rebuild, a
  `NavigationSplitView` with the native `.inspector` and no flag selecting
  between them. The inspector has two tabs, Settings and Info. The
  saved-session sidecar's contents — Calibration, BraggVectors, the saved
  results and the actions on them — moved out of Info into the left sidebar's
  Session section, so what came with a dataset is on the left where the
  dataset is; Info keeps the explanations for a sidecar that could not be read
  or did not fit. The status bar gained elapsed / throughput / ETA in a
  reserved fixed-width slot, and the output log moved off `AppState`.

- **Split view.** ~~The sidebar and inspector are AppKit split-view columns~~
  *(superseded 2026-09-04: the AppKit shell was deleted in `d5786e2` and the
  window is a SwiftUI `NavigationSplitView` with the native `.inspector`. The
  behaviour below described the retired columns.)* drag far, collapse past the
  minimum, reopen at the last width, the inspector gives way first, the
  sidebar may be up to 600 pt wide. Fixes the constraint-loop crash on a
  sidebar drag (SwiftUI's split view let the divider violate its own
  content minimum).

### Verified by

- **The full gate was attempted and did NOT pass, and this release does not
  claim it.** `tools/run-tests.sh all` ran on the release tree (2026-09-04,
  retained log) and **exited 1**: unit and 42 scientific harnesses green, then
  a failure in `real-data-acceptance` on a session-sidecar file — a defect that
  predates this release and is not yet diagnosed.
  `tools/harnesses/package-test/run.sh` is sequenced after that step and did not run in
  that pass.
- **What this release IS gated on**, both re-run on the final tree and each
  exit code read on its own line: `tools/run-tests.sh unit` — **457 passed /
  0 failed / 0 skipped, exit 0** across 63 suites (counted by `Suite.method`;
  one log line was chopped mid-name by an interleaved xcodebuild timestamp and
  was reconciled against the source file's 8 test methods, not assumed) — and
  `tools/harnesses/package-test/run.sh` — **exit 0**, which clean-builds a hardened
  Release and audits the artefact itself: nested signatures, sandbox and
  bookmark entitlements, no `get-task-allow`, no Homebrew dylib paths, the
  embedded HDF5 2.1.1 opening a checked-in fixture, and identity/version
  `2.5 (4)` with the macOS 26 floor as the project declares them.
- On screen: the owner drove the rebuilt SwiftUI app on 2026-09-04. A
  full-scan Bragg detection on `sim_Au_data_all_binned.h5` confirmed the status
  bar's live elapsed / throughput / ETA and the output log still updating after
  `ActivityLog` took it off `AppState`; the sidecar contents were checked in
  their new home in the left sidebar. Two things remain unverified on screen —
  a cropped save → quit → reopen, and every divider, which no gate can measure.
- **The shipped artefact.** Built from `3c0a3eb`, Developer ID archive, then
  notarized TWICE as the procedure requires — the app
  (`af7cc0f4-d354-4c7a-bcb9-d245deda5ea1`, Accepted) and then the disk image
  built from that stapled app (`f4aa1d12-91a4-412d-8ad9-979289aede6c`,
  Accepted), because Gatekeeper assesses the thing the user opens. Both stapled
  and validated; `spctl` on the DMG returns `accepted`,
  `source=Notarized Developer ID`. `mac4DSTEM-2.5.dmg`, 6 074 038 bytes,
  SHA-256 `d55821a11dde44b6fc2d1337f43b5eb3ec2342fe6374d0dcc3f72d13ee234c75`.
- Superseded and never released: builds from `df80e8e`, `b026cd7` and `749dbb2`
  (2026-09-03). The first was notarized but carried the AppKit UI retired the
  next day in `d5786e2`. Known issues are listed under Known limitations.

## v1.0.0 — 2026-08-06

Native macOS 4D-STEM analysis for Apple Silicon, validated against
[py4DSTEM](https://github.com/py4dstem/py4DSTEM) 0.14.19.

First tagged release.

### The workflow

A frozen five-stage product workflow — **Prepare → Image / Map / Reconstruct →
Results** — with task-scoped controls and per-task readiness. Every result
carries its model, scale, units and validity through display, export and
reopen.

### Analysis

- **Calibration** — origin/probe fitting, detector-ellipse correction, R–Q
  rotation, Q and R pixel scales, each with explicit provenance and a stated
  consequence when missing. No missing value is ever synthesized.
- **Virtual imaging** — BF/ADF/HAADF and custom annular, rectangular and point
  detectors, dragged live on the diffraction pane.
- **DPC / iDPC** — beam-deflection mapping and integrated projected phase,
  measured against fitted per-position origins.
- **Bragg disk detection** — cross-correlation (on the CPU; "GPU" here was never true — corrected 2026-09-07) with parabolic, pixel and
  Fourier (multicorr) subpixel refinement.
- **Strain mapping** — reference region or whole-scan mean, automatic or manual
  g₁/g₂ basis, with basis consensus, fit residual, indexed fraction and
  reference-inlier diagnostics published alongside every map.
- **ACOM orientation** — template matching against a built-in crystal library
  or an imported CIF, with symmetry expansion, IPF·Z colouring and a
  reliability read-out.
- **Parallax / ptychography** — coarse-to-fine bright-field alignment,
  aberration fitting, phase correction, depth sectioning, and single-slice
  iterative object/probe recovery.

### Data

- HDF5/EMD, DM4/DM3, MIB, RAW and vendor XML readers.
- EMD export of Bragg vectors, calibrated datacubes and preprocessed products,
  published atomically via a same-volume scratch directory so a sandboxed save
  cannot leave a partial file.
- Publication figures burn in scale bar, colorbar and caption — including the
  display orientation when one is applied, because an applied-but-unrecorded
  rotation is not acceptable.

### Verification

`tools/run-tests.sh all` — **exit 0, 30 harnesses**: 105 unit tests, 28
scientific parity harnesses, real-data acceptance, and packaging. *(Those are
v1.0.0's numbers, measured at the tag on 2026-08-06, and they are left as the
record of what this release was verified by. The gate has grown since; the
current reproducible figures are in [`README.md`](README.md).)* Parity is
measured against py4DSTEM 0.14.19 on a four-dataset training set, with records
in `References/parity_records/`.

A separate on-screen QC playthrough (the `ui-qc-playthrough` tool, retired 2026-08-17, since
removed) drove the real app through the canonical py4DSTEM pipelines and logs every number it
reads from the app's own controls. Its last full run was green on all four
datasets.

**What this release was *not* verified by, stated plainly:** no visual QC
baseline exists. Every playthrough run to date used `--no-screenshots`, so the
acceptance evidence for v1.0.0 is numeric only — the numbers the app reports
through its own controls, not what it draws. Creating that baseline needs
Screen Recording granted to the ad-hoc-signed test runner; it was deliberately
deferred rather than faked.

### Fixed at the close of the phase (2026-08-06)

- **Q calibration could be stamped "Measured in app" from an origin the app had
  already flagged as unusable.** On one training dataset that produced a Q pixel
  size 2.56× too large, and the label — not the warning — is what travelled into
  export, reopen and the QC log. `calibrateQFromCrystal` now refuses on the same
  predicate the Prepare readiness row uses, so the badge, the app's behaviour
  and the parity records cannot disagree. The underlying estimator is *not*
  fixed and is fragile to origin error well below that threshold — a deliberate scope
  decision, not an oversight.
- **The Result colormap was unreachable from the Results workspace**, the one
  screen built for looking at results.
- **The readiness row called a measured origin "Missing"** directly above a
  detail line reporting it as measured. It now reads "Not quantitative".
- **Split-view height regression (#16/#22)** — a single `fixedSize` propagated a
  minimum height past the window's own, making the sidebar's top rows inert.

### Distribution

Hardened runtime, sandboxed, self-contained, no Homebrew dylib dependency,
macOS 14 floor — **declared, never tested below macOS 26** (corrected 2026-08-28; the clean-account launch was on macOS 27 only). The supported floor is now macOS 26, stated in `README.md`. Developer ID signing, notarization and a clean-account launch
remain release-owner actions.

### Deliberately out of scope

Cropping and partial/binned loading, multi-slice ptychography, and a WS₂ crystal
model.
