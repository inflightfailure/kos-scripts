// ap-pe.ks - Change periapsis or apoapsis with one burn, then execute it.
//
// Usage:
//   RUNPATH("ap-pe", "pe", 80000).  // burn at apoapsis to set periapsis to 80 km
//   RUNPATH("ap-pe", "ap", 250000). // burn at periapsis to set apoapsis to 250 km
// Altitudes are in meters above sea level. To fly a node you planned by hand,
// use RUN maneuver.

PARAMETER mode IS "", target_alt IS 0.

RUNONCEPATH("orbit_lib").
RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").

// === appe_main ===
FUNCTION appe_main {
  LOCAL which IS mode:TOLOWER().
  IF which <> "pe" AND which <> "ap" {
    flog("Give pe or ap and an altitude in meters; see the top of ap-pe.ks.").
    RETURN.
  }
  IF HASNODE {
    flog("Remove the existing maneuver nodes first.").
    RETURN.
  }
  IF which = "pe" AND SHIP:ORBIT:ECCENTRICITY >= 1 {
    flog("No apoapsis on a hyperbolic orbit; run capture first.").
    RETURN.
  }
  IF target_alt < 0 {
    flog("Target altitude is below sea level.").
    RETURN.
  }
  IF BODY:ATM:EXISTS AND target_alt < BODY:ATM:HEIGHT {
    flog("Note: " + ROUND(target_alt / 1000, 1) + " km is inside the atmosphere (top " + ROUND(BODY:ATM:HEIGHT / 1000) + " km).").
  }

  // Setting periapsis burns at apoapsis, and the other way round.
  LOCAL burn_at IS "pe".
  IF which = "pe" {
    SET burn_at TO "ap".
  }
  LOCAL nd IS orbit_apsis_node(burn_at, target_alt).
  flog("Node to set " + which + " to " + ROUND(target_alt / 1000, 1) + " km: " + ROUND(nd:DELTAV:MAG, 1) + " m/s.").
  execute_maneuver_node(nd).
  flog("Done. Pe " + ROUND(SHIP:ORBIT:PERIAPSIS / 1000, 1) + " km, Ap " + ROUND(SHIP:ORBIT:APOAPSIS / 1000, 1) + " km.").
}

flog_start("ap-pe " + mode + " " + target_alt).
appe_main().
