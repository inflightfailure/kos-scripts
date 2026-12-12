// execute_burn.ks
// execute_burn(node, last_stage): burn along a maneuver node until its delta-v
// is used up, staging when a stage burns out, down to stage last_stage.
// Steering must already be locked to the node; execute_maneuver_node does that.
//
// burn_time_for(dv, thrust, isp): how long a burn of dv takes across stages.
// burn_engine_info(): thrust, minimum thrust, exhaust velocity and ignitions of
// the active engines.
//
// Real Fuels: with limited ignitions and ullage simulation on (RealSettings.cfg),
// each engine start uses one of a fixed number of ignitions, and fails if the
// propellant isn't settled. kOS reads both (Engine:IGNITIONS, :FUELSTABILITY);
// burn_ullage_* push the ship forward with RCS to settle the propellant before
// an engine is lit. Stock engines report unlimited ignitions and stable fuel.

RUNONCEPATH("flightlog").

// RCS state before burn_ullage_start turned RCS on ("unset" when it hasn't).
GLOBAL burn_rcs_was IS "unset".

// === burn_firing_engines ===
// Engines that are active and can produce thrust now.
FUNCTION burn_firing_engines {
  LOCAL firing IS LIST().
  FOR eng IN SHIP:ENGINES {
    IF eng:AVAILABLETHRUST > 0 AND NOT eng:FLAMEOUT {
      firing:ADD(eng).
    }
  }
  RETURN firing.
}

// === burn_ignitions_left ===
// Real Fuels ignitions an engine has left, or -1 if unlimited or not Real Fuels.
FUNCTION burn_ignitions_left {
  PARAMETER eng.
  RETURN eng:IGNITIONS.
}

// === burn_propellant_ok ===
// TRUE if the engine's propellant is settled enough to light reliably (Real
// Fuels' "Stable" or better). Stock engines always report 1.
FUNCTION burn_propellant_ok {
  PARAMETER eng.
  RETURN eng:FUELSTABILITY >= 0.95.
}

// === burn_all_settled ===
FUNCTION burn_all_settled {
  FOR eng IN burn_firing_engines() {
    IF NOT burn_propellant_ok(eng) {
      RETURN FALSE.
    }
  }
  RETURN TRUE.
}

// === burn_check_ignitions ===
// Log Real Fuels ignitions left; FALSE if an engine that must fire has none.
FUNCTION burn_check_ignitions {
  LOCAL ok IS TRUE.
  FOR eng IN burn_firing_engines() {
    LOCAL left IS burn_ignitions_left(eng).
    IF left = 0 {
      flog("No ignitions left on " + eng:TITLE + ".").
      SET ok TO FALSE.
    } ELSE IF left > 0 {
      flog(eng:TITLE + ": " + left + " ignition(s) left; this burn uses one.").
    }
  }
  RETURN ok.
}

// === burn_ullage_start ===
// If any engine about to fire has unsettled propellant, push forward with RCS.
// Returns TRUE if it did; call burn_ullage_stop once the engines are lit.
FUNCTION burn_ullage_start {
  IF burn_all_settled() {
    RETURN FALSE.
  }
  IF SHIP:MODULESNAMED("ModuleRCSFX"):LENGTH + SHIP:MODULESNAMED("ModuleRCS"):LENGTH = 0 {
    flog("WARNING: propellant isn't settled and there's no RCS to settle it. Igniting anyway.").
    RETURN FALSE.
  }
  LOCAL fuel IS burn_rcs_propellant().
  IF fuel[1] > 0 AND fuel[0] < 0.01 * fuel[1] {
    flog("WARNING: propellant isn't settled and the RCS is out of propellant. Igniting anyway.").
    RETURN FALSE.
  }
  flog("Settling propellant with RCS (" + burn_rcs_text() + ").").
  IF burn_rcs_was = "unset" {
    SET burn_rcs_was TO RCS.
  }
  RCS ON.
  SET SHIP:CONTROL:FORE TO 1.
  RETURN TRUE.
}

// === burn_ullage_stop ===
// Stop the push and put RCS back the way it was before burn_ullage_start, so
// steering doesn't keep firing RCS (and draining it) for the rest of the burn.
FUNCTION burn_ullage_stop {
  SET SHIP:CONTROL:FORE TO 0.
  IF burn_rcs_was <> "unset" {
    SET RCS TO burn_rcs_was.
    SET burn_rcs_was TO "unset".
  }
}

// === burn_rcs_propellant ===
// LIST(amount, capacity) of the propellant the ship's RCS thrusters can draw
// on (units summed over propellant types; thrusters share a pool, so each
// type is counted once).
FUNCTION burn_rcs_propellant {
  LOCAL seen IS LEXICON().
  FOR thruster IN SHIP:RCS {
    FOR prop IN thruster:CONSUMEDRESOURCES:VALUES {
      IF NOT seen:HASKEY(prop:NAME) OR seen[prop:NAME][1] < prop:CAPACITY {
        SET seen[prop:NAME] TO LIST(prop:AMOUNT, prop:CAPACITY).
      }
    }
  }
  LOCAL amount IS 0.
  LOCAL cap IS 0.
  FOR v IN seen:VALUES {
    SET amount TO amount + v[0].
    SET cap TO cap + v[1].
  }
  RETURN LIST(amount, cap).
}

// === burn_rcs_text ===
// "RCS 412/610 (68%)" for logs, or "no RCS".
FUNCTION burn_rcs_text {
  LOCAL fuel IS burn_rcs_propellant().
  IF fuel[1] <= 0 {
    RETURN "no RCS".
  }
  RETURN "RCS " + ROUND(fuel[0]) + "/" + ROUND(fuel[1]) + " (" + ROUND(100 * fuel[0] / fuel[1]) + "%)".
}

// === burn_engine_info ===
// LEXICON("thrust", "min_thrust", "ve", "ignitions") of the active engines:
// total vacuum thrust and minimum thrust (kN), effective exhaust velocity (m/s)
// and the fewest Real Fuels ignitions any of them has left (-1: unlimited).
FUNCTION burn_engine_info {
  LOCAL thrust IS 0.
  LOCAL min_thrust IS 0.
  LOCAL flow IS 0.
  LOCAL ign IS -1.
  FOR en IN SHIP:ENGINES {
    IF en:AVAILABLETHRUST > 0 {
      LOCAL t IS en:AVAILABLETHRUST.
      SET thrust TO thrust + t.
      LOCAL m IS en:MINTHROTTLE.
      IF en:THROTTLELOCK {
        SET m TO 1.
      }
      SET min_thrust TO min_thrust + t * MAX(m, 0.01).
      LOCAL isp IS en:ISPAT(0).
      IF isp > 0 {
        SET flow TO flow + t / isp.
      }
      LOCAL left IS en:IGNITIONS.
      IF left >= 0 AND (ign < 0 OR left < ign) {
        SET ign TO left.
      }
    }
  }
  LOCAL ve IS 0.
  IF flow > 0 {
    SET ve TO thrust / flow * CONSTANT:G0.
  }
  RETURN LEXICON("thrust", thrust, "min_thrust", min_thrust, "ve", ve, "ignitions", ign).
}

// === burn_wait_settled ===
// Wait up to max_wait seconds for the propellant to settle.
FUNCTION burn_wait_settled {
  PARAMETER max_wait.
  LOCAL give_up IS TIME:SECONDS + max_wait.
  UNTIL burn_all_settled() OR TIME:SECONDS > give_up {
    WAIT 0.1.
  }
  IF NOT burn_all_settled() {
    flog("WARNING: propellant still not settled after " + max_wait + " s. Igniting anyway.").
  }
}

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
  IF NOT burn_check_ignitions() {
    flog("Burn skipped.").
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

  // execute_maneuver_node starts the ullage push before the burn; settle here
  // too in case execute_burn is called on its own. Either way, keep pushing
  // until the engines are lit.
  LOCAL ullage IS SHIP:CONTROL:FORE > 0.
  IF burn_ullage_start() {
    SET ullage TO TRUE.
    burn_wait_settled(10).
  }
  LOCAL throttle_setting IS 1.
  LOCK THROTTLE TO throttle_setting.
  IF ullage {
    WAIT 1. // keep pushing until the engines are running
    burn_ullage_stop().
  }

  UNTIL burn_node:DELTAV:MAG < 0.1 {
    LOCAL remaining_dv IS burn_node:DELTAV:MAG.
    LOCAL remaining_fraction IS remaining_dv / orig_dv:MAG.

    // No thrust. If the stage is out of fuel, stage (one stage per pass, so a
    // decoupler-only stage is followed by the engine stage), but not past the
    // stages the burn needs. With fuel left it's an engine failure (a Real Fuels
    // ignition or ullage failure, say): stop rather than drop a fuelled stage.
    IF SHIP:AVAILABLETHRUST <= 0 {
      IF STAGE:DELTAV:CURRENT > 5 {
        flog("Engines stopped with fuel left in stage " + STAGE:NUMBER + " (ignition failure?), " + ROUND(remaining_dv, 1) + " m/s to go. Stopping.").
        BREAK.
      }
      IF STAGE:NUMBER <= last_stage {
        flog("Out of thrust with " + ROUND(remaining_dv, 1) + " m/s left, and the burn wasn't planned to stage further. Stopping.").
        BREAK.
      }
      IF warp_rate > 1 {
        SET KUNIVERSE:TIMEWARP:WARP TO 0.
        SET warp_rate TO 1.
      }
      // Throttle to zero so the next engine doesn't light on staging before
      // its propellant has settled.
      SET throttle_setting TO 0.
      UNTIL STAGE:READY {
        WAIT 0.
      }
      flog("Stage " + STAGE:NUMBER + " out of fuel: staging.").
      STAGE.
      WAIT 0.5.
      IF SHIP:AVAILABLETHRUST > 0 {
        IF NOT burn_check_ignitions() {
          BREAK.
        }
        LOCAL pushing IS burn_ullage_start().
        IF pushing {
          burn_wait_settled(15).
        }
        SET throttle_setting TO 1.
        IF pushing {
          WAIT 1.
          burn_ullage_stop().
        }
      }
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
  burn_ullage_stop().
  SET KUNIVERSE:TIMEWARP:WARP TO 0.
  SET KUNIVERSE:TIMEWARP:MODE TO "RAILS".
  UNLOCK THROTTLE.
  SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.
}
