"""Python ports of the kOS math in scripts/, for offline testing.

Each port follows its .ks function line for line, using kOS conventions
(degree-based trig, C#-style MOD), so a bug in the kOS code shows up here too.
When you change one of these .ks functions, change its port the same way:

  time_at_true_anomaly, true_anomaly_at_time  scripts/true_anomaly.ks
  lambert_stumpff, lambert_solve, lambert_refine  scripts/lambert.ks
  ejection_burn_angle                          tp_place_ejection, scripts/transfer_planner.ks
  burn_time_for                                scripts/execute_burn.ks
  la_braking_decel, la_guidance, la_steer,     scripts/land_at.ks
  la_throttle
  bc_brake_speed, bc_thrust_vector,            scripts/brachistochrone.ks
  bc_guidance, bc_throttle, bc_time_to_flip,
  bc_estimate, bc_circ_guidance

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


# === land_at.ks: powered-descent guidance ===
# Constants as in land_at.ks's Tuning block.
LA_GATE = 50.0
LA_TOUCH = 1.5
LA_K_H = 0.6
LA_K_V = 0.15
LA_TAU = 1.5
LA_LEAD = 1.1
LA_FALL_MARGIN = 1.1


def VXCL(u, v):
    """kOS VXCL(u, v): v without its component along u."""
    return v - np.dot(v, u) / np.dot(u, u) * u


def MAG(v):
    return float(np.linalg.norm(v))


def NORMALIZED(v):
    n = MAG(v)
    return v / n if n > 0 else v * 0


def la_braking_decel(v_h, h_go, a_max, g, r):
    fall = max(0.05, g / 2 - v_h ** 2 / (4 * r))
    t_brake = LA_FALL_MARGIN * math.sqrt(max(0, h_go) / fall)
    return min(LA_K_H * a_max, v_h / max(t_brake, 1))


def la_guidance(rel, upv, vel, h, a_max, g, st, clear_h):
    rel_h = VXCL(upv, rel)
    d = MAG(rel_h)
    v_v = np.dot(vel, upv)
    v_h = VXCL(upv, vel)
    a_hb = st["a_hb"]
    a_vb = LA_K_V * (a_max - g)
    dir_h = np.zeros(3)
    if d > 0.01:
        dir_h = rel_h / d
    if d < 30 and h < LA_GATE * 1.5:
        st["terminal"] = True
    v_h_des = np.zeros(3)
    v_v_des = 0
    ff = np.zeros(3)
    tau_h = LA_TAU
    if st["terminal"]:
        v_h_des = rel_h * 0.15
        if MAG(v_h_des) > 3:
            v_h_des = NORMALIZED(v_h_des) * 3
        v_v_des = -max(LA_TOUCH, min(5, h * 0.2))
        if (MAG(v_h) > 2 or d > 10) and h > 2 and h < LA_GATE:
            v_v_des = (LA_GATE - h) * 0.2
        tau_h = 3
    else:
        sp = math.sqrt(2 * a_hb * d)
        v_h_des = dir_h * sp
        ff = -dir_h * a_hb * max(0, min(1.5, np.dot(v_h, dir_h) / max(sp, 1)))
        t_go = max(3, 2 * d / max(MAG(v_h), 0.5))
        h_go = h - LA_GATE
        prof = -math.sqrt(2 * a_vb * max(0, h_go))
        v_v_des = min(0, max(-2 * h_go / t_go, prof))
        if clear_h < h - 20 and clear_h < 150 + v_v ** 2 / (2 * a_vb):
            v_v_des = max(v_v_des, min(10, (150 - clear_h) * 0.2))
    a = (v_h_des - v_h) / tau_h + upv * ((v_v_des - v_v) / LA_TAU + g) + ff
    if np.dot(a, upv) < 0:
        a = VXCL(upv, a)
    if st["terminal"]:
        a_up = np.dot(a, upv)
        a_hz = VXCL(upv, a)
        if MAG(a_hz) > 0.3 * a_up:
            a = upv * a_up + a_hz * (0.3 * a_up / MAG(a_hz))
    return a


def la_steer(a, upv, vel, h, g, a_max):
    a_up = np.dot(a, upv)
    a_hz = VXCL(upv, a)
    v_v = np.dot(vel, upv)
    need = 0
    if v_v < 0:
        need = v_v ** 2 / (2 * max(h, 10)) + g
    plan = LA_K_V * (a_max - g) + g
    urgency = min(1, max(0, (need / plan - 0.5) / 0.5))
    lean = g * max(0, 1 - MAG(a) / (0.25 * a_max))
    return NORMALIZED(a_hz + upv * max(a_up + lean, need * urgency))


def la_throttle(a, face_v, steer_dir, a_max, min_thr):
    if VANG(face_v, steer_dir) > 20:
        return min_thr
    return min(1, max(min_thr, np.dot(a, face_v) / a_max))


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


# === brachistochrone.ks ===
BC_K_B = 0.9      # braking at this fraction of the acceleration limit
BC_TAU = 5.0      # s, velocity-error time constant
BC_ALIGN = 20.0   # degrees off the thrust direction before throttling down
BC_ALIGN_CIRC = 20.0  # the same while circularizing
G0 = 9.80665


def DOT(a, b):
    return float(np.dot(a, b))


def bc_brake_speed(d_go, d_lead, a_b, mu, r_stop, d):
    """Closing speed from which braking at a_b stops d_go further on (at
    r_stop from the target's centre), after d_lead metres allowed for the
    flip, while the target's gravity (mu) pulls the ship in from d."""
    pull = mu * (1 / r_stop - 1 / max(d, r_stop))
    return math.sqrt(max(0.0, 2 * a_b * max(0.0, d_go - d_lead) - 2 * pull))


def bc_thrust_vector(f, g, a_lim):
    """Thrust acceleration giving the ship acceleration f against relative
    gravity g, at most a_lim: gravity is cancelled first and f scaled to fit."""
    want = f - g
    if MAG(want) <= a_lim:
        return want
    ff = DOT(f, f)
    fg = DOT(f, g)
    disc = fg * fg - ff * (DOT(g, g) - a_lim * a_lim)
    if ff < 1e-12 or disc < 0:
        return NORMALIZED(want) * a_lim
    k = (fg + math.sqrt(disc)) / ff
    if k < 0:
        return NORMALIZED(want) * a_lim
    return k * f - g


def bc_guidance(x, u, g_rel, a_lim, r_stop, mu, t_turn, st):
    """Thrust acceleration vector. x, u: ship position and velocity relative
    to the target; g_rel: gravity on the ship minus gravity on the target;
    mu: the target's gravitational parameter.
    t_turn: seconds the flip takes. Before the flip the braking curve allows
    for flying t_turn seconds at the current speed; after it, that allowance
    shrinks with the square of the speed, so the curve doesn't jump.
    st: dict with "flipped" (latched), "d_go", "s", "v_s" written back."""
    d = MAG(x)
    xh = x / d
    d_go = max(0.0, d - r_stop)
    s = -DOT(u, xh)
    a_b = BC_K_B * a_lim
    s_pos = max(0.0, s)
    d_lead = s_pos * t_turn
    if st["flipped"]:
        d_lead = t_turn * s_pos * min(1.0, s_pos / st["s_flip"])
    v_s = bc_brake_speed(d_go, d_lead, a_b, mu, r_stop, d)
    v_des = -xh * v_s
    ff = xh * a_b * min(1.0, max(0.0, s) / max(v_s, 1.0))
    f = (v_des - u) / BC_TAU + ff
    thrust = bc_thrust_vector(f, g_rel, a_lim)
    if not st["flipped"] and DOT(thrust, xh) > 0 and s > 0.5 * v_s:
        st["flipped"] = True
        st["s_flip"] = max(s, 1.0)
    st["d_go"] = d_go
    st["s"] = s
    st["v_s"] = v_s
    return thrust


def bc_throttle(face_v, thrust, a_full, min_thr, align):
    """Throttle for thrust acceleration vector thrust; a_full is the
    acceleration at full throttle. Minimum throttle while more than align
    degrees off."""
    if MAG(thrust) < 1e-6 or VANG(face_v, thrust) > align:
        return min_thr
    return min(1.0, max(min_thr, DOT(face_v, thrust) / a_full))


def bc_time_to_flip(d_go, s, a, a_b):
    """Seconds of full acceleration a until closing speed s meets the braking
    curve sqrt(2 a_b d_go)."""
    qa = a * (a + a_b)
    qb = 2 * s * (a + a_b)
    qc = s * s - 2 * a_b * d_go
    if qc >= 0:
        return 0.0
    return (-qb + math.sqrt(qb * qb - 4 * qa * qc)) / (2 * qa)


def bc_estimate(dist, a):
    """LIST(delta-v, time, peak speed) for a rest-to-rest trip of dist with
    acceleration a and braking at BC_K_B * a."""
    v_peak = math.sqrt(2 * BC_K_B * a * dist / (1 + BC_K_B))
    return [2 * v_peak, v_peak / a + v_peak / (BC_K_B * a), v_peak]



def bc_circ_guidance(x, u, g_rel, a_lim, mu, east):
    """Thrust acceleration vector from near rest to a circular orbit heading
    east at the current radius, and the velocity error left (m/s)."""
    r = MAG(x)
    rh = x / r
    v_des = east * math.sqrt(mu / r)
    u_t = MAG(VXCL(rh, u))
    f = (v_des - u) / BC_TAU - rh * (u_t * u_t / r)
    return bc_thrust_vector(f, g_rel, a_lim), MAG(v_des - u)
