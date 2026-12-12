// spiral_out.ks - Low-thrust escape: each orbit, burn prograde over an arc
// centred on periapsis until the orbit escapes, then coast out of the SOI.
//
// Usage:
//   RUN spiral_out.
//   RUNPATH("spiral_out", 0.15, 10000).
//     arc_fraction:     part of each orbit to burn, centred on periapsis.
//                       Shorter arcs waste less delta-v but take more orbits.
//     min_encounter_pe: closest allowed approach to a moon, meters.
//
// A burn stops as soon as an encounter or escape shows up. Safe moon
// encounters are flown through (a free gravity assist); dangerous ones get a
// prograde correction, and the script stops if that doesn't clear them.

PARAMETER arc_fraction IS 0.15, min_encounter_pe IS 10000.

RUNONCEPATH("safe_dv").
RUNONCEPATH("flightlog").

LOCAL start_body IS SHIP:BODY.

// === spiral_stop_burn ===
FUNCTION spiral_stop_burn {
  SET KUNIVERSE:TIMEWARP:WARP TO 0.
  SET KUNIVERSE:TIMEWARP:MODE TO "RAILS".
  UNLOCK THROTTLE.
  SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.
}

// === spiral_align ===
// Point prograde; false if not aligned within a minute.
FUNCTION spiral_align {
  LOCK STEERING TO PROGRADE.
  LOCAL give_up IS TIME:SECONDS + 60.
  WAIT UNTIL VANG(SHIP:FACING:VECTOR, PROGRADE:VECTOR) < 3 OR TIME:SECONDS > give_up.
  RETURN VANG(SHIP:FACING:VECTOR, PROGRADE:VECTOR) < 3.
}

// === spiral_warp_to_transition ===
// Coast to the next SOI change (escape, or in/out of a moon's SOI).
FUNCTION spiral_warp_to_transition {
  LOCAL from_body IS SHIP:BODY.
  flog("Coasting to the " + from_body:NAME + " SOI transition...").
  UNTIL SHIP:BODY <> from_body {
    IF KUNIVERSE:TIMEWARP:RATE = 1 AND SHIP:ORBIT:HASNEXTPATCH AND SHIP:ORBIT:NEXTPATCHETA > 30 {
      KUNIVERSE:TIMEWARP:WARPTO(TIME:SECONDS + SHIP:ORBIT:NEXTPATCHETA + 1).
      WAIT 2.
    }
    WAIT 1.
  }
  WAIT UNTIL KUNIVERSE:TIMEWARP:RATE = 1.
  flog("Now in " + SHIP:BODY:NAME + "'s SOI.").
}

// === spiral_fix_encounter ===
// Burn prograde until the next encounter is safe; false if that fails.
FUNCTION spiral_fix_encounter {
  flog("Unsafe encounter with " + SHIP:ORBIT:NEXTPATCH:BODY:NAME + ": correcting...").
  IF NOT spiral_align() {
    flog("Could not align prograde.").
    UNLOCK STEERING.
    RETURN FALSE.
  }
  LOCK THROTTLE TO 1.
  LOCAL give_up IS TIME:SECONDS + 300.
  UNTIL safe_encounter_ok(SHIP:ORBIT, min_encounter_pe) OR TIME:SECONDS > give_up {
    WAIT 0.5.
  }
  spiral_stop_burn().
  UNLOCK STEERING.
  RETURN safe_encounter_ok(SHIP:ORBIT, min_encounter_pe).
}

// === spiral_burn_pass ===
// One burn arc centred on the next periapsis.
FUNCTION spiral_burn_pass {
  LOCAL period IS SHIP:ORBIT:PERIOD.
  LOCAL duration IS arc_fraction * period.
  LOCAL t_start IS TIME:SECONDS + ETA:PERIAPSIS - duration / 2.
  IF t_start < TIME:SECONDS + 30 {
    SET t_start TO t_start + period.
  }

  IF t_start - TIME:SECONDS > 90 {
    KUNIVERSE:TIMEWARP:WARPTO(t_start - 60).
    WAIT 1.
    WAIT UNTIL KUNIVERSE:TIMEWARP:RATE = 1.
  }
  IF NOT spiral_align() {
    flog("Could not align prograde; skipping this pass.").
    UNLOCK STEERING.
    RETURN.
  }
  WAIT UNTIL TIME:SECONDS >= t_start.

  flog("Burning for " + ROUND(duration) + " s around periapsis.").
  LOCK THROTTLE TO 1.
  IF duration > 120 {
    SET KUNIVERSE:TIMEWARP:MODE TO "PHYSICS".
    SET KUNIVERSE:TIMEWARP:WARP TO 3. // 4x physics warp
  }
  UNTIL TIME:SECONDS >= t_start + duration OR SHIP:ORBIT:HASNEXTPATCH OR SHIP:ORBIT:ECCENTRICITY >= 1 {
    PRINT "  Ap " + ROUND(SHIP:ORBIT:APOAPSIS / 1000) + " km, e " + ROUND(SHIP:ORBIT:ECCENTRICITY, 3) + "     " AT (0, TERMINAL:HEIGHT - 2).
    WAIT 0.5.
  }
  spiral_stop_burn().
  UNLOCK STEERING.
}

// === spiral_main ===
FUNCTION spiral_main {
  IF NOT start_body:HASBODY {
    flog("Already orbiting " + start_body:NAME + "; nothing to escape to.").
    RETURN.
  }
  IF HASNODE {
    flog("Remove existing maneuver nodes first.").
    RETURN.
  }
  IF SHIP:AVAILABLETHRUST <= 0 {
    flog("No active engines. Aborting.").
    RETURN.
  }
  IF SAS {
    SAS OFF.
  }

  LOCAL parent IS start_body:BODY.
  LOCAL passes IS 0.
  flog("Spiralling out of " + start_body:NAME + "'s SOI.").
  UNTIL SHIP:BODY = parent {
    IF SHIP:BODY <> start_body {
      spiral_warp_to_transition(). // passing through a moon's SOI
    } ELSE IF NOT safe_encounter_ok(SHIP:ORBIT, min_encounter_pe) {
      IF NOT spiral_fix_encounter() {
        flog("Could not clear the encounter. Stopping: fix the orbit by hand.").
        RETURN.
      }
    } ELSE IF SHIP:ORBIT:HASNEXTPATCH OR SHIP:ORBIT:ECCENTRICITY >= 1 {
      spiral_warp_to_transition(). // escape, or a safe flyby
    } ELSE {
      spiral_burn_pass().
      SET passes TO passes + 1.
    }
  }
  flog("Escaped " + start_body:NAME + " after " + passes + " burns.").
}

flog_start("spiral_out").
spiral_main().
