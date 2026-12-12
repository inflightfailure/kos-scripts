// capture.ks - Capture into orbit on arrival: one burn at periapsis of the
// approach, planned as a maneuver node and flown by execute_maneuver.
//
// Usage (on the way in, before or after entering the destination's SOI):
//   RUN capture.                  // apoapsis at half the SOI radius: cheap and safe
//   RUNPATH("capture", 500000).   // apoapsis at 500 km
// A target apoapsis equal to the periapsis altitude captures straight into a
// circular orbit. Lower the orbit afterwards with ap-pe or circularize.

PARAMETER target_ap IS -1.

RUNONCEPATH("orbit_lib").
RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").

// === cap_main ===
FUNCTION cap_main {
  IF HASNODE {
    flog("Remove the existing maneuver nodes first.").
    RETURN.
  }

  // Still on the way: warp into the next SOI if it belongs to a body we are
  // falling into (a planet from the Sun, a moon from its planet).
  IF SHIP:ORBIT:HASNEXTPATCH {
    LOCAL next_body IS SHIP:ORBIT:NEXTPATCH:BODY.
    IF next_body:HASBODY AND next_body:BODY = SHIP:BODY {
      flog("Warping to the " + next_body:NAME + " SOI.").
      KUNIVERSE:TIMEWARP:WARPTO(TIME:SECONDS + SHIP:ORBIT:NEXTPATCHETA + 5).
      UNTIL SHIP:BODY = next_body {
        WAIT 1.
      }
      UNTIL KUNIVERSE:TIMEWARP:ISSETTLED AND KUNIVERSE:TIMEWARP:RATE = 1 {
        WAIT 0.5.
      }
    }
  }

  IF SHIP:ORBIT:ECCENTRICITY < 1 {
    flog("Already in a closed orbit around " + BODY:NAME + "; use ap-pe or circularize to change it.").
    RETURN.
  }
  IF SHIP:ORBIT:PERIAPSIS < 0 {
    flog("Periapsis is below the surface: correct the approach first.").
    RETURN.
  }
  IF BODY:ATM:EXISTS AND SHIP:ORBIT:PERIAPSIS < BODY:ATM:HEIGHT {
    flog("Periapsis is inside the atmosphere: raise it, or aerobrake instead.").
    RETURN.
  }

  LOCAL ap_alt IS target_ap.
  IF ap_alt < 0 {
    SET ap_alt TO BODY:SOIRADIUS / 2 - BODY:RADIUS.
  }
  SET ap_alt TO MIN(ap_alt, BODY:SOIRADIUS * 0.9 - BODY:RADIUS).

  IF SAS {
    SAS OFF.
  }
  LOCAL nd IS orbit_apsis_node("pe", ap_alt).
  flog("Capture burn at periapsis (" + ROUND(SHIP:ORBIT:PERIAPSIS / 1000, 1) + " km): " + ROUND(nd:DELTAV:MAG, 1) + " m/s for apoapsis " + ROUND(ap_alt / 1000) + " km.").
  execute_maneuver_node(nd).

  IF SHIP:ORBIT:ECCENTRICITY < 1 {
    flog("Captured. Pe " + ROUND(SHIP:ORBIT:PERIAPSIS / 1000, 1) + " km, Ap " + ROUND(SHIP:ORBIT:APOAPSIS / 1000, 1) + " km.").
  } ELSE {
    flog("Still hyperbolic after the burn (e = " + ROUND(SHIP:ORBIT:ECCENTRICITY, 3) + "). Out of fuel?").
  }
}

flog_start("capture").
cap_main().
