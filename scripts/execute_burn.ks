// execute_burn.ks
// execute_burn(node, last_stage): burn along a maneuver node until its delta-v
// is used up, staging when a stage burns out, down to stage last_stage.
// Steering must already be locked to the node; execute_maneuver_node does that.
//
// burn_time_for(dv, thrust, isp): how long a burn of dv takes across stages.

RUNONCEPATH("flightlog").

// === burn_time_for ===
// Seconds to burn dv m/s: the current stage from its engines (thrust in kN,
// combined Isp in s) and the ship's mass, later stages from stock KSP's
// per-stage delta-v and burn duration (assumed even within a stage).
// Returns LIST(seconds, lowest stage number the burn reaches, m/s the ship
// can't provide). If stock hasn't worked out this stage's delta-v, the current
// stage is assumed to cover the whole burn.
FUNCTION burn_time_for {
  PARAMETER dv, thrust, isp.
  LOCAL ve IS isp * 9.80665.
  LOCAL stage_dv IS STAGE:DELTAV:CURRENT.
  IF stage_dv <= 0 {
    SET stage_dv TO dv.
  }
  LOCAL part IS MIN(dv, stage_dv).
  LOCAL t IS SHIP:MASS * ve / thrust * (1 - CONSTANT:E ^ (-part / ve)).
  LOCAL left IS dv - part.
  LOCAL n IS STAGE:NUMBER - 1.
  UNTIL left <= 0.01 OR n < 0 {
    LOCAL sd IS SHIP:STAGEDELTAV(n).
    IF sd:CURRENT > 0 {
      LOCAL use IS MIN(left, sd:CURRENT).
      SET t TO t + sd:DURATION * use / sd:CURRENT.
      SET left TO left - use.
    }
    SET n TO n - 1.
  }
  RETURN LIST(t, n + 1, MAX(0, left)).
}

// === execute_burn ===
DECLARE FUNCTION execute_burn {
  PARAMETER burn_node.         // The maneuver node to execute
  PARAMETER last_stage IS -1.  // Lowest stage to stage down to; -1: don't stage

  LOCAL orig_dv IS burn_node:DELTAV.
  IF last_stage < 0 {
    SET last_stage TO STAGE:NUMBER.
  }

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

    // A stage burned out: stage (one stage per pass, so a decoupler-only stage
    // is followed by the engine stage), but not past the stages the burn needs.
    IF SHIP:AVAILABLETHRUST <= 0 {
      IF STAGE:NUMBER <= last_stage {
        flog("Out of thrust with " + ROUND(remaining_dv, 1) + " m/s left, and the burn wasn't planned to stage further. Stopping.").
        BREAK.
      }
      IF warp_rate > 1 {
        SET KUNIVERSE:TIMEWARP:WARP TO 0.
        SET warp_rate TO 1.
      }
      UNTIL STAGE:READY {
        WAIT 0.
      }
      flog("Stage " + STAGE:NUMBER + " out of thrust: staging.").
      STAGE.
      WAIT 0.5.
    }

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
