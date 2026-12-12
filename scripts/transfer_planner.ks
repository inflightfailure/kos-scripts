// transfer_planner.ks - Plan, and optionally fly, a transfer to another body.
//
// Usage:
//   RUNPATH("transfer_planner", "Duna").        // leave the node for you to check
//   RUNPATH("transfer_planner", "Duna", TRUE).  // plan and execute it
//
// Two cases, picked from where the ship is:
// * Ejection: the ship orbits a planet that shares a parent with the
//   destination (Kerbin -> Duna, Mun -> Minmus). Scans departure dates and
//   flight times with a Lambert solver, then puts a prograde ejection burn at
//   the point of the parking orbit that leaves in the right direction.
// * Direct: the ship orbits the destination's parent (a solar orbit after
//   spiral_out, or Kerbin orbit -> Mun). The Lambert burn is placed as is.
// Plan a correction burn once under way: the scan treats planets as points,
// and the ejection ignores the out-of-plane part of the departure.
//
// Remove other maneuver nodes first: predictions assume they get flown.

PARAMETER destination_name, execute IS FALSE.

RUNONCEPATH("lambert").
RUNONCEPATH("orbit_lib").
RUNONCEPATH("safe_dv").
RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").

LOCAL dest IS BODY(destination_name).
LOCAL here IS SHIP:BODY.
LOCAL mode IS "".
LOCAL central IS here.
LOCAL dep_obj IS SHIP.

// === tp_days ===
// Seconds as days of the game's calendar (6 h on Kerbin time).
FUNCTION tp_days {
  PARAMETER secs.
  RETURN ROUND(secs / (KUNIVERSE:HOURSPERDAY * 3600), 1) + " d".
}

// === tp_evaluate ===
// Cost of departing at t_dep with flight time tof:
// LIST(dv, v_inf_or_burn_vector, arrival_v_inf), or LIST(-1) if unsolvable.
FUNCTION tp_evaluate {
  PARAMETER t_dep, tof.

  LOCAL c_dep IS POSITIONAT(central, t_dep).
  LOCAL c_arr IS POSITIONAT(central, t_dep + tof).
  LOCAL r1 IS POSITIONAT(dep_obj, t_dep) - c_dep.
  LOCAL v_dep IS VELOCITYAT(dep_obj, t_dep):ORBIT.
  LOCAL r2 IS POSITIONAT(dest, t_dep + tof) - c_arr.
  LOCAL v_arr IS VELOCITYAT(dest, t_dep + tof):ORBIT.

  LOCAL sol IS lambert_solve(r1, r2, tof, central:MU, VCRS(r1, v_dep)).
  IF sol:LENGTH = 0 {
    RETURN LIST(-1).
  }
  LOCAL v_out IS sol[0] - v_dep.
  LOCAL v_in IS (sol[1] - v_arr):MAG.
  IF mode = "ejection" {
    // Burn from the parking orbit onto a hyperbola with this excess speed.
    LOCAL r_park IS SHIP:ORBIT:SEMIMAJORAXIS.
    LOCAL dv IS SQRT(v_out:SQRMAGNITUDE + 2 * here:MU / r_park) - SQRT(here:MU / r_park).
    RETURN LIST(dv, v_out, v_in).
  }
  RETURN LIST(v_out:MAG, v_out, v_in).
}

// === tp_place_ejection ===
// Prograde burn on the parking orbit, timed so the escape hyperbola leaves
// along v_inf_vec, on the pass nearest t_dep.
FUNCTION tp_place_ejection {
  PARAMETER t_dep, v_inf_vec.

  LOCAL r_now IS SHIP:POSITION - BODY:POSITION.
  LOCAL h IS VCRS(r_now, SHIP:VELOCITY:ORBIT).
  // Work in the orbit plane. sense makes "ahead" match the direction of motion
  // whatever the handedness of VCRS.
  LOCAL sense IS 1.
  IF VDOT(VCRS(h, r_now), SHIP:VELOCITY:ORBIT) < 0 {
    SET sense TO -1.
  }
  LOCAL x_dir IS VXCL(h, v_inf_vec):NORMALIZED.
  LOCAL y_dir IS VCRS(h, x_dir):NORMALIZED * sense.
  flog("Out-of-plane part of departure: " + ROUND(ABS(90 - VANG(h, v_inf_vec)), 1) + "° (ignored).").

  // The asymptote is nu_inf ahead of periapsis, so burn nu_inf before it.
  LOCAL v_inf IS v_inf_vec:MAG.
  LOCAL ecc_h IS 1 + SHIP:ORBIT:SEMIMAJORAXIS * v_inf ^ 2 / BODY:MU.
  LOCAL nu_inf IS ARCCOS(-1 / ecc_h).
  LOCAL p_dir IS x_dir * COS(nu_inf) - y_dir * SIN(nu_inf).

  // Angle still to travel to p_dir, converted to time on a near-circular orbit.
  LOCAL r_hat IS r_now:NORMALIZED.
  LOCAL q_hat IS VCRS(h, r_hat):NORMALIZED * sense.
  LOCAL phi IS ARCTAN2(VDOT(p_dir, q_hat), VDOT(p_dir, r_hat)).
  IF phi < 0 {
    SET phi TO phi + 360.
  }
  LOCAL period IS SHIP:ORBIT:PERIOD.
  LOCAL t_burn IS TIME:SECONDS + phi / 360 * period.
  SET t_burn TO t_burn + period * MAX(0, ROUND((t_dep - t_burn) / period)).
  IF t_burn < TIME:SECONDS + 120 {
    SET t_burn TO t_burn + period.
  }

  // Refine for eccentricity: step by the remaining angle at the local rate.
  FROM { LOCAL i IS 0. } UNTIL i >= 3 STEP { SET i TO i + 1. } DO {
    LOCAL rb IS POSITIONAT(SHIP, t_burn) - POSITIONAT(BODY, t_burn).
    LOCAL vb IS VELOCITYAT(SHIP, t_burn):ORBIT.
    LOCAL ahead IS VCRS(h, rb):NORMALIZED * sense.
    LOCAL err IS ARCTAN2(VDOT(p_dir, ahead), VDOT(p_dir, rb:NORMALIZED)).
    LOCAL rate IS VXCL(rb, vb):MAG / rb:MAG * CONSTANT:RADTODEG.
    SET t_burn TO t_burn + err / rate.
  }

  LOCAL r_burn IS (POSITIONAT(SHIP, t_burn) - POSITIONAT(BODY, t_burn)):MAG.
  LOCAL v_burn IS VELOCITYAT(SHIP, t_burn):ORBIT:MAG.
  LOCAL dv IS SQRT(v_inf ^ 2 + 2 * BODY:MU / r_burn) - v_burn.
  LOCAL nd IS NODE(t_burn, 0, 0, dv).
  ADD nd.

  // A later pass changes the direction only slightly; use one if this pass
  // runs into a moon on the way out.
  LOCAL tries IS 0.
  UNTIL safe_encounter_ok(nd:ORBIT, 10000) OR tries >= 3 {
    SET nd:TIME TO nd:TIME + period.
    SET tries TO tries + 1.
  }
  IF NOT safe_encounter_ok(nd:ORBIT, 10000) {
    flog("WARNING: the ejection passes close to " + nd:ORBIT:NEXTPATCH:BODY:NAME + ". Check it.").
  } ELSE IF NOT nd:ORBIT:HASNEXTPATCH {
    flog("WARNING: the ejection node does not escape " + BODY:NAME + ". Check it.").
  }
  RETURN nd.
}

// === tp_main ===
FUNCTION tp_main {
  IF NOT dest:HASBODY {
    flog("Pick a planet or moon as the destination.").
    RETURN.
  }
  IF dest:BODY = here {
    SET mode TO "direct".
    SET central TO here.
    SET dep_obj TO SHIP.
  } ELSE IF here:HASBODY AND here:BODY = dest:BODY {
    SET mode TO "ejection".
    SET central TO here:BODY.
    SET dep_obj TO here.
  } ELSE {
    flog("Can't plan from " + here:NAME + " to " + dest:NAME + ": get into orbit").
    flog("around " + dest:BODY:NAME + " or one of its other satellites first.").
    RETURN.
  }
  IF HASNODE {
    flog("Remove existing maneuver nodes first.").
    RETURN.
  }
  IF SHIP:ORBIT:ECCENTRICITY >= 1 {
    flog("Get into a closed orbit first.").
    RETURN.
  }
  IF mode = "ejection" AND SHIP:ORBIT:ECCENTRICITY > 0.05 {
    flog("Note: parking orbit is eccentric (e = " + ROUND(SHIP:ORBIT:ECCENTRICITY, 3) + "); the ejection estimate assumes a circle.").
  }

  // Search ranges: one synodic period of departures, flight times around Hohmann.
  LOCAL r_o IS dep_obj:ORBIT:SEMIMAJORAXIS.
  LOCAL r_d IS dest:ORBIT:SEMIMAJORAXIS.
  LOCAL t_o IS dep_obj:ORBIT:PERIOD.
  LOCAL t_d IS dest:ORBIT:PERIOD.
  LOCAL t_hohmann IS CONSTANT:PI * SQRT(((r_o + r_d) / 2) ^ 3 / central:MU).
  LOCAL window IS 3 * t_d.
  IF ABS(1 / t_o - 1 / t_d) > 1 / window {
    SET window TO 1 / ABS(1 / t_o - 1 / t_d).
  }
  LOCAL lead IS 300.
  IF mode = "ejection" {
    SET lead TO MAX(lead, SHIP:ORBIT:PERIOD).
  }
  LOCAL t0 IS TIME:SECONDS + lead.
  LOCAL dep_steps IS 36.
  LOCAL tof_steps IS 9.
  LOCAL dep_step IS window / dep_steps.
  LOCAL tof_step IS 0.1 * t_hohmann.

  flog("Scanning " + here:NAME + " -> " + dest:NAME + " (" + mode + ")...").
  LOCAL results IS LIST().
  FROM { LOCAL i IS 0. } UNTIL i >= dep_steps STEP { SET i TO i + 1. } DO {
    PRINT "  " + ROUND(100 * i / dep_steps) + "%   " AT (0, TERMINAL:HEIGHT - 2).
    FROM { LOCAL j IS 0. } UNTIL j >= tof_steps STEP { SET j TO j + 1. } DO {
      LOCAL t_dep IS t0 + i * dep_step.
      LOCAL tof IS t_hohmann * 0.6 + j * tof_step.
      LOCAL ev IS tp_evaluate(t_dep, tof).
      IF ev[0] >= 0 {
        results:ADD(LIST(ev[0], t_dep, tof)).
      }
    }
  }
  IF results:LENGTH = 0 {
    flog("No transfer found.").
    RETURN.
  }

  // Up to five cheapest options with clearly different departure dates.
  LOCAL options IS LIST().
  UNTIL options:LENGTH >= 5 {
    LOCAL best IS LIST().
    FOR res IN results {
      LOCAL distinct IS TRUE.
      FOR opt IN options {
        IF ABS(res[1] - opt[1]) < window / 6 {
          SET distinct TO FALSE.
        }
      }
      IF distinct AND (best:LENGTH = 0 OR res[0] < best[0]) {
        SET best TO res.
      }
    }
    IF best:LENGTH = 0 {
      BREAK.
    }
    options:ADD(best).
  }

  flog("------------------------------------------").
  FROM { LOCAL k IS 0. } UNTIL k >= options:LENGTH STEP { SET k TO k + 1. } DO {
    LOCAL opt IS options[k].
    flog((k + 1) + ") depart in " + tp_days(opt[1] - TIME:SECONDS) + ", fly " + tp_days(opt[2]) + ", Δv " + ROUND(opt[0]) + " m/s").
  }
  flog("------------------------------------------").
  flog("Press 1-" + options:LENGTH + " to choose (any other key: 1).").
  TERMINAL:INPUT:CLEAR().
  LOCAL key IS TERMINAL:INPUT:GETCHAR().
  LOCAL choice IS 0.
  FROM { LOCAL k IS 0. } UNTIL k >= options:LENGTH STEP { SET k TO k + 1. } DO {
    IF key = "" + (k + 1) {
      SET choice TO k.
    }
  }

  // Refine around the chosen option: try the four neighbours, halve the step
  // when none of them is better.
  LOCAL best_dep IS options[choice][1].
  LOCAL best_tof IS options[choice][2].
  LOCAL best_ev IS tp_evaluate(best_dep, best_tof).
  LOCAL d_dep IS dep_step / 2.
  LOCAL d_tof IS tof_step / 2.
  FROM { LOCAL n IS 0. } UNTIL n >= 12 STEP { SET n TO n + 1. } DO {
    LOCAL moved IS FALSE.
    FOR delta IN LIST(LIST(d_dep, 0), LIST(-d_dep, 0), LIST(0, d_tof), LIST(0, -d_tof)) {
      LOCAL try_dep IS best_dep + delta[0].
      LOCAL try_tof IS best_tof + delta[1].
      IF try_dep > TIME:SECONDS + lead / 2 AND try_tof > 0 {
        LOCAL ev IS tp_evaluate(try_dep, try_tof).
        IF ev[0] >= 0 AND ev[0] < best_ev[0] {
          SET best_dep TO try_dep.
          SET best_tof TO try_tof.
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

  flog("Best: depart in " + tp_days(best_dep - TIME:SECONDS) + ", fly " + tp_days(best_tof) + ", Δv " + ROUND(best_ev[0], 1) + " m/s.").
  LOCAL r_cap IS dest:RADIUS * 1.2.
  IF dest:ATM:EXISTS {
    SET r_cap TO dest:RADIUS + dest:ATM:HEIGHT + 10000.
  }
  LOCAL capture_dv IS SQRT(best_ev[2] ^ 2 + 2 * dest:MU / r_cap) - SQRT(dest:MU / r_cap).
  flog("Arrival: " + ROUND(best_ev[2]) + " m/s excess speed; about " + ROUND(capture_dv) + " m/s to capture into low orbit.").

  LOCAL transfer_node IS 0.
  IF mode = "ejection" {
    SET transfer_node TO tp_place_ejection(best_dep, best_ev[1]).
  } ELSE {
    SET transfer_node TO orbit_node_from_vector(best_dep, best_ev[1]).
  }
  flog("Transfer node: " + ROUND(transfer_node:DELTAV:MAG, 1) + " m/s in " + tp_days(transfer_node:TIME - TIME:SECONDS) + ".").

  IF execute {
    execute_maneuver_node(transfer_node).
    flog("Transfer burn done. Plan a correction burn once clear of " + here:NAME + ".").
  } ELSE {
    flog("Check the node in map view, then RUN maneuver.").
  }
}

flog_start("transfer_planner to " + destination_name).
LOCAL saved_ipu IS CONFIG:IPU.
SET CONFIG:IPU TO 2000. // the scan runs a few hundred Lambert solves
tp_main().
SET CONFIG:IPU TO saved_ipu.
