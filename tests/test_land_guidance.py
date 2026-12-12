"""land_at.ks: the powered-descent guidance, flown in a 3D simulation.

The simulation mirrors la_descend: the ship starts on a low pass over the
Mun, starts braking at the stopping distance, and flies the ported
la_guidance / la_steer / la_throttle until it touches down. The ship turns at
a limited rate, the engine follows the throttle at a limited rate, and the
guidance runs only every ctrl_dt seconds, as a kOS loop would.

The default ship is the Munar Observatory lander (38.4 t, 26.1 t dry, 583 kN,
Isp 344 s).
"""

import math
import random

import numpy as np
import pytest

from kos_ports import (LA_GATE, LA_LEAD, NORMALIZED, VANG, VXCL, la_braking_decel, la_guidance,
                       la_steer, la_throttle)

MU = 6.5138398e10  # Mun
R = 200000.0
G0 = 9.80665


def wall(site_d):
    """A 600 m ridge across the approach, 2 km before the site."""
    def height(r):
        x = math.atan2(r[0], r[1]) * R
        return 600.0 * math.exp(-((x - (site_d - 2000)) / 600) ** 2)
    return height


def fly(alt0=6000.0, apo=15000.0, site_elev=0.0, thrust=583.0, m0=38.4, dry=26.1, isp=344.0,
        min_thr=0.01, cross=0.0, slew=12.0, ctrl_dt=0.02, thr_rate=100.0, terrain=None, dt=0.02):
    """Fly one landing from periapsis alt0 of an orbit with apoapsis apo; returns a
    dict of results. Heights are above the datum; the site is site_elev up."""
    r = np.array([0.0, R + alt0, 0.0])
    a_sma = (R + alt0 + R + apo) / 2
    vp = math.sqrt(MU * (2 / (R + alt0) - 1 / a_sma))
    v = np.array([vp, 0.0, 0.0])
    r_site = R + site_elev
    g_site = MU / r_site ** 2
    # Site: where the braking would start from this pass, plus margin.
    d0 = LA_LEAD * vp ** 2 / (2 * la_braking_decel(vp, alt0 - site_elev - LA_GATE, thrust / m0, g_site, R + alt0)) + 8000
    ang = d0 / r_site
    site = r_site * np.array([math.sin(ang) * math.cos(cross / R), math.cos(ang) * math.cos(cross / R),
                              math.sin(cross / R)])
    flat = (lambda p: site_elev)
    ground_at = terrain(d0) if terrain else flat

    m = m0
    t = 0.0
    st = {"a_hb": 1.0, "terminal": False}
    facing = NORMALIZED(-v)
    steer = facing
    a = np.zeros(3)
    thr_act = 0.0
    burning = False
    t_lit = 0.0
    next_ctrl = 0.0
    clear_min = 1e9
    while t < 1500:
        rn = np.linalg.norm(r)
        upv = r / rn
        alt = rn - R
        radar = alt - ground_at(r)
        if radar <= 0 or m <= dry:
            break
        g = MU / rn ** 2
        a_max = thrust / m
        # As la_descend: height is the altitude difference and distance is along
        # the surface, so the Mun's curvature doesn't count as height to lose.
        h = rn - r_site
        d = VANG(r, site) * math.pi / 180 * r_site
        rel = NORMALIZED(VXCL(upv, site - r)) * d - upv * h
        v_h = v - np.dot(v, upv) * upv
        if d > 500:
            clear_min = min(clear_min, radar)
        if t >= next_ctrl:
            next_ctrl = t + ctrl_dt
            if not burning:
                st["a_hb"] = la_braking_decel(np.linalg.norm(v_h), h - LA_GATE, a_max, g, rn)
                a = la_guidance(rel, upv, v, h, a_max, g, st, 1e9)
                steer = la_steer(a, upv, v, h, g, a_max)
                if d <= LA_LEAD * np.linalg.norm(v_h) ** 2 / (2 * st["a_hb"]) or radar < 1000:
                    burning = True
                    t_lit = t
            if burning:
                clear_h = min(radar, *(alt - ground_at(r + v_h * k) for k in (2.0, 4.0, 8.0)))
                a = la_guidance(rel, upv, v, h, a_max, g, st, clear_h)
                steer = la_steer(a, upv, v, h, g, a_max)
        # Attitude: turn toward the steering vector at `slew` deg/s.
        err = VANG(facing, steer)
        if err <= slew * dt:
            facing = steer
        else:
            axis = NORMALIZED(steer - np.dot(steer, facing) * facing)
            th = math.radians(slew * dt)
            facing = NORMALIZED(facing * math.cos(th) + axis * math.sin(th))
        acc = -g * upv
        if burning:
            thr = la_throttle(a, facing, steer, a_max, min_thr)
            if t - t_lit < 2:
                thr = max(thr, 0.15)
            step = thr_rate * dt
            thr_act = thr if abs(thr - thr_act) <= step else thr_act + math.copysign(step, thr - thr_act)
            acc = acc + facing * thr_act * a_max
            m -= thr_act * thrust / (isp * G0) * dt
        v = v + acc * dt
        r = r + v * dt
        t += dt
    upv = r / np.linalg.norm(r)
    rel = site - r
    return {
        "braking_s": t - t_lit,
        "miss": float(np.linalg.norm(rel - np.dot(rel, upv) * upv)),
        "v_down": float(-np.dot(v, upv)),
        "v_side": float(np.linalg.norm(v - np.dot(v, upv) * upv)),
        "fuel_used_dv": isp * G0 * math.log(m0 / m),
        "clearance": clear_min,
        "fuel_out": m <= dry,
    }


CASES = {
    "lander": {},
    "low TWR": dict(thrust=15.0, m0=4.0, dry=2.0),
    "min throttle 20%": dict(thrust=20.0, m0=4.0, dry=2.0, min_thr=0.2),
    "2 km off track": dict(cross=2000.0),
    "start 12 km up": dict(alt0=12000.0),
    "slow turning": dict(slew=6.0),
    "first flight: 256 km orbit, site 1813 m up": dict(alt0=6800.0, apo=256000.0, site_elev=1813.0),
    "ridge on approach": dict(terrain=wall),
    "slow loop, laggy throttle, slow turning, ridge":
        dict(ctrl_dt=0.2, thr_rate=1.0, slew=5.0, terrain=wall),
}


@pytest.mark.parametrize("case", CASES.values(), ids=CASES.keys())
def test_lands_softly_on_target(case):
    res = fly(**case)
    assert not res["fuel_out"]
    assert res["miss"] < 10
    assert 0 < res["v_down"] < 2.5
    assert res["v_side"] < 1
    assert res["clearance"] > 50
    assert res["fuel_used_dv"] < 950


def test_braking_decel_leaves_time_to_fall():
    # Fast pass, high up: braking is slowed so the ship has time to fall the
    # height, counting that near orbital speed it hardly falls at all.
    v0, h_go, g, r = 570.0, 6000.0, 1.63, R + 6000.0
    t_brake = v0 / la_braking_decel(v0, h_go, 15.0, g, r)
    assert t_brake ** 2 * (g / 2 - v0 ** 2 / (4 * r)) >= h_go
    # Low and slow: limited by the thrust fraction instead.
    assert la_braking_decel(100.0, 10.0, 15.0, 1.63, R) == pytest.approx(0.6 * 15.0)


def test_random_approaches():
    """20 random approaches land_at could plan (periapsis 5-7 km above the
    site), with turn rates of 6-15°/s, slow loops and laggy throttles."""
    rng = random.Random(3)
    for _ in range(20):
        site = rng.choice([0.0, 1000.0, 1813.0, 3000.0])
        case = dict(slew=rng.uniform(6, 15), ctrl_dt=rng.choice([0.02, 0.1, 0.2]),
                    thr_rate=rng.choice([100.0, 2.0, 1.0]), cross=rng.uniform(0, 2000), site_elev=site,
                    alt0=site + rng.uniform(5000, 7000), apo=rng.choice([15000.0, 30000.0, 100000.0, 256000.0]))
        res = fly(**case)
        assert not res["fuel_out"], case
        assert res["miss"] < 10, (case, res)
        assert 0 < res["v_down"] < 2.5, (case, res)
        assert res["v_side"] < 1.5, (case, res)
        assert res["fuel_used_dv"] < 950, (case, res)
