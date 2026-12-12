// execute_burn.ks
// execute_burn(node): burn along a maneuver node until its delta-v is used up.
// Steering must already be locked to the node; execute_maneuver_node does that.

RUNONCEPATH("flightlog").

DECLARE FUNCTION execute_burn {
  PARAMETER burn_node. // The maneuver node to execute

  LOCAL orig_dv IS burn_node:DELTAV.

  IF SHIP:AVAILABLETHRUST <= 0 {
    flog("No thrust available; burn skipped.").
    RETURN.
  }

  // Scale physics warp with burn duration.
  LOCAL max_acc IS SHIP:AVAILABLETHRUST / SHIP:MASS.
  LOCAL burn_time IS orig_dv:MAG / max_acc.
  LOCAL warp_rate IS 1.
  IF burn_time > 1800 {        // > 30 minutes
    SET warp_rate TO 4.        // Maximum physics warp
  } ELSE IF burn_time > 600 {  // > 10 minutes
    SET warp_rate TO 3.
  } ELSE IF burn_time > 180 {  // > 3 minutes
    SET warp_rate TO 2.
  }

  IF warp_rate > 1 {
    flog("Long burn detected (" + ROUND(burn_time / 60, 1) + " minutes).").
    flog("Enabling " + warp_rate + "x physics warp.").
    SET KUNIVERSE:TIMEWARP:MODE TO "PHYSICS".
    SET KUNIVERSE:TIMEWARP:WARP TO warp_rate.
    WAIT 1. // Allow physics to settle
  }

  LOCAL throttle_setting IS 1.
  LOCK THROTTLE TO throttle_setting.

  UNTIL burn_node:DELTAV:MAG < 0.1 {
    LOCAL remaining_dv IS burn_node:DELTAV:MAG.
    LOCAL remaining_fraction IS remaining_dv / orig_dv:MAG.

    // Drop out of warp for fine control near the end.
    IF warp_rate > 1 AND remaining_fraction < 0.1 {
      flog("Approaching burn completion, disabling warp.").
      SET KUNIVERSE:TIMEWARP:WARP TO 0.
      SET warp_rate TO 1.
      WAIT 1. // Allow physics to settle
    }

    // Out of warp, throttle so the remaining delta-v takes about a second.
    IF warp_rate = 1 {
      SET max_acc TO SHIP:AVAILABLETHRUST / SHIP:MASS.
      IF max_acc > 0 {
        SET throttle_setting TO MIN(1, MAX(0.05, remaining_dv / max_acc)).
      }
    }

    PRINT "Burn progress: " + ROUND((1 - remaining_fraction) * 100, 1) + "%   " AT (0, 12).
    PRINT "Remaining Δv: " + ROUND(remaining_dv, 1) + " m/s   " AT (0, 13).
    PRINT "Time warp: " + warp_rate + "x   " AT (0, 14).

    IF VDOT(orig_dv, burn_node:DELTAV) < 0 {
      flog("Node vector diverging. Terminating burn early.").
      BREAK.
    }

    WAIT 0.1.
  }

  // Cleanup: leave the throttle at zero when control returns to the pilot.
  SET KUNIVERSE:TIMEWARP:WARP TO 0.
  SET KUNIVERSE:TIMEWARP:MODE TO "RAILS".
  UNLOCK THROTTLE.
  SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.
}
