// circularize.ks - Circularize at apoapsis (default) or periapsis, after confirmation.
//
// Usage:
//   RUN circularize.               // burn at apoapsis
//   RUNPATH("circularize", "pe").  // burn at periapsis

PARAMETER where IS "ap".

RUNONCEPATH("orbit_lib").
RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").

LOCAL ecc_threshold IS 0.005. // Below this the orbit counts as circular

// === circ_main ===
FUNCTION circ_main {
  LOCAL burn_at IS where:TOLOWER().
  IF burn_at <> "pe" {
    SET burn_at TO "ap".
  }
  IF HASNODE {
    flog("Remove the existing maneuver nodes first.").
    RETURN.
  }
  IF SHIP:ORBIT:ECCENTRICITY >= 1 {
    flog("Orbit is hyperbolic; run capture first.").
    RETURN.
  }
  IF BODY:ATM:EXISTS AND SHIP:ORBIT:PERIAPSIS < BODY:ATM:HEIGHT AND burn_at = "pe" {
    flog("Periapsis is inside the atmosphere; circularize at apoapsis instead.").
    RETURN.
  }
  IF SHIP:ORBIT:ECCENTRICITY < ecc_threshold {
    flog("Orbit is already circular (e = " + ROUND(SHIP:ORBIT:ECCENTRICITY, 4) + ").").
    RETURN.
  }

  LOCAL circ_node IS orbit_circularize_node(burn_at).
  flog("Circularization burn: " + ROUND(circ_node:DELTAV:MAG, 1) + " m/s in " + ROUND(circ_node:ETA) + " s.").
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

flog_start("circularize at " + where).
circ_main().
