# The agent door

A local API through which an agent on the same Mac (Claude, Codex, a script) looks at what mac4DSTEM's windows show. The app
is the MCP server itself, over HTTP at `http://127.0.0.1:47811/mcp`; nothing is installed beside it. This version is
read-only: the agent looks, the person drives.

The door itself (listener, token, Settings section, window list, MCP endpoint) is EMSuiteUI's `ShellAgentDoor` (EMSuiteUI
`docs/agent-door.md`), shared with macTEM. This app hands the door its tools.

## What an agent can do

| Tool | Answer |
|---|---|
| `get_workflow_guide` | how a person works through a scan here and how to judge each step (topics overview, calibration, disks, phase_mapping); read first (#236) |
| `list_windows` | the open windows: id, file, workspace and task, whether a run is in progress (the door's own tool) |
| `get_window` | dataset and loaded view, calibration and its verdict, task and its settings, running operation, displayed result with provenance, disk-detection parameters and statistics, saved results, the maps the session file holds and the results it does not, recipe steps |
| `get_result_image` | the result figure File > Export writes: colour scale (a phase or group map: its legend), scale bar, caption |
| `get_pattern_image` | the diffraction pattern as its pane shows it; the detector outlined in the Virtual Detector task, the detected disks drawn in the Disks task; `disks` false leaves them off, `crop_x`/`crop_y`/`crop_half` cut and magnify a square of detector pixels (#234) |
| `get_detected_disks` | the detected disks of the pattern on screen |
| `get_pattern_values` | the raw counts in a box around a detector pixel, its brightest pixel and the box edge's median (local background), to tell a weak disk from noise (#234) |
| `get_lineage` | the recipe and its run graph |
| `list_results` | every finished result of the session, one entry per run: in memory or saved, whole scan or a trial, and what changed since (calibration, disks, settings). A map without a recorded run (part of the scan, or run again by Reopen at Full Extent) and its saved pictures can be separate entries |
| `get_result_thumbnail` | one result's small picture: the map alone, in its own colours |
| `get_precipitate_objects` | the precipitate object table |
| `get_log` | the Output lines |

A window is `w1`, `w2`, ... (or none while one window is open). Pictures take `scale` 1...3; the pattern picture is drawn at
2 or more, as a Retina screen shows the pane, so the disk rings stand out as they do there (#185).
Every picture and number comes from the code that draws or exports it for the person, so the agent judges what the person sees.
Text the door writes itself (the calibration items, the spot-distortion summary, its own notes) uses a point whatever the
Mac's Region. The status line, the Output lines and `log_tail` are the window's own text, as the person reads it, so a Mac
set to German writes "6,5 px" and "189.173 peaks" (189173) there: read numbers from the JSON fields, not from those lines
(#323). Busy is one answer: `list_windows` and `get_window` both say busy while an operation runs, while a file opens (from
`open_file`'s answer on, the open's whole-cube pass included) and while the EDS room works; a step that failed after it
started puts its reason in `operation.error` until the next one begins (#266, #323). Settings carry the recipe's names (subpixel
`pixel`, `poly`, `multicorr`) in `get_window` and `task_settings` alike; `session.sidecar_unreadable` says why a session file
beside the dataset could not be read, where `has_sidecar` alone would say there is none (#233).

### Tools that act

Behind a second switch, Settings > Agents > "Let agents run analyses", off by default. The agent's client asks the person
before each call (MCP marks them as not read-only). One run at a time; Stop in the window cancels it.

| Tool | Does |
|---|---|
| `open_result` | shows one entry of `list_results` large: a map in memory in its own room, a saved one as its saved picture; nothing is computed again |
| `select_scan_position` | shows the pattern at scan position x, y, as a click on the scan map does |
| `get_probe_kernel` | (looks) the probe radius and where it came from, the kernel built or null, the detector and threshold |
| `set_probe_radius` | the Probe radius field; a synthetic kernel already built is rebuilt at it |
| `build_probe_kernel` | Build Kernel: synthetic, from the pattern on screen, or the file's probe (the vacuum scan stays with the person) |
| `set_detector` | classical or neural net, and the neural net's threshold |
| `set_disk_detection` | sets the Disks fields it names (spacing, relative and absolute thresholds and their reference, smoothing of pattern and correlation, correlation power, edge, max peaks, subpixel `pixel`/`poly`/`multicorr` and its upsampling, #235); live detection follows (it says so when no probe kernel is built yet) |
| `run_task` | presses Run for the window's task |
| `stop_run` | presses Stop |

Every one of these writes an Output line that starts "An agent", so the person can tell the agent's values from their own.
When an action moves a setting the agent did not name, the Output says so: measuring the probe (Build Kernel, a probe radius,
Calibrate Origin) sets `min_peak_spacing` to fit the probe when nobody has chosen one, and writes "Build Kernel also changed
disk detection: min_peak_spacing 16 → 4". `get_probe_kernel` carries the disk settings too (#232). A name or path the agent
gave stands in those lines in quotes (#310).

### The Agent folder (batches)

The person chooses one folder in Settings > Agents > Agent folder. Nothing outside it is listed, opened or written; paths
that lead out (`..`, links) are refused. So are a `.zspy` folder that holds a symbolic link, and a file when another file of its
scan or its saved session is a link that leads out.

| Tool | Does |
|---|---|
| `list_agent_folder` | the files in the folder and its subfolders (looks only); a HyperSpy `.zspy` that is a folder is one entry, its `bytes` null |
| `open_file` | opens one in the window, as File > Open does (needs "Let agents run analyses"); as there, a spectrum image opened in a window that holds a 4D scan, or a 4D file in a window that holds only a spectrum image, opens in a new window, which `list_windows` then names (#323) |
| `save_result_image` | saves the displayed result there as File > Export > Result Image does, with its provenance; needs "Let agents save results there" too, off by default; a name that exists is refused, so no file is ever replaced |

A batch is a loop: `list_agent_folder`, then for each file `open_file`, the run tools, `save_result_image`.

## Turning it on

1. In mac4DSTEM: Settings > Agents > "Let agents on this Mac look at open windows". Off by default.
2. Press Copy Connection Command and paste it into Terminal once. It registers the app with Claude Code as an HTTP MCP
   server, with the port (mac4DSTEM asks for 47811) and the token. Cursor and VS Code take the same address and header.
   Claude desktop connects through EMSuiteUI's extension (`mac4DSTEM.mcpb`, EMSuiteUI `DesktopExtension/`).
3. New Token shuts out whoever had the old one; copy the command again after it.
4. For tools that act, also turn on "Let agents run analyses". Whether the agent's client asks before each such call is its own
   setting.

Or give one agent its own access (#518): New Access… under "Who has access" makes a named one, look only or look and run, that
ends after 1 to 365 days. Save Configuration… writes the MCP configuration for `claude --mcp-config`, so no key travels through a
chat; the file holds the key, so never commit it. Each row shows when it was last used and has its own Revoke. EMSuiteUI's
`docs/agent-door.md` has the rules.

Notes from the first real-agent run (#237):
- The token reaches an agent only through the person (the copied command). That is on purpose: nothing else on the Mac can
  read it, and an agent in a sandbox cannot either.
- Pictures come back inside the tool's answer (PNG); the agent can keep them itself. The Agent folder is only for saving
  results beside the data, behind its own switch.
- A copy of the app with another bundle id (a test or drive build) keeps its own settings, so both switches start off there.
  Never have its door open together with the app's own: both ask for port 47811, and an app that finds its port answered by a
  program it doesn't know shuts out every key it handed out, the connection command's and each named access. Settings says so,
  and every agent must be connected again. (Two copies of the same app are exempt.)
  A build signed only ad hoc does not launch (library validation); sign it with the team.
- An agent should call `get_workflow_guide` first (#236).
- A tool refuses an input that it does not have and names it, instead of running without it.

## How it is kept local

- The app listens on the loopback address (127.0.0.1) only, and only while the switch is on.
- A request needs the token, kept in the app's preferences until New Token, or the key of a named access, of which only a hash is kept. Requests from web pages (an `Origin` header) and
  requests whose `Host` is not the door's own are refused.
- The sandboxed app needs `com.apple.security.network.server` to listen at all. The app still sends nothing by itself.

## Code

`FourDSTEMStudio/App/AgentDoor/`: `Mac4DSTEMAgentDoor` (the door and the tools that look), `AgentDoorSnapshot` (what a window says), `AgentDoorRuns` (the
tools that act), `AgentDoorFolder` and `AgentFolder` (the Agent folder).
Settings > Agents is EMSuiteUI's `AgentDoorSettingsSection`.

## Coverage

`FourDSTEMStudio/App/AgentDoor/AgentDoorCoverage.swift` lists every control in the UI, by its accessibility identifier, with how an
agent reaches it: the tool that does it, already seen in `get_window` or a picture, left to the person on purpose (with the
reason), or a gap with its open issue (#224 to #230, #192). `AgentDoorCoverageTests` fails when a control has no row, so a
new control cannot ship until someone decides. Today 34 controls have a tool, 95 are seen, 47 stay with the person and 90
are gaps.

## Not yet

The CIF-in orientation search as a tool (issue #192), once CIF in is in the app.

## Task and Phase mapping (issue #209)

Behind "Let agents run analyses", like every tool that acts:

| Tool | What it does |
|---|---|
| `select_task` | moves the window to a task (`Disks`, `Phase mapping`, ...) or a workspace (`prepare`, `braggDisks`, `map`, ...), as the sidebar does; nothing runs; `can_run` says whether the task has a Run |
| `set_phase_mapping` | Phase mapping's reference-library and matching fields, only the ones given; a new classifier resets the intensity floor, as the picker does; `orientation_source` is `structures` (the default) or `typedZones`, as Advanced > Typed zone axes does (#192); `not_used_now` names a given setting the current source or classifier does not use, and what would make it count (#334); `fit_matrix_distortion` corrects the disk positions for the detector's stretch and scale, fitted on the matrix disks, before the matrix removal of a structures run (off by default; `last_run.fitted_matrix_distortion` says what was fitted) |
| `scale_phase_matching_to_detector` | Scale to This Detector: the tolerances to one detector pixel; needs a physical Q pixel size |

`get_window`'s `view.task_settings` now carries Phase mapping's phases, settings, their size in detector pixels and why it
cannot run yet, and Diffraction groups' settings.

## The phase list (issue #192)

Behind "Let agents run analyses". A phase is named by its `index` in `phase_mapping.phases` (from 0), since the same
structure can be in the list twice with typed zone axes.

| Tool | What it does |
|---|---|
| `add_phase` | a CIF in the Agent folder becomes a phase, as Add Phase > From CIF file does, or a phase of My Phases by `phase_id`; the first phase is the matrix, `is_matrix` makes this one it; a file that does not read is refused in words, no modal |
| `set_phase` | one phase: `is_matrix` (exactly one is; the matrix moves by marking another), its own `excitation_slab_inv_angstrom` or `clear_excitation_slab` back to the default, and with typed zone axes `zone_axis` and `orientation_relationship` |
| `remove_phase` | the minus button (Edit > Undo puts it back); removing the matrix makes the first phase the matrix |
| `map_phases_in_region` | Map Phases on the rectangle `x`, `y`, `width`, `height` of the scan (structures only), to try a setting before `run_task` maps the whole scan; the map on screen is replaced, no precipitate objects are made and a replay does not run it (#332) |
| `match_pattern` | one scan position of the last structures run against every variant, best first, with the map's score, its lead over the next and the score turned away from its fit (#517), with the phases left out in `phases_not_compared`; it ranks and does not decide |

`phase_mapping` also says the `orientation_source`, the `default_excitation_slab_inv_angstrom` an empty field means, and
`last_run`: the `region` it covered (null for the whole scan), positions per phase, matrix, indexed, not indexed
with `not_indexed_reasons` (too few disks, nothing left after the matrix, no match good enough) and no data, the relationships a structures run learned, the
slab each phase was searched with, the reach, whether the settings changed since, and the evidence at the selected scan
position. The reach is `max_q_inv_angstrom` (capped at the detector's edge).

`zone_axis_fits`, after `find_matrix_zone_axis`, has one row per symmetry family: `best_other_axis_fraction` is the share the
best axis of another family explains, `reliability` 100 · (1 − other / own), and `stands_out` says whether the axis was good
enough to be written into the matrix row (#341).

With typed zone axes, a phase's `relationship_warning` names each pair the run does not use, because one of its vectors does not
lie in the pattern at the typed zone axis (#357). After a run from the structures, `set_precipitates` with `show` `orientation`
draws one phase's orientation map (IPF-Z), and `orientation_phase` chooses the phase by its name in the map (#391).

## Calibration (issue #208)

Behind "Let agents run analyses", like every tool that acts:

| Tool | What it does |
|---|---|
| `set_calibration` | types the Q pixel size, the R pixel size (each with its unit) and the voltage, as Prepare's fields do; recorded as manual |
| `run_calibration` | starts Calibrate Origin, Origin from Bragg Peaks, Fit Ellipse (in the fit annulus given), Measure R–Q Rotation, Calibrate from Selected Material or, with `zone_axis` and `hidden_radius_px`, Calibrate from Zone Axis (#517), whose answer repeats the axis, the hidden radius and the position used; `fit_over` `selected_region` fits either origin over the scan region instead of the whole scan (#452) |

Each answers with the calibration as `get_window` shows it, or says the step started. Clear Calibration stays with the person.

## EDS in the Spectroscopy room (issue #254)

The room is EMSuiteUI's, shared with macEM, and so are its tools (`EDXAgentTools`, written once and registered by both apps).
They work on a spectrum image opened alone or beside a 4D scan. `select_task` with workspace `spectroscopy` moves the window
to the room first.

| Tool | What it does |
|---|---|
| `get_eds` | what the room holds: the file, the picked elements and their roles, the region, the kept regions, each line window's net counts with σ, Auto ID's suggestions and, once Quantify has run, the results table (the room's CSV: k-factors, wt% and at% with their uncertainties) or why the fit failed |
| `set_eds` | picks and removes elements, sets an element's role (quantify or fit only) and chooses the region: the whole map, a rectangle or ellipse in scan pixels, or a kept region by name; and the fit's settings: `continuum` (`polynomial`, exSpy's and the default, or `al_k_edge`), beam energy, absorption, thickness, estimator, axis lock and the upper end of the fit, which `get_eds` states under `method`; behind "Let agents run analyses" |
| `run_eds` | Auto ID, Quantify or Stop; answers at once, `get_eds` says busy until done; behind "Let agents run analyses" |

`run_task` in the room presses Quantify, as the toolbar does, with or without a 4D scan.

## Controls that were the person's (issue #297)

| Tool | What it does |
|---|---|
| `get_settings` | Settings as the window shows them: General, Appearance, Analysis (with the model caches' sizes) and whether agents may run and save, with the Agent folder's name |
| `set_settings` | the General, Appearance and Analysis pickers and switches, only the ones given; app-wide and kept |
| `clear_calibration` | Clear Calibration: every calibration value back to Not set, the voltage kept, without reloading; needs `confirm` true |
| `remove_learned_model` | Remove Fine-Tuned Model: the active fine-tuned detector model to the Trash, the bundled one active again; needs `confirm` true |
| `reopen_without_session` | Reopen Without This Session: the window asks the person, as the button does, since results not saved to the session go with the reopen |
| `release_cube` | Release cube: the dataset kept in memory is let go; the file is read from disk again |
| `open_demo` | Try Demo Data; over an open dataset it needs `confirm` true |

All but `get_settings` act, so they wait for "Let agents run analyses". What stays the person's, and why: the agents switches
and the Agent folder (the door must not widen its own rights), Reset All Settings (it resets those switches too), Clear
Recent Datasets (the person's own history), and API keys, which never pass through the door.

A tool whose control asks the person first (Clear Calibration's dialog, Remove Fine-Tuned Model, Try Demo Data over an open
dataset) refuses with HTTP 409 and says in words what would be lost. The agent asks the person in the chat and, only after a
yes, calls again with `confirm` true.

## Phases (issues #297, #513)

The phases come from the shared phase library, My Phases, as in Electron Microscopy Studio.

| Tool | What it does |
|---|---|
| `list_phases` | the phases of My Phases: id, name, source and credit, lattice, whether edited; records that could not be read; a fetch still running and the last one's outcome |
| `fetch_phase` | adds a Materials Project entry by its id (`mp-…`), as the Add Phase sheet does; `use` phase or acom also puts it to work; answers at once, `list_phases` says when it ends |

`add_phase` and `set_acom` take a phase of My Phases by `phase_id`. A download uses the person's own key when Settings holds
one, and the open service otherwise. The key never passes through the door: no tool reads, returns, sets or logs it, and
saving or removing it stays the person's.

## The view (issue #297)

`set_view` (behind "Let agents run analyses") sets what the window shows, so an agent reads the screen as the person does:
one pane's zoom (`pane` pattern, result or comparison; `zoom` fit, in or out, as View > Zoom does, about the centre), the
result's display `orientation` (0, 90, 180, 270) and `mirrored` (display only, not the R–Q rotation), the pattern's
`fit_overlay`, and the comparison's `same_scale`. Nothing computed changes. `get_window`'s `view.display` says each pane's zoom
(null when the pane is not on screen) and the rest.

## For scripts (issues #330, #514, #515)

- **Exports answer with their outcome (#514).** `export_result` writes its file before it answers: `saved` with the bytes, or
  the call is an error that names why (a read-only folder, a full disk). `get_window`'s `operation.last_export` keeps the last
  export's file, its state (`writing`, `written`, `failed`, `cancelled`) and its error; `preprocess`, which runs on, is read
  there. A failed export also raises the window's alert, as the Export menu's own failures do. The .h5 is built in this Mac's
  temporary folder and copied into the Agent folder as a new file, so a drive without exclusive renames or file locks (exFAT)
  takes it.
- **Runs say when they end (#330).** Every tool that starts a run (`run_task`, `run_calibration`, `build_probe_kernel`,
  `set_probe_radius`, `set_virtual_detector` (when the virtual detector is the current task, or with a preset, which switches to it), `run_reconstruction_step`, `find_matrix_zone_axis`, `open_file`, `open_demo`, `rewind_lineage`,
  `reopen_full_extent`, loading saved results to compare) answers a `run_id`. `get_window`'s `operation.finished_run_id`
  reaches that id when the run ends, and `operation.last_run` holds its state (`running`, `finished`, `failed`,
  `cancelled`: someone pressed Stop), its error (a refusal's reason included), the status line it ended on, its length in seconds and `changed_disk_settings`, each disk
  setting it moved with `from` and `to`. A script waits on the id, never on `busy` alone.
  While something runs, `operation.elapsed_s` and `operation.remaining_s` are the status bar's elapsed time and estimate (#517).
- **The pattern says when it belongs to the position (#330).** `select_scan_position` answers before the pattern loads, and
  `set_disk_detection`, `reset_disk_detection` and `set_detector` before the shown pattern is detected again (#573).
  `get_detected_disks` and `get_window`'s `pattern` carry `ready`: true once the pattern on screen is the selected position's
  and, in the Disks task with a kernel, its live detection has finished on it; `pattern_scan_position` names the position the
  disks were found on.
- **Origin and result numbers (#330).** `get_window`'s calibration gives `origin_fit_rms_px` (the status line's fit RMS),
  `origin_fit_region_positions` (how many positions a fit over a region stands on, absent for the whole scan) with
  `origin_fit_region_largest_error_px` (the surface's largest standard error anywhere in the scan, true only if the chosen fit holds outside the region) and `origin_method`:
  `centre_of_mass`, `friedel`, `bragg_peaks` or `manual` from the run in force, else `file`, `session` or null for the detector's middle. The displayed result carries `quantitative_status` and, in `quantitative_status_reason`,
  why (the badge's own words, null when there is nothing to say). `out_of_date` is true for a strain, orientation, phase mapping, DPC or
  ptychography picture once the recorded origin, ellipse or Q scale its run read was replaced, or its run left the recipe: the badge
  then says "Out of date" in place of the status, and the reason what changed (#576). A saved picture
  that names no run, and a map of part of the scan, are not judged.
  `statistics` covers its valid finite pixels: `count_finite`, `mean`, `std` (population, numpy's default ddof 0), `min` and `max`; null
  for a colour result. In the session's `saved_results`, `on_screen` marks the one the picture shows; no entry has it while another
  picture is shown.
- **How the file was read (#581).** `dataset.opening_note`, and `pending_open.opening_note` before anything is loaded, say what the
  file did not state or hold: a scan taken as a square, patterns that were never recorded, pixel sizes that were not taken over; null
  when there is nothing to say. A result on a scan with an assumed shape is checked against the picture first. A copy that Preprocess
  writes keeps the note, with the name of the file it was made from (#586).
- **The work stays with the dataset (#576).** `save_session` does what File > Save Session does: the calibration, the detected disks,
  the strain, orientation and phase maps as maps to work with after a reopen, and the recipe. (`save_to_session` keeps the displayed
  result for Results, and the maps with it.) `get_window`'s `session` names the maps the file holds (`kept_maps`), why any of them is
  not in the window (`kept_maps_not_used`) and the finished results the file does not hold (`unsaved_results`), each map by the same word
  (`strain`, `orientation`, `phase`) in all three. While there are unsaved ones, whatever
  would lose them refuses: `open_file`, `open_file_with_options`, `set_open_options` with `load` for what landed since, `reopen_full_extent`,
  and `preprocess` with `open_after`. Call `save_session` first, or pass `discard_unsaved` true. Of a grain map, a parallax or a
  ptychography reconstruction the session file can only keep a picture (#604): `export_result` writes their numbers, and
  `discard_unsaved` is needed after it. An EDS spectrum image (`.emd`, `.dm4`) opens in a window of its own and takes nothing, but only
  a look into the file tells it from a 4D scan: for one, pass `discard_unsaved` true. The person's own opens, close and quit ask on the Mac instead,
  and while such a question stands every one of these tools refuses until it is answered.
- **A fresh start on a file (#330).** `open_file` with `without_session` true opens the file with its saved session left aside,
  as Reopen Without Session does: the session file is neither read nor changed. A save from that window goes into a new file beside
  it (`<name> session 2.mac4dstem.h5`), which is the dataset's session from then on; until then `get_window`'s `session.left_aside` names
  the old one.
- **Numbers as numbers (#515).** `get_result_values` gives the displayed result's fields (those `export_result` data writes,
  then its quality fields) as Float32: `format` npy saves numpy's .npy into the Agent folder, base64 answers the raw
  little-endian bytes inline up to 4 MB; rows are scan rows. `export_bragg_vectors` writes every position's disks in one file:
  h5 (py4DSTEM's BraggVectors in EMD 1.0, as the session file keeps them) or csv (`scan_x, scan_y, x_px, y_px, intensity`).
  `get_detected_disks` with `x0`, `y0`, `x1`, `y1` reads a rectangle of up to 10 000 positions from the whole-scan detection.
- **Side effects in the answer (#515).** `set_probe_radius` answers `changed_disk_settings` (each setting the radius moved, with
  `from` and `to`), and a synthetic kernel's rebuild is a run with its own `run_id`; `build_probe_kernel`'s changes are in
  `operation.last_run`, as every run's are.
- **A second probe radius (#611).** `calibration.probe_radius_half_maximum_px` in `get_window` is the beam's radius at half
  maximum around the origin in force, null until a mean pattern and an origin exist. The Origin & probe item is flagged where it and a
  `probe_radius_px` that was not typed disagree by more than 20 % and one pixel, as long as the origin's own fit holds;
  `set_probe_radius` takes it, as the row's button does.
- **A deeper Agent folder (#515).** `list_agent_folder` names the folder's `absolute_path` and takes `path` (one subfolder),
  `pattern` (a shell glob on the file name, or on the whole path when it holds a `/`), `offset` and `limit`; `total` counts
  every match and `more` says a next page exists. Every save name may hold sub-folders (`maps/run 1/strain`): each part follows
  the file-name rule, the folders are made, and one that leads out of the Agent folder by a link is refused.

## A whole recipe as one job (#518)

`run_steps` takes a list of this app's tools with their arguments and runs them one after another in one window, `get_job` follows
the job and `cancel_job` ends it (EMSuiteUI `docs/agent-door.md`). The person is asked once for the whole list. Every step is
checked before the first runs. `AgentDoorJobs.swift` tells the door when a step is done:

- A step that started a run waits for that run (`run_id`), then for what follows it in the window, such as a restored session.
- `preprocess` waits for its file and, with `open_after`, for the open; `fetch_phase` for the entry; `run_eds` for the EDS room;
  `select_scan_position` for the pattern and, in the Disks task, its disks; `set_disk_detection`, `reset_disk_detection`,
  `set_detector`, `set_imaging` with `pattern_shown`, `set_probe_radius` and `build_probe_kernel` for the disks of the pattern shown (#573).
- The job stops, with the reason, when a run fails or is refused, when someone presses Stop in the window, and when a file opens in
  a new window: `list_windows` names that window, and the remaining steps run there as a new job.

A finished job says that the steps ran, not that the results are good: read the app's signals and the pictures after it. A tool
that answers with a picture cannot be a step.
