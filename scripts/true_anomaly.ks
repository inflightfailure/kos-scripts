// true_anomaly.ks
//
// Convert between true anomaly and time for an elliptical orbit (ecc < 1).
//
// kOS trig functions (SIN, COS, ARCCOS, ARCTAN2) take and return DEGREES,
// while Kepler's equation needs radians, so the conversions below are explicit.
//
// Example usage:
//   RUNONCEPATH("true_anomaly").
//   LOCAL ta IS true_anomaly_at_time(NEXTNODE:TIME, SHIP:ORBIT, BODY:MU).
//   LOCAL next_pass_ut IS time_at_true_anomaly(ta, SHIP:ORBIT, BODY:MU).

// === time_at_true_anomaly ===
// Returns the next UT (after now) at which the orbit reaches the given true anomaly.
DECLARE FUNCTION time_at_true_anomaly {
  PARAMETER true_anomaly_deg. // Desired angle from periapsis, degrees
  PARAMETER orbit_struct.     // ORBIT structure to analyze (e.g. SHIP:ORBIT)
  PARAMETER mu_val.           // Gravitational parameter of the body (e.g. BODY:MU)

  LOCAL ecc IS orbit_struct:ECCENTRICITY.
  LOCAL sma IS orbit_struct:SEMIMAJORAXIS.
  LOCAL t0 IS orbit_struct:EPOCH.
  LOCAL m0_deg IS orbit_struct:MEANANOMALYATEPOCH.

  // True anomaly -> eccentric anomaly. ARCCOS only covers 0-180 degrees,
  // so mirror the result for the outbound half of the orbit.
  LOCAL ta IS MOD(true_anomaly_deg, 360).
  IF ta < 0 { SET ta TO ta + 360. }
  LOCAL ecc_anom_deg IS ARCCOS((ecc + COS(ta)) / (1 + ecc * COS(ta))).
  IF ta > 180 { SET ecc_anom_deg TO 360 - ecc_anom_deg. }

  // Kepler's equation M = E - e*sin(E); the e*sin(E) term is in radians.
  LOCAL mean_anom_deg IS ecc_anom_deg - ecc * SIN(ecc_anom_deg) * CONSTANT:RADTODEG.

  // Mean motion, degrees per second.
  LOCAL n_deg IS SQRT(mu_val / sma ^ 3) * CONSTANT:RADTODEG.

  // Mean anomaly now, then how far it still has to advance.
  LOCAL now IS TIME:SECONDS.
  LOCAL m_now IS m0_deg + n_deg * (now - t0).
  LOCAL delta_m IS MOD(mean_anom_deg - m_now, 360).
  IF delta_m < 0 { SET delta_m TO delta_m + 360. }

  RETURN now + delta_m / n_deg.
}

// === true_anomaly_at_time ===
// Returns the true anomaly (degrees, 0-360) the orbit will have at the given UT.
DECLARE FUNCTION true_anomaly_at_time {
  PARAMETER desired_ut.   // UT to evaluate
  PARAMETER orbit_struct. // e.g. SHIP:ORBIT
  PARAMETER mu_val.       // e.g. BODY:MU

  LOCAL ecc IS orbit_struct:ECCENTRICITY.
  LOCAL sma IS orbit_struct:SEMIMAJORAXIS.
  LOCAL t0 IS orbit_struct:EPOCH.
  LOCAL m0_deg IS orbit_struct:MEANANOMALYATEPOCH.

  // Mean anomaly at the desired UT, in radians.
  LOCAL n_deg IS SQRT(mu_val / sma ^ 3) * CONSTANT:RADTODEG.
  LOCAL m_deg IS MOD(m0_deg + n_deg * (desired_ut - t0), 360).
  IF m_deg < 0 { SET m_deg TO m_deg + 360. }
  LOCAL m_rad IS m_deg * CONSTANT:DEGTORAD.

  // Solve Kepler's equation M = E - e*sin(E) for E (radians) by Newton's method.
  LOCAL e_rad IS m_rad.
  IF ecc >= 0.8 { SET e_rad TO CONSTANT:PI. }
  LOCAL delta IS 1.
  LOCAL iter IS 0.
  LOCAL max_iter IS 50.
  UNTIL ABS(delta) < 1e-8 OR iter >= max_iter {
    LOCAL e_deg IS e_rad * CONSTANT:RADTODEG.
    SET delta TO (e_rad - ecc * SIN(e_deg) - m_rad) / (1 - ecc * COS(e_deg)).
    SET e_rad TO e_rad - delta.
    SET iter TO iter + 1.
  }
  IF iter >= max_iter {
    PRINT "WARNING: Kepler's equation did not converge (ecc=" + ROUND(ecc, 4) + ").".
  }

  // Eccentric anomaly -> true anomaly.
  LOCAL ecc_anom_deg IS e_rad * CONSTANT:RADTODEG.
  LOCAL ta IS ARCTAN2(SQRT(1 - ecc ^ 2) * SIN(ecc_anom_deg), COS(ecc_anom_deg) - ecc).
  IF ta < 0 { SET ta TO ta + 360. }
  RETURN ta.
}
