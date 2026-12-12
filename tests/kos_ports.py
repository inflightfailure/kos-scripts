"""Python ports of the kOS math in scripts/, for offline testing.

Each port follows its .ks function line for line, using kOS conventions
(degree-based trig, C#-style MOD), so a bug in the kOS code shows up here too.
When you change one of these .ks functions, change its port the same way:

  time_at_true_anomaly, true_anomaly_at_time  scripts/true_anomaly.ks
  lambert_stumpff, lambert_solve, lambert_refine  scripts/lambert.ks
  ejection_burn_angle                          tp_place_ejection, scripts/transfer_planner.ks
  burn_time_for                                scripts/execute_burn.ks

The vectors are numpy arrays. kOS's VCRS is left-handed (KSP's frame); the
tests run with both handednesses where it matters.
"""

import math

import numpy as np

# === kOS built-ins ===
RADTODEG = 180 / math.pi
DEGTORAD = math.pi / 180


def SIN(deg):
    return math.sin(deg * DEGTORAD)


def COS(deg):
    return math.cos(deg * DEGTORAD)


def ARCCOS(x):
    return math.acos(x) * RADTODEG


def ARCTAN2(y, x):
    return math.atan2(y, x) * RADTODEG


def MOD(a, b):
    """kOS MOD is C#'s %: the result has the sign of a."""
    return math.fmod(a, b)


def VANG(a, b):
    c = np.dot(a, b) / (np.linalg.norm(a) * np.linalg.norm(b))
    return math.acos(max(-1.0, min(1.0, c))) * RADTODEG


def VCRS_RIGHT(a, b):
    return np.cross(a, b)


def VCRS_LEFT(a, b):
    return -np.cross(a, b)


VCRS = VCRS_RIGHT


# === true_anomaly.ks ===
# The ORBIT structure is passed as plain numbers: ecc, sma, epoch, mean
# anomaly at epoch (degrees). `now` stands in for TIME:SECONDS.

def time_at_true_anomaly(true_anomaly_deg, ecc, sma, t0, m0_deg, mu_val, now):
    ta = MOD(true_anomaly_deg, 360)
    if ta < 0:
        ta += 360
    ecc_anom_deg = ARCCOS((ecc + COS(ta)) / (1 + ecc * COS(ta)))
    if ta > 180:
        ecc_anom_deg = 360 - ecc_anom_deg
    mean_anom_deg = ecc_anom_deg - ecc * SIN(ecc_anom_deg) * RADTODEG
    n_deg = math.sqrt(mu_val / sma ** 3) * RADTODEG
    m_now = m0_deg + n_deg * (now - t0)
    delta_m = MOD(mean_anom_deg - m_now, 360)
    if delta_m < 0:
        delta_m += 360
    return now + delta_m / n_deg


def true_anomaly_at_time(desired_ut, ecc, sma, t0, m0_deg, mu_val):
    n_deg = math.sqrt(mu_val / sma ** 3) * RADTODEG
    m_deg = MOD(m0_deg + n_deg * (desired_ut - t0), 360)
    if m_deg < 0:
        m_deg += 360
    m_rad = m_deg * DEGTORAD
    e_rad = m_rad
    if ecc >= 0.8:
        e_rad = math.pi
    delta = 1
    iterations = 0
    while not (abs(delta) < 1e-8 or iterations >= 50):
        e_deg = e_rad * RADTODEG
        delta = (e_rad - ecc * SIN(e_deg) - m_rad) / (1 - ecc * COS(e_deg))
        e_rad -= delta
        iterations += 1
    ecc_anom_deg = e_rad * RADTODEG
    ta = ARCTAN2(math.sqrt(1 - ecc ** 2) * SIN(ecc_anom_deg), COS(ecc_anom_deg) - ecc)
    if ta < 0:
        ta += 360
    return ta


# === lambert.ks ===

def lambert_stumpff(z):
    if z > 1e-6:
        sz = math.sqrt(z)
        sz_deg = sz * RADTODEG
        return (1 - COS(sz_deg)) / z, (sz - SIN(sz_deg)) / sz ** 3
    if z < -1e-6:
        sz = math.sqrt(-z)
        ex = math.e ** sz
        cosh_sz = (ex + 1 / ex) / 2
        sinh_sz = (ex - 1 / ex) / 2
        return (cosh_sz - 1) / (-z), (sinh_sz - sz) / sz ** 3
    return 1 / 2 - z / 24, 1 / 6 - z / 120


def lambert_solve(r1, r2, tof, mu, h_ref, vcrs=VCRS):
    """Returns (v_depart, v_arrive), or None where the kOS code returns LIST()."""
    r1m = np.linalg.norm(r1)
    r2m = np.linalg.norm(r2)
    dtheta = VANG(r1, r2)
    if np.dot(vcrs(r1, r2), h_ref) < 0:
        dtheta = 360 - dtheta
    a_param = SIN(dtheta) * math.sqrt(r1m * r2m / (1 - COS(dtheta)))
    if abs(a_param) < 1e-9 * (r1m + r2m):
        return None

    lo = -4 * math.pi ** 2
    hi = 4 * math.pi ** 2
    sqrt_mu = math.sqrt(mu)
    y = 0
    t = 0
    iterations = 0
    while iterations < 100:
        z = (lo + hi) / 2
        c, s = lambert_stumpff(z)
        y = r1m + r2m + a_param * (z * s - 1) / math.sqrt(c)
        if y < 0:
            t = -1
        else:
            chi = math.sqrt(y / c)
            t = (chi ** 3 * s + a_param * math.sqrt(y)) / sqrt_mu
        if abs(t - tof) < tof * 1e-7:
            break
        if t < tof:
            lo = z
        else:
            hi = z
        iterations += 1
    if y <= 0 or abs(t - tof) > tof * 1e-4:
        return None

    f = 1 - y / r1m
    g = a_param * math.sqrt(y / mu)
    gdot = 1 - y / r2m
    return (r2 - r1 * f) / g, (r2 * gdot - r1) / g


def lambert_refine(cost_fn, t_dep, tof, d_dep, d_tof, min_dep, min_tof):
    """Returns (t_dep, tof, cost_fn result). cost_fn returns a list, cost first."""
    best_ev = cost_fn(t_dep, tof)
    for _ in range(12):
        moved = False
        for delta in ((d_dep, 0), (-d_dep, 0), (0, d_tof), (0, -d_tof)):
            try_dep = t_dep + delta[0]
            try_tof = tof + delta[1]
            if try_dep > min_dep and try_tof > min_tof:
                ev = cost_fn(try_dep, try_tof)
                if ev[0] >= 0 and (best_ev[0] < 0 or ev[0] < best_ev[0]):
                    t_dep, tof, best_ev = try_dep, try_tof, ev
                    moved = True
        if not moved:
            d_dep /= 2
            d_tof /= 2
    return t_dep, tof, best_ev


# === transfer_planner.ks: tp_place_ejection ===
# The geometry of the first burn estimate, before the POSITIONAT refinement
# (which only corrects for a slightly eccentric parking orbit).

def ejection_burn_angle(r_now, v_now, v_inf_vec, sma, mu, vcrs=VCRS):
    """Degrees to coast along the orbit before the prograde ejection burn."""
    h = vcrs(r_now, v_now)
    sense = 1
    if np.dot(vcrs(h, r_now), v_now) < 0:
        sense = -1
    h_hat = h / np.linalg.norm(h)
    x_dir = v_inf_vec - np.dot(v_inf_vec, h_hat) * h_hat  # VXCL(h, v_inf_vec)
    x_dir /= np.linalg.norm(x_dir)
    y_dir = vcrs(h, x_dir)
    y_dir = y_dir / np.linalg.norm(y_dir) * sense

    v_inf = np.linalg.norm(v_inf_vec)
    ecc_h = 1 + sma * v_inf ** 2 / mu
    nu_inf = ARCCOS(-1 / ecc_h)
    p_dir = x_dir * COS(nu_inf) - y_dir * SIN(nu_inf)

    r_hat = r_now / np.linalg.norm(r_now)
    q_hat = vcrs(h, r_hat)
    q_hat = q_hat / np.linalg.norm(q_hat) * sense
    phi = ARCTAN2(np.dot(p_dir, q_hat), np.dot(p_dir, r_hat))
    if phi < 0:
        phi += 360
    return phi


# === execute_burn.ks: burn_time_for ===
# The ship's state is passed in: mass (t), the current stage's number and stock
# delta-v, and stage_data[n] = (stock delta-v, stock duration) for stage n.

def burn_time_for(dv, thrust, isp, mass, stage_number, stage_dv, stage_data):
    ve = isp * 9.80665
    if stage_dv <= 0:
        stage_dv = dv
    part = min(dv, stage_dv)
    t = mass * ve / thrust * (1 - math.e ** (-part / ve))
    left = dv - part
    n = stage_number - 1
    while not (left <= 0.01 or n < 0):
        sd_dv, sd_duration = stage_data.get(n, (0, 0))
        if sd_dv > 0:
            use = min(left, sd_dv)
            t += sd_duration * use / sd_dv
            left -= use
        n -= 1
    return t, n + 1, max(0, left)


# === Reference propagator ===
# Independent of the code under test: plain RK4 on two-body gravity, run on
# many cases at once. r, v: arrays of shape (n, 3); duration: shape (n,).

def propagate(r, v, mu, duration, steps):
    h = (np.asarray(duration, dtype=float) / steps)[:, None]
    r = np.array(r, dtype=float)
    v = np.array(v, dtype=float)

    def acc(p):
        return -mu * p / np.linalg.norm(p, axis=1, keepdims=True) ** 3

    for _ in range(steps):
        k1r, k1v = v, acc(r)
        k2r, k2v = v + h / 2 * k1v, acc(r + h / 2 * k1r)
        k3r, k3v = v + h / 2 * k2v, acc(r + h / 2 * k2r)
        k4r, k4v = v + h * k3v, acc(r + h * k3r)
        r = r + h / 6 * (k1r + 2 * k2r + 2 * k3r + k4r)
        v = v + h / 6 * (k1v + 2 * k2v + 2 * k3v + k4v)
    return r, v
