"""transfer_planner.ks: the ejection burn leaves along the requested v_inf."""

import math
import random

import numpy as np
import pytest

from kos_ports import (COS, SIN, VANG, VCRS_LEFT, VCRS_RIGHT,
                       ejection_burn_angle, propagate)

MU_KERBIN = 3.5316e12
R_KERBIN = 600000.0


def asymptote_direction(r, v, mu):
    """Outbound asymptote of the hyperbola through (r, v): textbook formula,
    independent of the planner's geometry."""
    h = np.cross(r, v)
    e_vec = np.cross(v, h) / mu - r / np.linalg.norm(r)
    e = np.linalg.norm(e_vec)
    assert e > 1, "not an escape orbit"
    e_hat = e_vec / e
    p_hat = np.cross(h, e_hat) / np.linalg.norm(h)
    return (-e_hat + math.sqrt(e ** 2 - 1) * p_hat) / e


@pytest.mark.parametrize("vcrs", [VCRS_RIGHT, VCRS_LEFT], ids=["right", "left"])
def test_escape_leaves_along_v_inf(vcrs):
    rng = random.Random(2)
    cases = []
    for _ in range(40):
        r_park = R_KERBIN + rng.uniform(80e3, 500e3)
        vc = math.sqrt(MU_KERBIN / r_park)
        ang = rng.uniform(0, 360)
        sense = rng.choice([1, -1])  # prograde or retrograde parking orbit
        r_now = r_park * np.array([COS(ang), 0.0, SIN(ang)])
        v_now = sense * vc * np.array([-SIN(ang), 0.0, COS(ang)])
        # In-plane v_inf: the planner ignores the out-of-plane part by design.
        d = rng.uniform(0, 360)
        v_inf_vec = rng.uniform(300, 1500) * np.array([COS(d), 0.0, SIN(d)])
        phi = ejection_burn_angle(r_now, v_now, v_inf_vec, r_park, MU_KERBIN, vcrs=vcrs)
        assert 0 <= phi < 360
        period = 2 * math.pi * math.sqrt(r_park ** 3 / MU_KERBIN)
        cases.append((r_now, v_now, v_inf_vec, phi / 360 * period))

    r_burn, v_burn = propagate([c[0] for c in cases], [c[1] for c in cases],
                               MU_KERBIN, [c[3] for c in cases], steps=2000)
    worst = 0.0
    for (_, _, v_inf_vec, _), rb, vb in zip(cases, r_burn, v_burn):
        # The prograde burn from tp_place_ejection.
        v_inf = np.linalg.norm(v_inf_vec)
        dv = math.sqrt(v_inf ** 2 + 2 * MU_KERBIN / np.linalg.norm(rb)) - np.linalg.norm(vb)
        vb = vb + dv * vb / np.linalg.norm(vb)
        worst = max(worst, VANG(asymptote_direction(rb, vb, MU_KERBIN), v_inf_vec))
    assert worst < 0.1, f"worst escape direction error {worst:.3f} deg"
