// lambert.ks
// Lambert's problem: the orbit that goes from position r1 to position r2 in a
// given time. Universal-variable formulation (Curtis, algorithm 5.2) solved by
// bisection, which always converges for single-revolution transfers.
//
// kOS trig works in degrees, but the Stumpff functions need radians, so
// angles are converted explicitly. kOS has no EXP/SINH/COSH: E ^ x is used.
//
// Usage:
//   RUNONCEPATH("lambert").
//   LOCAL sol IS lambert_solve(r1, r2, tof, BODY:MU, VCRS(r1, v_now)).
//   IF sol:LENGTH > 0 { LOCAL v_depart IS sol[0]. LOCAL v_arrive IS sol[1]. }
//
// lambert_scan and lambert_refine search departure and flight times for the
// cheapest transfer; the caller supplies the cost as a function delegate.

// === lambert_stumpff ===
// Stumpff functions C(z) and S(z), returned as LIST(C, S).
FUNCTION lambert_stumpff {
  PARAMETER z.
  IF z > 1e-6 {
    LOCAL sz IS SQRT(z).
    LOCAL sz_deg IS sz * CONSTANT:RADTODEG.
    RETURN LIST((1 - COS(sz_deg)) / z, (sz - SIN(sz_deg)) / sz ^ 3).
  } ELSE IF z < -1e-6 {
    LOCAL sz IS SQRT(-z).
    LOCAL ex IS CONSTANT:E ^ sz.
    LOCAL cosh_sz IS (ex + 1 / ex) / 2.
    LOCAL sinh_sz IS (ex - 1 / ex) / 2.
    RETURN LIST((cosh_sz - 1) / (-z), (sinh_sz - sz) / sz ^ 3).
  }
  RETURN LIST(1 / 2 - z / 24, 1 / 6 - z / 120). // series near zero
}

// === lambert_solve ===
// r1, r2: position vectors relative to the central body (same frame).
// tof:    time of flight in seconds.
// mu:     gravitational parameter of the central body.
// h_ref:  a vector along the desired orbit normal, e.g. VCRS(r1, v1) of the
//         departing object; picks the transfer that goes the same way round.
// Returns LIST(v_depart, v_arrive), or an empty LIST if there is no solution
// (e.g. r1 and r2 exactly opposite, where the transfer plane is undefined).
FUNCTION lambert_solve {
  PARAMETER r1, r2, tof, mu, h_ref.

  LOCAL r1m IS r1:MAG.
  LOCAL r2m IS r2:MAG.
  LOCAL dtheta IS VANG(r1, r2).
  IF VDOT(VCRS(r1, r2), h_ref) < 0 {
    SET dtheta TO 360 - dtheta.
  }
  LOCAL a_param IS SIN(dtheta) * SQRT(r1m * r2m / (1 - COS(dtheta))).
  IF ABS(a_param) < 1e-9 * (r1m + r2m) {
    RETURN LIST().
  }

  // Bisect on z: time of flight grows with z for single-revolution transfers.
  LOCAL lo IS -4 * CONSTANT:PI ^ 2.
  LOCAL hi IS 4 * CONSTANT:PI ^ 2.
  LOCAL sqrt_mu IS SQRT(mu).
  LOCAL y IS 0.
  LOCAL t IS 0.
  LOCAL iter IS 0.
  UNTIL iter >= 100 {
    LOCAL z IS (lo + hi) / 2.
    LOCAL cs IS lambert_stumpff(z).
    SET y TO r1m + r2m + a_param * (z * cs[1] - 1) / SQRT(cs[0]).
    IF y < 0 {
      SET t TO -1. // z too small for this geometry
    } ELSE {
      LOCAL chi IS SQRT(y / cs[0]).
      SET t TO (chi ^ 3 * cs[1] + a_param * SQRT(y)) / sqrt_mu.
    }
    IF ABS(t - tof) < tof * 1e-7 {
      BREAK.
    }
    IF t < tof {
      SET lo TO z.
    } ELSE {
      SET hi TO z.
    }
    SET iter TO iter + 1.
  }
  IF y <= 0 OR ABS(t - tof) > tof * 1e-4 {
    RETURN LIST().
  }

  // Lagrange coefficients give the velocities at both ends.
  LOCAL f IS 1 - y / r1m.
  LOCAL g IS a_param * SQRT(y / mu).
  LOCAL gdot IS 1 - y / r2m.
  RETURN LIST((r2 - r1 * f) / g, (r2 * gdot - r1) / g).
}

// === lambert_scan ===
// Evaluate cost_fn on a grid: departures t0 + i * dep_step (i < dep_steps),
// flight times tof0 + j * tof_step (j < tof_steps).
// cost_fn: delegate taking (t_dep, tof) and returning a LIST whose first item
// is the cost, or -1 when there is no transfer.
// Returns LIST(cost, t_dep, tof) for every point that has a transfer.
FUNCTION lambert_scan {
  PARAMETER cost_fn, t0, dep_step, dep_steps, tof0, tof_step, tof_steps.
  LOCAL results IS LIST().
  FROM { LOCAL i IS 0. } UNTIL i >= dep_steps STEP { SET i TO i + 1. } DO {
    PRINT "  scanning " + ROUND(100 * i / dep_steps) + "%   " AT (0, TERMINAL:HEIGHT - 2).
    FROM { LOCAL j IS 0. } UNTIL j >= tof_steps STEP { SET j TO j + 1. } DO {
      LOCAL t_dep IS t0 + i * dep_step.
      LOCAL tof IS tof0 + j * tof_step.
      LOCAL ev IS cost_fn:CALL(t_dep, tof).
      IF ev[0] >= 0 {
        results:ADD(LIST(ev[0], t_dep, tof)).
      }
    }
  }
  RETURN results.
}

// === lambert_refine ===
// Pattern search from (t_dep, tof): try the four neighbours d_dep and d_tof
// away, move to the cheapest improvement, halve the steps when none is
// cheaper; 12 rounds. Departures stay after min_dep (a UT), flight times
// above min_tof. cost_fn as for lambert_scan.
// Returns LIST(t_dep, tof, cost_fn's result there).
FUNCTION lambert_refine {
  PARAMETER cost_fn, t_dep, tof, d_dep, d_tof, min_dep, min_tof.
  LOCAL best_ev IS cost_fn:CALL(t_dep, tof).
  FROM { LOCAL n IS 0. } UNTIL n >= 12 STEP { SET n TO n + 1. } DO {
    LOCAL moved IS FALSE.
    FOR delta IN LIST(LIST(d_dep, 0), LIST(-d_dep, 0), LIST(0, d_tof), LIST(0, -d_tof)) {
      LOCAL try_dep IS t_dep + delta[0].
      LOCAL try_tof IS tof + delta[1].
      IF try_dep > min_dep AND try_tof > min_tof {
        LOCAL ev IS cost_fn:CALL(try_dep, try_tof).
        IF ev[0] >= 0 AND (best_ev[0] < 0 OR ev[0] < best_ev[0]) {
          SET t_dep TO try_dep.
          SET tof TO try_tof.
          SET best_ev TO ev.
          SET moved TO TRUE.
        }
      }
    }
    IF NOT moved {
      SET d_dep TO d_dep / 2.
      SET d_tof TO d_tof / 2.
    }
  }
  RETURN LIST(t_dep, tof, best_ev).
}
