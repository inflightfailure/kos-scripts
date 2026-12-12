"""brachistochrone.ks: the flip-and-burn guidance, flown in a simulation.

Patched conics as KSP does them: the ship feels only the gravity of the body
whose sphere of influence it is in, and moves with that body. Bodies follow
circular orbits. The ship turns at a limited rate, the guidance runs every
ctrl_dt seconds as a kOS loop would, and during the long cruise legs the
heading is held (as SAS holds it in thrust warp) until the guidance wants it
moved by more than BC_REAIM degrees.

The ship is a Kerbstein-drive torch ship (15,000 kN, Isp 500,000 s).
"""

import math

import numpy as np
import pytest

from kos_ports import (BC_ALIGN, BC_ALIGN_CIRC, BC_K_B, G0, MAG, NORMALIZED, VANG, VXCL, bc_circ_guidance, bc_estimate,
                       bc_guidance, bc_throttle, bc_time_to_flip, bc_thrust_vector)

BC_REAIM = 3.0  # degrees, as bc_reaim in brachistochrone.ks

# name: (parent, mu, radius, soi, orbit radius, phase at t=0 in degrees)
STOCK = {
    "Sun": (None, 1.1723328e18, 261600000.0, math.inf, 0.0, 0.0),
    "Kerbin": ("Sun", 3.5316e12, 600000.0, 84159286.0, 13599840256.0, 0.0),
    "Mun": ("Kerbin", 6.5138398e10, 200000.0, 2429559.0, 12000000.0, 0.0),
    "Duna": ("Sun", 3.0136321e11, 320000.0, 47921949.0, 20726155264.0, 0.0),
    "Jool": ("Sun", 2.82528e14, 6000000.0, 2455985200.0, 68773560320.0, 0.0),
    "Laythe": ("Jool", 1.962e12, 500000.0, 3723645.0, 27184000.0, 0.0),
}


class System:
    def __init__(self, phases, root):
        self.b = {k: list(v) for k, v in STOCK.items()}
        for k, ph in phases.items():
            self.b[k][5] = ph
        self.root = root

    def mu(self, n):
        return self.b[n][1]

    def parent(self, n):
        return self.b[n][0] if n != self.root else None

    def rel_pos(self, n, t):
        """Position relative to its parent."""
        par, _, _, _, r, ph = self.b[n]
        w = math.sqrt(self.mu(par) / r ** 3)
        a = math.radians(ph) + w * t
        return np.array([r * math.cos(a), r * math.sin(a), 0.0])

    def rel_vel(self, n, t):
        par, _, _, _, r, ph = self.b[n]
        w = math.sqrt(self.mu(par) / r ** 3)
        a = math.radians(ph) + w * t
        return np.array([-r * w * math.sin(a), r * w * math.cos(a), 0.0])

    def pos(self, n, t):
        p = self.parent(n)
        return np.zeros(3) if p is None else self.rel_pos(n, t) + self.pos(p, t)

    def vel(self, n, t):
        p = self.parent(n)
        return np.zeros(3) if p is None else self.rel_vel(n, t) + self.vel(p, t)

    def acc(self, n, t):
        """Acceleration of body n (gravity of its parent, plus the parent's)."""
        p = self.parent(n)
        if p is None:
            return np.zeros(3)
        r = self.rel_pos(n, t)
        return -self.mu(p) * r / MAG(r) ** 3 + self.acc(p, t)

    def soi_body(self, x, t):
        """Deepest body whose sphere of influence holds position x."""
        best = self.root
        changed = True
        while changed:
            changed = False
            for n, v in self.b.items():
                if self.parent(n) == best and MAG(x - self.pos(n, t)) < v[3]:
                    best = n
                    changed = True
                    break
        return best

    def ship_acc(self, x, t):
        """Gravity on a ship at x: its SOI body's pull plus that body's own acceleration."""
        b = self.soi_body(x, t)
        r = x - self.pos(b, t)
        return -self.mu(b) * r / MAG(r) ** 3 + self.acc(b, t), b


def fly(system, start_body, target, start_alt, a_lim_g=1.0, alt_ahead=40.0, thrust=15000.0,
        m0=600.0, isp=500000.0, slew=3.0, ctrl_dt=0.1, t_turn=60.0, orbit_alt=None, max_t=4e5, trace=None):
    sy = system
    a_lim = a_lim_g * G0
    ve = isp * G0
    # Start in a circular equatorial orbit around start_body, alt_ahead degrees
    # past the line to the target, so the target is above the horizon.
    rb = sy.b[start_body][2] + start_alt
    to_t = NORMALIZED(sy.pos(target, 0) - sy.pos(start_body, 0))
    ang = math.atan2(to_t[1], to_t[0]) + math.radians(alt_ahead)
    up = np.array([math.cos(ang), math.sin(ang), 0.0])
    x = sy.pos(start_body, 0) + up * rb
    v = sy.vel(start_body, 0) + np.array([-up[1], up[0], 0.0]) * math.sqrt(sy.mu(start_body) / rb)
    mu_t, r_t = sy.mu(target), sy.b[target][2]
    if orbit_alt is None:
        orbit_alt = max(0.2 * r_t, math.sqrt(3 * mu_t / a_lim) - r_t)
    r_stop = r_t + orbit_alt
    face = NORMALIZED(sy.pos(target, 0) - x)
    m, t, dt = m0, 0.0, 0.1
    st = {"flipped": False}
    phase = "transfer"
    held = None          # heading held during a warp leg, or None
    thrust_cmd = np.zeros(3)
    thr = 0.0
    next_ctrl = 0.0
    flip_t = None
    t_circ = None
    dist0 = MAG(sy.pos(target, 0) - x) - r_stop
    while t < max_t:
        xt, vt = sy.pos(target, t), sy.vel(target, t)
        rel_x, rel_u = x - xt, v - vt
        g_ship, soi = sy.ship_acc(x, t)
        g_rel = g_ship - sy.acc(target, t)
        a_full = thrust / m
        if t >= next_ctrl:
            next_ctrl = t + ctrl_dt
            if phase == "transfer":
                thrust_cmd = bc_guidance(rel_x, rel_u, g_rel, a_lim, r_stop, mu_t, t_turn, st)
                if st["flipped"] and flip_t is None:
                    flip_t = t
                if not st["flipped"]:
                    t_ev = bc_time_to_flip(st["d_go"], st["s"], a_lim, BC_K_B * a_lim)
                else:
                    t_ev = st["s"] / (BC_K_B * a_lim)
                # Warp leg: hold the heading while far from the flip and the end.
                if held is None and t_ev > 300 and VANG(face, thrust_cmd) < 1 and soi != target:
                    held = face.copy()
                elif held is not None and (t_ev < 300 or VANG(held, thrust_cmd) > BC_REAIM or soi == target):
                    held = None
                if st["d_go"] < 1000 and MAG(rel_u) < 2:
                    phase = "circularize"
                    held = None
            if phase == "circularize":
                if t_circ is None:
                    t_circ = t
                east = NORMALIZED(VXCL(rel_x, np.array([-rel_x[1], rel_x[0], 0.0])))
                thrust_cmd, err = bc_circ_guidance(rel_x, rel_u, g_rel, a_lim, mu_t, east)
                if trace is not None and (len(trace) == 0 or t - trace[-1][-1] >= 5):
                    trace.append((round(t - t_circ), round(MAG(rel_x) - r_stop), round(float(np.dot(rel_u, rel_x) / MAG(rel_x)), 1),
                                  round(err, 1), round(VANG(face, thrust_cmd)), round(thr, 2), t))
                if err < 3 or t - t_circ > 1500:
                    break
            want = held if held is not None else thrust_cmd
            if MAG(want) > 1e-9:
                ang_err = VANG(face, want)
                step = slew * ctrl_dt
                if ang_err <= step:
                    face = NORMALIZED(want)
                else:
                    # Turn toward want by step degrees.
                    perp = NORMALIZED(VXCL(face, want)) if MAG(VXCL(face, want)) > 1e-9 else NORMALIZED(np.cross(face, [0, 0, 1.0]))
                    face = NORMALIZED(face * math.cos(math.radians(step)) + perp * math.sin(math.radians(step)))
            if held is not None:
                thr = min(1.0, a_lim / a_full)
            else:
                thr = bc_throttle(face, thrust_cmd, a_full, 0.01, BC_ALIGN_CIRC if phase == "circularize" else BC_ALIGN)
        acc_thrust = face * thr * a_full
        # Fine steps near bodies or events, coarse in cruise.
        near = MAG(x - sy.pos(soi, t)) < 5e7 if soi != sy.root else False
        dt = 0.05 if (near or held is None) else 2.0
        v = v + (g_ship + acc_thrust) * dt
        x = x + v * dt
        m -= thrust * thr / ve * dt
        t += dt
        if MAG(x - sy.pos(soi, t)) < sy.b[soi][2]:
            return {"crashed": soi, "t": t}
    rel_x = x - sy.pos(target, t)
    rel_u = v - sy.vel(target, t)
    r = MAG(rel_x)
    v_rad = float(np.dot(rel_u, rel_x / r))
    v_circ = math.sqrt(mu_t / r)
    est = bc_estimate(dist0, a_lim)
    return {"t": t, "phase": phase, "r_err": r - r_stop, "v_rad": v_rad,
            "v_tan_err": MAG(VXCL(rel_x, rel_u)) - v_circ, "dv": ve * math.log(m0 / m),
            "est_dv": est[0], "est_t": est[1], "flip_t": flip_t, "crashed": None,
            "circ_s": None if t_circ is None else t - t_circ}


CASES = {
    "Mun from LKO, 1 g": dict(phases={}, root="Kerbin", start_body="Kerbin", target="Mun", start_alt=100000.0),
    "Mun from LKO, 1 g, slow turning": dict(phases={}, root="Kerbin", start_body="Kerbin", target="Mun",
                                            start_alt=100000.0, slew=1.0, t_turn=200.0),
    "Mun from high orbit, 0.3 g": dict(phases={}, root="Kerbin", start_body="Kerbin", target="Mun",
                                       start_alt=3000000.0, a_lim_g=0.3, alt_ahead=60.0),
    "Duna, 1 g": dict(phases={"Duna": 10.0}, root="Sun", start_body="Kerbin", target="Duna", start_alt=100000.0),
    "Laythe, 1 g": dict(phases={"Jool": 15.0, "Laythe": 120.0}, root="Sun", start_body="Kerbin", target="Laythe",
                        start_alt=100000.0),
}


@pytest.mark.parametrize("name", CASES)
def test_arrives_in_orbit(name):
    case = dict(CASES[name])
    system = System(case.pop("phases"), case.pop("root"))
    res = fly(system, **case)
    assert res["crashed"] is None, res
    assert res["phase"] == "circularize", res
    assert abs(res["r_err"]) < 20000, res
    assert abs(res["v_rad"]) < 5, res
    assert abs(res["v_tan_err"]) < 5, res
    # Within 25% of the straight-line estimate (escape, the start's orbital
    # velocity and the target's motion come on top) and no faster than it.
    assert res["dv"] < 1.25 * res["est_dv"], res
    assert res["t"] < 1.3 * res["est_t"] + 600, res


def test_estimate_matches_formula():
    # With braking at the full acceleration it's the textbook brachistochrone.
    d, a = 7.13e9, G0
    dv, t, v_peak = bc_estimate(d, a)
    assert dv == pytest.approx(2 * math.sqrt(d * a) * math.sqrt(2 * BC_K_B / (1 + BC_K_B)))
    assert v_peak == pytest.approx(dv / 2)
    assert t > 2 * math.sqrt(d / a)


def test_thrust_vector_cancels_gravity_first():
    g = np.array([0.0, -7.0, 0.0])
    f = np.array([1000.0, 0.0, 0.0])
    a = bc_thrust_vector(f, g, 9.8)
    assert MAG(a) == pytest.approx(9.8)
    net = a + g
    assert abs(net[1]) < 1e-9 and net[0] > 0
    # Gravity stronger than the engine: thrust straight against what's wanted.
    a2 = bc_thrust_vector(f, np.array([0.0, -20.0, 0.0]), 9.8)
    assert MAG(a2) == pytest.approx(9.8)


def test_time_to_flip():
    # At rest, D away: flipping where accelerating at a meets braking at a_b.
    a, a_b, d = 10.0, 9.0, 1e7
    t = bc_time_to_flip(d, 0.0, a, a_b)
    assert 0.5 * a * t ** 2 == pytest.approx(d * a_b / (a + a_b))
    assert bc_time_to_flip(d, 1e6, a, a_b) == 0.0
