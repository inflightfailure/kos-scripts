// circularize.ks - Circularize at apoapsis (default) or periapsis, after confirmation.
//
// Usage:
//   RUN circularize.               // burn at apoapsis
//   RUNPATH("circularize", "pe").  // burn at periapsis

PARAMETER where IS "ap".

RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").
flog_start("circularize at " + where).

LOCAL ecc_threshold IS 0.005. // Below this the orbit counts as circular

IF SHIP:ORBIT:ECCENTRICITY >= 1 {
  flog("Orbit is hyperbolic; run capture first.").
} ELSE IF BODY:ATM:EXISTS AND SHIP:ORBIT:PERIAPSIS < BODY:ATM:HEIGHT AND where:TOLOWER() = "pe" {
  flog("Periapsis is inside the atmosphere; circularize at apoapsis instead.").
} ELSE IF SHIP:ORBIT:ECCENTRICITY < ecc_threshold {
  flog("Orbit is already circular (e = " + ROUND(SHIP:ORBIT:ECCENTRICITY, 4) + ").").
} ELSE {
  LOCAL node_time IS 0.
  LOCAL r IS 0.
  IF where:TOLOWER() = "pe" {
    SET node_time TO TIME:SECONDS + ETA:PERIAPSIS.
    SET r TO SHIP:ORBIT:PERIAPSIS + BODY:RADIUS.
  } ELSE {
    SET node_time TO TIME:SECONDS + ETA:APOAPSIS.
    SET r TO SHIP:ORBIT:APOAPSIS + BODY:RADIUS.
  }

  // Vis-viva: circular speed at r minus current speed at r.
  LOCAL v_circular IS SQRT(BODY:MU / r).
  LOCAL v_orbit IS SQRT(BODY:MU * (2 / r - 1 / SHIP:ORBIT:SEMIMAJORAXIS)).
  LOCAL circ_dv IS v_circular - v_orbit.

  LOCAL circ_node IS NODE(node_time, 0, 0, circ_dv).
  ADD circ_node.

  flog("Circularization burn: " + ROUND(circ_dv, 1) + " m/s in " + ROUND(node_time - TIME:SECONDS) + " s.").
  flog("Press Y to burn, any other key to cancel.").
  TERMINAL:INPUT:CLEAR().
  LOCAL answer IS TERMINAL:INPUT:GETCHAR().

  IF answer:TOUPPER() = "Y" {
    execute_maneuver_node(circ_node).
    flog("Circularization complete. e = " + ROUND(SHIP:ORBIT:ECCENTRICITY, 4)).
  } ELSE {
    REMOVE circ_node.
    flog("Burn cancelled; node removed.").
  }
}
