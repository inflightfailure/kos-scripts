// orbit_lib.ks
// Small orbital helpers shared by several scripts. Each one ADDs the node it
// makes and returns it, so the caller can execute_maneuver_node() it.

RUNONCEPATH("flightlog").

// === orbit_rel_pos ===
// Position of obj (a vessel or body orbiting central) relative to central at
// universal time ut. KSP predicts a future position as the orbited body's
// position NOW plus the predicted offset, so subtract central:POSITION, not
// POSITIONAT(central, ut): that is where central itself will have moved to,
// and the difference is off by central's own travel (9 km/s for Kerbin).
FUNCTION orbit_rel_pos {
  PARAMETER obj, ut, central.
  RETURN POSITIONAT(obj, ut) - central:POSITION.
}

// === orbit_node_from_vector ===
// Node at universal time ut whose burn equals dv_vec (a raw-frame vector, e.g.
// a velocity difference from VELOCITYAT). ut must be in the current SOI.
FUNCTION orbit_node_from_vector {
  PARAMETER ut, dv_vec.

  LOCAL vel IS VELOCITYAT(SHIP, ut):ORBIT.
  LOCAL pos IS orbit_rel_pos(SHIP, ut, SHIP:BODY).
  LOCAL pro IS vel:NORMALIZED.
  LOCAL nrm IS VCRS(vel, pos):NORMALIZED.
  LOCAL rad IS VCRS(nrm, pro).
  LOCAL r_c IS VDOT(dv_vec, rad).
  LOCAL n_c IS VDOT(dv_vec, nrm).
  LOCAL p_c IS VDOT(dv_vec, pro).

  // NODE() takes (time, radial, normal, prograde).
  LOCAL nd IS NODE(ut, r_c, n_c, p_c).
  ADD nd.

  // KSP's frame is left-handed, so check the node really points along dv_vec
  // and flip the radial/normal signs if it doesn't.
  IF dv_vec:MAG > 0.01 {
    FOR signs IN LIST(LIST(1, -1), LIST(-1, 1), LIST(-1, -1)) {
      IF VANG(nd:DELTAV, dv_vec) < 1 {
        BREAK.
      }
      SET nd:RADIALOUT TO r_c * signs[0].
      SET nd:NORMAL TO n_c * signs[1].
    }
    IF VANG(nd:DELTAV, dv_vec) >= 1 {
      flog("WARNING: node is " + ROUND(VANG(nd:DELTAV, dv_vec), 1) + "° off the requested burn.").
    }
  }
  RETURN nd.
}

// === orbit_apsis_node ===
// Burn at the next apoapsis ("ap") or periapsis ("pe") so that the opposite
// apsis ends up at target_alt (meters above sea level). Burning at an apsis
// with target_alt equal to that apsis's altitude circularizes.
FUNCTION orbit_apsis_node {
  PARAMETER burn_at, target_alt.

  LOCAL ut IS 0.
  LOCAL r_burn IS 0.
  IF burn_at = "ap" {
    SET ut TO TIME:SECONDS + ETA:APOAPSIS.
    SET r_burn TO SHIP:ORBIT:APOAPSIS + BODY:RADIUS.
  } ELSE {
    SET ut TO TIME:SECONDS + ETA:PERIAPSIS.
    SET r_burn TO SHIP:ORBIT:PERIAPSIS + BODY:RADIUS.
  }
  LOCAL r_other IS target_alt + BODY:RADIUS.

  // Vis-viva: speed at r_burn now, and on the orbit through r_burn and r_other.
  LOCAL v_now IS SQRT(BODY:MU * (2 / r_burn - 1 / SHIP:ORBIT:SEMIMAJORAXIS)).
  LOCAL v_new IS SQRT(BODY:MU * (2 / r_burn - 2 / (r_burn + r_other))).

  LOCAL nd IS NODE(ut, 0, 0, v_new - v_now).
  ADD nd.
  RETURN nd.
}

// === orbit_circularize_node ===
// Circularize at the next apoapsis ("ap") or periapsis ("pe").
FUNCTION orbit_circularize_node {
  PARAMETER burn_at.
  IF burn_at = "ap" {
    RETURN orbit_apsis_node("ap", SHIP:ORBIT:APOAPSIS).
  }
  RETURN orbit_apsis_node("pe", SHIP:ORBIT:PERIAPSIS).
}
