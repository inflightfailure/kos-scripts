// safe_dv.ks
// Limits for burns that must not escape the SOI or run into a moon.

// === safe_boost_dv ===
// Prograde delta-v at periapsis that raises apoapsis to max_ap_alt (meters
// above sea level), capped at dv_cap. Returns 0 if apoapsis is already higher.
FUNCTION safe_boost_dv {
  PARAMETER dv_cap, max_ap_alt.

  LOCAL r_pe IS SHIP:ORBIT:PERIAPSIS + BODY:RADIUS.
  LOCAL r_ap IS max_ap_alt + BODY:RADIUS.
  LOCAL v_now IS SQRT(BODY:MU * (2 / r_pe - 1 / SHIP:ORBIT:SEMIMAJORAXIS)).
  LOCAL v_target IS SQRT(BODY:MU * (2 / r_pe - 2 / (r_pe + r_ap))).
  RETURN MAX(0, MIN(dv_cap, v_target - v_now)).
}

// === safe_encounter_ok ===
// False if test_orbit's next patch is an encounter (moon, or planet when in a
// solar orbit) whose periapsis is below min_pe or inside the atmosphere.
// Escaping to the parent body counts as safe.
FUNCTION safe_encounter_ok {
  PARAMETER test_orbit, min_pe.

  IF NOT test_orbit:HASNEXTPATCH {
    RETURN TRUE.
  }
  LOCAL nxt IS test_orbit:NEXTPATCH.
  IF test_orbit:BODY:HASBODY AND nxt:BODY = test_orbit:BODY:BODY {
    RETURN TRUE.
  }
  LOCAL min_alt IS min_pe.
  IF nxt:BODY:ATM:EXISTS {
    SET min_alt TO MAX(min_alt, nxt:BODY:ATM:HEIGHT + 10000).
  }
  RETURN nxt:PERIAPSIS > min_alt.
}
