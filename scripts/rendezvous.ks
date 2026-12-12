// rendezvous.ks - Meet a target vessel orbiting the same body and stop
// next to it, ready for dock.ks.
//
// Usage: target a vessel (or one of its docking ports), then
//   RUN rendezvous.
//   RUNPATH("rendezvous", 150).   // final distance in meters
//
// Steps:
//   1. Match planes, if they differ by more than 0.1°.
//   2. Intercept: scan departure times and flight times with a Lambert solver
//      for the cheapest burn that meets the target, and fly it.
//   3. Kill relative velocity at closest approach.
//   4. Close in with short burns until final_dist away and at rest.

PARAMETER final_dist IS 150.

RUNONCEPATH("lambert").
RUNONCEPATH("orbit_lib").
RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").

LOCAL tgt IS 0.

// === rdv_rel_pos ===
// Position relative to the SOI body at universal time ut.
FUNCTION rdv_rel_pos {
  PARAMETER what, ut.
  RETURN POSITIONAT(what, ut) - POSITIONAT(BODY, ut).
}

// === rdv_match_planes ===
FUNCTION rdv_match_planes {
  LOCAL h_ship IS VCRS(SHIP:POSITION - BODY:POSITION, SHIP:VELOCITY:ORBIT).
  LOCAL h_tgt IS VCRS(tgt:POSITION - BODY:POSITION, tgt:VELOCITY:ORBIT).
  LOCAL rel_inc IS VANG(h_ship, h_tgt).
  IF rel_inc < 0.1 {
    flog("Planes already match (" + ROUND(rel_inc, 2) + "°).").
    RETURN.
  }
  flog("Relative inclination " + ROUND(rel_inc, 2) + "°: matching planes.").

  // Find the next time we cross the target's plane: sample one orbit for a
  // sign change of our height above that plane, then bisect.
  LOCAL period IS SHIP:ORBIT:PERIOD.
  LOCAL t_a IS TIME:SECONDS + 120.
  LOCAL side_a IS VDOT(rdv_rel_pos(SHIP, t_a), h_tgt).
  LOCAL t_b IS t_a.
  FROM { LOCAL k IS 1. } UNTIL k > 72 STEP { SET k TO k + 1. } DO {
    SET t_b TO t_a + period / 72.
    LOCAL side_b IS VDOT(rdv_rel_pos(SHIP, t_b), h_tgt).
    IF side_a * side_b <= 0 {
      BREAK.
    }
    SET t_a TO t_b.
    SET side_a TO side_b.
  }
  FROM { LOCAL k IS 0. } UNTIL k >= 30 STEP { SET k TO k + 1. } DO {
    LOCAL t_m IS (t_a + t_b) / 2.
    LOCAL side_m IS VDOT(rdv_rel_pos(SHIP, t_m), h_tgt).
    IF side_a * side_m <= 0 {
      SET t_b TO t_m.
    } ELSE {
      SET t_a TO t_m.
      SET side_a TO side_m.
    }
  }

  // Turn the velocity into the target's plane, keeping its size.
  LOCAL t_node IS (t_a + t_b) / 2.
  LOCAL v_old IS VELOCITYAT(SHIP, t_node):ORBIT.
  LOCAL v_new IS VXCL(h_tgt, v_old):NORMALIZED * v_old:MAG.
  execute_maneuver_node(orbit_node_from_vector(t_node, v_new - v_old)).
}

// === rdv_evaluate ===
// LIST(total dv, departure burn vector) for leaving at t_dep and meeting the
// target tof later, or LIST(-1) if unsolvable.
FUNCTION rdv_evaluate {
  PARAMETER h_ref, t_dep, tof.
  LOCAL v_ship IS VELOCITYAT(SHIP, t_dep):ORBIT.
  LOCAL sol IS lambert_solve(rdv_rel_pos(SHIP, t_dep), rdv_rel_pos(tgt, t_dep + tof), tof, BODY:MU, h_ref).
  IF sol:LENGTH = 0 {
    RETURN LIST(-1).
  }
  LOCAL burn IS sol[0] - v_ship.
  LOCAL brake IS VELOCITYAT(tgt, t_dep + tof):ORBIT - sol[1].
  RETURN LIST(burn:MAG + brake:MAG, burn).
}

// === rdv_intercept ===
// Fly the cheapest intercept found; returns the planned arrival time.
FUNCTION rdv_intercept {
  LOCAL h_ref IS VCRS(SHIP:POSITION - BODY:POSITION, SHIP:VELOCITY:ORBIT).
  LOCAL t_ship IS SHIP:ORBIT:PERIOD.
  LOCAL t_tgt IS tgt:ORBIT:PERIOD.
  LOCAL window IS 3 * t_ship.
  IF ABS(1 / t_ship - 1 / t_tgt) > 1 / window {
    SET window TO 1 / ABS(1 / t_ship - 1 / t_tgt).
  }
  LOCAL t_avg IS (t_ship + t_tgt) / 2.
  LOCAL t0 IS TIME:SECONDS + 180.
  LOCAL dep_step IS window / 30.
  LOCAL tof_step IS t_avg * 0.15.

  flog("Scanning for an intercept...").
  LOCAL cost_fn IS rdv_evaluate@:BIND(h_ref).
  LOCAL results IS lambert_scan(cost_fn, t0, dep_step, 30, t_avg * 0.25, tof_step, 8).
  IF results:LENGTH = 0 {
    flog("No intercept found.").
    RETURN -1.
  }
  LOCAL start IS results[0].
  FOR res IN results {
    IF res[0] < start[0] {
      SET start TO res.
    }
  }
  LOCAL refined IS lambert_refine(cost_fn, start[1], start[2], dep_step / 2, tof_step / 2, TIME:SECONDS + 120, 60).
  LOCAL best_dep IS refined[0].
  LOCAL best_tof IS refined[1].
  LOCAL best IS refined[2].

  flog("Intercept: burn " + ROUND(best[1]:MAG, 1) + " m/s in " + ROUND(best_dep - TIME:SECONDS) + " s, arrive " + ROUND(best_tof) + " s later (" + ROUND(best[0], 1) + " m/s in total).").
  execute_maneuver_node(orbit_node_from_vector(best_dep, best[1])).
  RETURN best_dep + best_tof.
}

// === rdv_closest_approach ===
// Time of closest approach within half_width seconds of guess (golden section).
FUNCTION rdv_closest_approach {
  PARAMETER guess, half_width.
  LOCAL ratio IS (SQRT(5) - 1) / 2.
  LOCAL a IS MAX(TIME:SECONDS + 10, guess - half_width).
  LOCAL b IS guess + half_width.
  FROM { LOCAL k IS 0. } UNTIL k >= 40 STEP { SET k TO k + 1. } DO {
    LOCAL c IS b - ratio * (b - a).
    LOCAL d IS a + ratio * (b - a).
    LOCAL dist_c IS (POSITIONAT(SHIP, c) - POSITIONAT(tgt, c)):MAG.
    LOCAL dist_d IS (POSITIONAT(SHIP, d) - POSITIONAT(tgt, d)):MAG.
    IF dist_c < dist_d {
      SET b TO d.
    } ELSE {
      SET a TO c.
    }
  }
  RETURN (a + b) / 2.
}

// === rdv_close_in ===
// Short burns toward the target until final_dist away and at rest.
FUNCTION rdv_close_in {
  LOCAL steer_vec IS SHIP:FACING:VECTOR.
  LOCAL throttle_setting IS 0.
  LOCK STEERING TO steer_vec.
  LOCK THROTTLE TO throttle_setting.
  UNTIL FALSE {
    LOCAL rel_pos IS tgt:POSITION.
    LOCAL rel_vel IS SHIP:VELOCITY:ORBIT - tgt:VELOCITY:ORBIT.
    LOCAL dist IS rel_pos:MAG.
    IF dist < final_dist * 1.2 AND rel_vel:MAG < 0.2 {
      BREAK.
    }
    // Approach at up to 20 m/s, slowing to a stop at final_dist.
    LOCAL want_speed IS MAX(0, MIN(20, (dist - final_dist) / 30)).
    LOCAL dv IS rel_pos:NORMALIZED * want_speed - rel_vel.
    IF dv:MAG > 1 {
      SET steer_vec TO dv. // re-aim only for real corrections
    }
    LOCAL max_acc IS SHIP:AVAILABLETHRUST / SHIP:MASS.
    IF dv:MAG > 0.2 AND VANG(SHIP:FACING:VECTOR, dv) < 5 AND max_acc > 0 {
      SET throttle_setting TO MIN(1, dv:MAG / max_acc).
    } ELSE {
      SET throttle_setting TO 0.
    }
    PRINT "  distance " + ROUND(dist) + " m, relative speed " + ROUND(rel_vel:MAG, 1) + " m/s   " AT (0, TERMINAL:HEIGHT - 2).
    WAIT 0.
  }
  UNLOCK THROTTLE.
  SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.
  UNLOCK STEERING.
}

// === rdv_main ===
FUNCTION rdv_main {
  IF NOT HASTARGET {
    flog("Set a target vessel first.").
    RETURN.
  }
  SET tgt TO TARGET.
  IF NOT tgt:ISTYPE("Vessel") {
    SET tgt TO TARGET:SHIP. // a docking port or other part
  }
  IF tgt:BODY <> SHIP:BODY {
    flog(tgt:NAME + " orbits " + tgt:BODY:NAME + "; get into the same SOI first.").
    RETURN.
  }
  IF HASNODE {
    flog("Remove existing maneuver nodes first.").
    RETURN.
  }
  IF SHIP:AVAILABLETHRUST <= 0 {
    flog("No active engines. Aborting.").
    RETURN.
  }
  IF SAS {
    SAS OFF.
  }

  IF tgt:POSITION:MAG > 5000 {
    rdv_match_planes().
    LOCAL t_arrive IS rdv_intercept().
    IF t_arrive < 0 {
      RETURN.
    }
    LOCAL t_ca IS rdv_closest_approach(t_arrive, SHIP:ORBIT:PERIOD * 0.1).
    LOCAL miss IS (POSITIONAT(SHIP, t_ca) - POSITIONAT(tgt, t_ca)):MAG.
    flog("Closest approach " + ROUND(miss) + " m in " + ROUND(t_ca - TIME:SECONDS) + " s: matching velocity there.").
    LOCAL dv_vec IS VELOCITYAT(tgt, t_ca):ORBIT - VELOCITYAT(SHIP, t_ca):ORBIT.
    execute_maneuver_node(orbit_node_from_vector(t_ca, dv_vec)).
  }

  flog("Closing in to " + final_dist + " m.").
  rdv_close_in().
  flog("Rendezvous complete: " + ROUND(tgt:POSITION:MAG) + " m from " + tgt:NAME + ". Next: RUN dock.").
}

flog_start("rendezvous, final distance " + final_dist + " m").
LOCAL saved_ipu IS CONFIG:IPU.
SET CONFIG:IPU TO 2000. // the intercept scan runs a few hundred Lambert solves
rdv_main().
SET CONFIG:IPU TO saved_ipu.
