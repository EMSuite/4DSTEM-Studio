#!/usr/bin/env python3
"""Reads back, with h5py, what SavingJourney saved and exported through the app's save panels (#602).

    check-saved-files.py <scan> <folder>

`before.h5` is the dark-field image exported when it was made, `<scan>.mac4dstem.h5` the session it was saved to, and
`after.h5` the same image exported after the app had quit and the scan had been opened again. All three must hold the same
numbers, and those must be the sum of every pattern over the detector the session records.

`origin/<scan>.mac4dstem.h5` is the session of the journey that calibrates the origin (#608). Its mean must be py4DSTEM's, for a
scan listed in ORIGINS; for another scan it is printed.
"""
import json
import sys
from pathlib import Path

import h5py
import numpy as np

KIND = "virtual_annulus"

# The mean origin (row, column) of py4DSTEM 0.14.18's `get_origin` with `fit_origin`'s plane, in pixels, and the farthest the app's may
# lie from it. On the nanowire CuboKit's search, run on Linux on 28 Dec 2026, ended 0.18 px away; with its former start, the brightest
# square, 1.57 px. The limit also refuses an origin that never searched: from the detector's middle the passes end 0.44 px away.
# This is agreement, not truth: with the probe radius both measure here the origin is about 1 px off the beam's middle (#611). When
# #611 mends the radius, this number changes.
ORIGINS = {"twinned_nanowire": ((71.317, 71.846), 0.3)}


def text(value):
    return value.decode() if isinstance(value, bytes) else value


def saved_map(path):
    """The one dark-field image in a file the app wrote."""
    found = []

    def visit(_, node):
        if isinstance(node, h5py.Group) and text(node.attrs.get("mac4dstem_kind")) == KIND:
            found.append(node["data"][()])

    with h5py.File(path, "r") as file:
        file.visititems(visit)
    assert len(found) == 1, f"{path.name} holds {len(found)} maps of kind {KIND}, not one"
    return found[0]


def recorded_detector(path):
    """The virtual detector as the session records it: its centre (column, row) and its radii, in detector pixels."""
    with h5py.File(path, "r") as file:
        steps = json.loads(text(file["braggvectors_root"].attrs["mac4dstem_replay_record"]))["steps"]
    step = [s for s in steps if s["kind"] == "virtual_detector"]
    assert len(step) == 1, f"the session records {len(step)} virtual detectors, not one"
    return [np.float32(step[0]["parameters"][key]) for key in ("center_x", "center_y", "inner", "outer")]


def detector_sum(scan, detector):
    """py4DSTEM's annular mask (inner < r < outer, both strict) summed over every pattern."""
    x, y, inner, outer = detector
    with h5py.File(scan, "r") as file:
        cubes = []
        file.visititems(lambda _, node: cubes.append(node) if isinstance(node, h5py.Dataset) and node.ndim == 4 else None)
        assert len(cubes) == 1, f"{scan.name} holds {len(cubes)} scans, not one"
        cube = cubes[0]
        rows, columns = np.indices(cube.shape[2:], dtype=np.float32)
        squared = (columns - x) ** 2 + (rows - y) ** 2
        mask = (squared > inner**2) & (squared < outer**2)
        return np.stack([cube[row][:, mask].sum(axis=-1, dtype=np.float64) for row in range(cube.shape[0])])


def check_origin(scan, session):
    """The mean origin a session holds, against py4DSTEM's for this scan."""
    found = {}

    def visit(name, node):
        if isinstance(node, h5py.Dataset) and name.rsplit("/", 1)[-1] in ("qx0_mean", "qy0_mean"):
            found.setdefault(name.rsplit("/", 1)[-1], []).append(float(node[()]))

    with h5py.File(session, "r") as file:
        file.visititems(visit)
    assert sorted(found) == ["qx0_mean", "qy0_mean"], f"{session.name} holds no mean origin"
    assert all(len(set(values)) == 1 for values in found.values()), f"{session.name} holds two mean origins: {found}"
    row, column = found["qx0_mean"][0], found["qy0_mean"][0]
    print(f"origin saved: row {row:.3f}, column {column:.3f} px")
    if scan.stem in ORIGINS:
        (expected_row, expected_column), limit = ORIGINS[scan.stem]
        distance = float(np.hypot(row - expected_row, column - expected_column))
        assert distance < limit, f"the origin lies {distance:.2f} px from py4DSTEM's ({expected_row}, {expected_column}), over {limit} px"
        print(f"PASS: {distance:.2f} px from py4DSTEM's")


def check(scan, folder):
    before, after = saved_map(folder / "before.h5"), saved_map(folder / "after.h5")
    session = folder / f"{scan.stem}.mac4dstem.h5"
    np.testing.assert_array_equal(saved_map(session), before, "the session does not hold the exported numbers")
    np.testing.assert_array_equal(after, before, "the numbers changed over the reopening")
    detector = recorded_detector(session)
    np.testing.assert_allclose(before, detector_sum(scan, detector), rtol=1e-6, err_msg="the image is not the detector's sum")
    assert before.max() > before.min(), "the image is flat"
    print(f"PASS: {before.shape[0]} x {before.shape[1]} image, saved, reopened and exported unchanged; detector "
          + ", ".join(f"{value:g}" for value in detector))


if __name__ == "__main__":
    scan, folder = Path(sys.argv[1]), Path(sys.argv[2])
    if (folder / "after.h5").exists():
        check(scan, folder)
    if (origin_session := folder / "origin" / f"{scan.stem}.mac4dstem.h5").exists():
        check_origin(scan, origin_session)
