"""The R-Q rotation of a field measured about ONE centre (#584): the 40x40 field of rotation_float_tie.py plus a descan.

py4DSTEM (f050d207; origin.py and phase_base_class.py are the same in 0.14.18) takes a fitted plane off the centre of mass
before it solves for the rotation: `fit_origin(fitfunction="plane")` over the finite positions, non-finite values to 0
afterwards. The solver is its curl objective, transcribed in float64, on a 1 degree grid and then in 0.1 degree steps, as the app.
python rotation_one_centre.py float-tie-40x40.f32 prints 41.5 (plane), 41.5 (plane, blank pattern masked), 30.2 (one centre),
36.2 (plane, blank pattern taken as a shift of 0).
"""
import sys
import numpy as np
from py4DSTEM.process.calibration.origin import fit_origin

com = np.fromfile(sys.argv[1], "<f4").reshape(40, 40, 2).astype(float)
v, u = np.mgrid[:40, :40] / 39.0
cx = com[..., 0] + 1.5 + 1.8 * u - 1.3 * v
cy = com[..., 1] - 0.8 + 0.9 * u + 2.2 * v
BLANK = (20, 11)


def curl(x, y, degrees):
    t = np.deg2rad(degrees)
    c, r = np.cos(t) * y - np.sin(t) * x, np.sin(t) * y + np.cos(t) * x
    return np.mean(np.abs((r[2:, 1:-1] - r[:-2, 1:-1]) - (c[1:-1, 2:] - c[1:-1, :-2])))


def angle(x, y):
    coarse = min(range(-89, 91), key=lambda d: curl(x, y, d))
    return round(min((coarse + k / 10 for k in range(-10, 11)), key=lambda d: curl(x, y, d)), 1)


def less_plane(x, y):
    finite = np.isfinite(x) & np.isfinite(y)
    fit = fit_origin((y.copy(), x.copy()), fitfunction="plane", mask=finite)
    return np.nan_to_num(x - fit[1]), np.nan_to_num(y - fit[0])


def with_blank(value):
    x, y = cx.copy(), cy.copy()
    x[BLANK] = y[BLANK] = value
    return x, y


print("plane", angle(*less_plane(cx, cy)))
print("plane, blank pattern masked", angle(*less_plane(*with_blank(np.nan))))
print("one centre", angle(cx, cy))
print("plane, blank pattern as a shift of 0", angle(*less_plane(*with_blank(0.0))))
