"""lambert.ks: solutions must actually fly from r1 to r2 in the given time."""

import math
import random

import numpy as np
import pytest

from kos_ports import (COS, SIN, VCRS_LEFT, VCRS_RIGHT, lambert_refine,
                       lambert_solve, propagate)

MU_KERBOL = 1.1723328e18
# Transfers below go round the +y axis by the right-hand rule (x toward -z).
H_TRUE = np.array([0.0, 1.0, 0.0])


def transfer_cases(count, seed):
    """Interplanetary-like transfers, slightly out of plane, short and long way."""
    rng = random.Random(seed)
    cases = []
    while len(cases) < count:
        a1 = rng.uniform(1e10, 2.5e10)
        a2 = rng.uniform(1e10, 2.5e10)
        th1 = rng.uniform(0, 360)
        dth = rng.uniform(20, 340)
        if abs(dth - 180) < 5:
            continue  # near-opposite: the plane is ill-defined
        # Angle th measured from +x toward -z: right-handed motion about +y.
        r1 = a1 * np.array([COS(th1), rng.uniform(-.02, .02), -SIN(th1)])
        r2 = a2 * np.array([COS(th1 + dth), rng.uniform(-.02, .02), -SIN(th1 + dth)])
        hohmann = math.pi * math.sqrt(((a1 + a2) / 2) ** 3 / MU_KERBOL)
        cases.append((r1, r2, rng.uniform(0.3, 1.6) * hohmann))
    return cases


@pytest.mark.parametrize("vcrs", [VCRS_RIGHT, VCRS_LEFT], ids=["right", "left"])
def test_solutions_reach_r2_going_the_right_way(vcrs):
    # In kOS, h_ref is VCRS(r, v) of the departing object, in kOS's handedness.
    h_ref = H_TRUE if vcrs is VCRS_RIGHT else -H_TRUE
    cases = transfer_cases(60, seed=1)
    starts, velocities, targets, tofs = [], [], [], []
    for r1, r2, tof in cases:
        sol = lambert_solve(r1, r2, tof, MU_KERBOL, h_ref, vcrs=vcrs)
        assert sol is not None
        v1, _ = sol
        assert np.dot(np.cross(r1, v1), H_TRUE) > 0, "transfer goes the wrong way round"
        starts.append(r1)
        velocities.append(v1)
        targets.append(r2)
        tofs.append(tof)

    r_end, _ = propagate(starts, velocities, MU_KERBOL, tofs, steps=4000)
    targets = np.array(targets)
    rel_err = np.linalg.norm(r_end - targets, axis=1) / np.linalg.norm(targets, axis=1)
    assert rel_err.max() < 1e-5, f"worst relative position error {rel_err.max():.2e}"


def test_arrival_velocity_matches_propagation():
    r1, r2, tof = transfer_cases(1, seed=7)[0]
    v1, v2 = lambert_solve(r1, r2, tof, MU_KERBOL, H_TRUE)
    _, v_end = propagate([r1], [v1], MU_KERBOL, [tof], steps=4000)
    assert np.linalg.norm(v_end[0] - v2) / np.linalg.norm(v2) < 1e-5


def test_opposite_points_have_no_solution():
    r1 = np.array([1.4e10, 0.0, 0.0])
    r2 = np.array([-2.0e10, 0.0, 0.0])
    assert lambert_solve(r1, r2, 1e7, MU_KERBOL, H_TRUE) is None


def test_refine_walks_to_the_minimum_within_bounds():
    # A smooth bowl with its minimum at (1000, 500), and no transfer for tof > 900.
    def cost(t_dep, tof):
        if tof > 900:
            return [-1]
        return [((t_dep - 1000) / 100) ** 2 + ((tof - 500) / 50) ** 2]

    # Grid spacing 200 x 100, starting one grid step off in each direction.
    t_dep, tof, ev = lambert_refine(cost, 1200, 600, 100, 50, min_dep=0, min_tof=0)
    assert abs(t_dep - 1000) < 1 and abs(tof - 500) < 1
    assert ev[0] < 1e-3

    # A departure limit after the minimum stops it at the limit.
    t_dep, _, _ = lambert_refine(cost, 1200, 600, 100, 50, min_dep=1100, min_tof=0)
    assert 1100 < t_dep < 1110
