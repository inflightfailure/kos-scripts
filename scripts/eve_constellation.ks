// eve_constellation.ks - Deploy relay satellites evenly spaced in one
// circular orbit (written for Eve, works around any body).
//
// Craft: a carrier with the kOS CPU, engine and fuel, holding the satellites
// so that each STAGE releases one satellite and nothing else. The CPU must be
// on the carrier, not on a satellite: the carrier flies the whole sequence.
//
// Usage (in orbit around the body):
//   RUN eve_constellation.                     // 3 satellites at 1000 km
//   RUNPATH("eve_constellation", 1500000, 4).
//
// How: circularize at the target altitude and release satellite 1. Then, for
// each next one, fly one phasing orbit whose period is (n-1)/n of the target
// period (or (n+1)/n if that would dip too low), come back to the same point,
// circularize and release. Satellites trail each other by 360/n degrees.
// The released satellites coast; trim their periods yourself if they drift.

PARAMETER target_alt IS 1000000, sat_count IS 3.

RUNONCEPATH("orbit_lib").
RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").

// === eve_fly ===
// Execute a node, moving it one orbit later if it's too close to fly.
FUNCTION eve_fly {
  PARAMETER nd.
  IF nd:ETA < 60 {
    SET nd:TIME TO nd:TIME + SHIP:ORBIT:PERIOD.
  }
  execute_maneuver_node(nd).
}

// === eve_release ===
FUNCTION eve_release {
  PARAMETER n.
  flog("Releasing satellite " + n + " of " + sat_count + ".").
  WAIT UNTIL STAGE:READY.
  STAGE.
  WAIT 5. // let it drift clear before the next burn
}

// === eve_report ===
// List the vessels in the target orbit and their spacing.
FUNCTION eve_report {
  LOCAL target_sma IS BODY:RADIUS + target_alt.
  LOCAL r_ref IS SHIP:POSITION - BODY:POSITION.
  LOCAL h IS VCRS(r_ref, SHIP:VELOCITY:ORBIT).
  LOCAL sense IS 1.
  IF VDOT(VCRS(h, r_ref), SHIP:VELOCITY:ORBIT) < 0 {
    SET sense TO -1.
  }
  LOCAL all_vessels IS LIST().
  LIST TARGETS IN all_vessels.
  flog("Vessels in the " + ROUND(target_alt / 1000) + " km orbit (angle ahead of the carrier):").
  FOR v IN all_vessels {
    IF v:BODY = BODY AND ABS(v:ORBIT:SEMIMAJORAXIS - target_sma) < 0.02 * target_sma {
      LOCAL r_v IS v:POSITION - BODY:POSITION.
      LOCAL ang IS ARCTAN2(VDOT(r_v, VCRS(h, r_ref):NORMALIZED * sense), VDOT(r_v, r_ref:NORMALIZED)).
      IF ang < 0 {
        SET ang TO ang + 360.
      }
      flog("  " + v:NAME + ": " + ROUND(ang, 1) + "°, period " + ROUND(v:ORBIT:PERIOD) + " s").
    }
  }
}

// === eve_main ===
FUNCTION eve_main {
  IF SHIP:ORBIT:ECCENTRICITY >= 1 OR HASNODE OR SHIP:AVAILABLETHRUST <= 0 {
    flog("Need a closed orbit, no maneuver nodes and an active engine.").
    RETURN.
  }
  IF sat_count < 2 {
    flog("Need at least 2 satellites.").
    RETURN.
  }
  LOCAL r_target IS BODY:RADIUS + target_alt.
  LOCAL min_alt IS 10000.
  IF BODY:ATM:EXISTS {
    SET min_alt TO BODY:ATM:HEIGHT + 10000.
  }
  IF SAS {
    SAS OFF.
  }
  flog("Constellation of " + sat_count + " at " + ROUND(target_alt / 1000) + " km around " + BODY:NAME + ".").

  // 1. Circular orbit at the target altitude: set apoapsis (or periapsis) at
  //    the target from the other apsis, then circularize there.
  LOCAL tol IS 0.005 * r_target.
  IF ABS(SHIP:ORBIT:APOAPSIS - target_alt) > tol AND ABS(SHIP:ORBIT:PERIAPSIS - target_alt) > tol {
    eve_fly(orbit_apsis_node("pe", target_alt)).
  }
  IF ABS(SHIP:ORBIT:APOAPSIS - target_alt) > tol OR ABS(SHIP:ORBIT:PERIAPSIS - target_alt) > tol {
    IF ABS(SHIP:ORBIT:APOAPSIS - target_alt) < ABS(SHIP:ORBIT:PERIAPSIS - target_alt) {
      eve_fly(orbit_circularize_node("ap")).
    } ELSE {
      eve_fly(orbit_circularize_node("pe")).
    }
  }

  // 2. Pick the phasing orbit: faster and lower if it stays clear of the
  //    atmosphere, otherwise slower and higher.
  LOCAL period IS 2 * CONSTANT:PI * SQRT(r_target ^ 3 / BODY:MU).
  LOCAL ratio IS (sat_count - 1) / sat_count.
  LOCAL phase_sma IS (BODY:MU * (ratio * period / (2 * CONSTANT:PI)) ^ 2) ^ (1 / 3).
  LOCAL low IS 2 * phase_sma - r_target - BODY:RADIUS > min_alt.
  IF NOT low {
    SET ratio TO (sat_count + 1) / sat_count.
    SET phase_sma TO (BODY:MU * (ratio * period / (2 * CONSTANT:PI)) ^ 2) ^ (1 / 3).
    IF 2 * phase_sma - r_target > BODY:SOIRADIUS * 0.9 {
      flog("No phasing orbit fits between the atmosphere and the SOI edge.").
      RETURN.
    }
  }
  flog("Phasing orbit: " + ROUND(ratio * period) + " s (" + ROUND(ratio, 3) + " of the target period).").

  // 3. Release, phase, circularize, release...
  FROM { LOCAL i IS 1. } UNTIL i > sat_count STEP { SET i TO i + 1. } DO {
    eve_release(i).
    IF i < sat_count {
      LOCAL r_now IS (SHIP:POSITION - BODY:POSITION):MAG.
      LOCAL v_now IS SHIP:VELOCITY:ORBIT:MAG.
      LOCAL v_phase IS SQRT(BODY:MU * (2 / r_now - 1 / phase_sma)).
      LOCAL phase_node IS NODE(TIME:SECONDS + 60, 0, 0, v_phase - v_now).
      ADD phase_node.
      execute_maneuver_node(phase_node).
      // One phasing orbit later we're back at this point, which is the
      // phasing orbit's apoapsis (low) or periapsis (high).
      IF low {
        eve_fly(orbit_apsis_node("ap", target_alt)).
      } ELSE {
        eve_fly(orbit_apsis_node("pe", target_alt)).
      }
    }
  }

  flog("All " + sat_count + " satellites released.").
  eve_report().
}

flog_start("eve_constellation, " + sat_count + " satellites at " + ROUND(target_alt / 1000) + " km").
eve_main().
