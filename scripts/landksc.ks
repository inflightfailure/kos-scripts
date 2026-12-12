// landksc.ks - Deorbit from a low Kerbin orbit and land near the KSC.
//
// Needs the Trajectories mod: its drag-aware impact prediction times the
// deorbit burn and trims the landing point before entry. Trajectories must
// include maneuver nodes in its prediction (it does by default).
//
// Usage:
//   RUN landksc.
//   RUNPATH("landksc", 30000, TRUE).
//     deorbit_pe: periapsis after the deorbit burn, meters. Lower is steeper
//                 and less sensitive to drag.
//     drop_stage: TRUE to stage once after the last correction burn, e.g. to
//                 drop a service module before entry.
//
// Start in a near-equatorial, prograde Kerbin orbit, with the craft holding
// retrograde through entry (heat shield first). Lands on parachutes if it has
// any, otherwise with a powered landing.

PARAMETER deorbit_pe IS 30000, drop_stage IS FALSE.

RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").

LOCAL ksc IS LATLNG(-0.0972, -74.5577).

// === land_lng_error ===
// Predicted impact longitude minus the KSC's, -180..180 degrees (positive:
// long, east of the KSC), or 999 if Trajectories has no impact.
FUNCTION land_lng_error {
  WAIT 1.5. // give Trajectories time to recompute
  IF NOT ADDONS:TR:HASIMPACT {
    RETURN 999.
  }
  LOCAL err IS MOD(ADDONS:TR:IMPACTPOS:LNG - ksc:LNG + 540, 360) - 180.
  PRINT "  impact " + ROUND(err, 2) + "° from KSC (lat " + ROUND(ADDONS:TR:IMPACTPOS:LAT, 2) + ")   " AT (0, TERMINAL:HEIGHT - 2).
  RETURN err.
}

// === land_set_deorbit_pe ===
// Retrograde dv on the node so its orbit's periapsis is deorbit_pe (bisection).
FUNCTION land_set_deorbit_pe {
  PARAMETER nd.
  LOCAL lo IS -500.
  LOCAL hi IS 0.
  FROM { LOCAL k IS 0. } UNTIL k >= 25 STEP { SET k TO k + 1. } DO {
    SET nd:PROGRADE TO (lo + hi) / 2.
    IF nd:ORBIT:PERIAPSIS > deorbit_pe {
      SET hi TO nd:PROGRADE.
    } ELSE {
      SET lo TO nd:PROGRADE.
    }
  }
}

// === land_plan_deorbit ===
// Add a deorbit node whose predicted impact is at the KSC's longitude;
// false if none was found.
FUNCTION land_plan_deorbit {
  LOCAL nd IS NODE(TIME:SECONDS + 300, 0, 0, 0).
  ADD nd.
  land_set_deorbit_pe(nd).
  IF land_lng_error() = 999 {
    REMOVE nd.
    flog("Trajectories shows no impact for the deorbit node: turn on its").
    flog("maneuver-node prediction, then run again.").
    RETURN FALSE.
  }

  // Scan node times over one orbit for the impact crossing the KSC from
  // west to east, then bisect.
  LOCAL step IS SHIP:ORBIT:PERIOD / 24.
  LOCAL t_a IS TIME:SECONDS + 600.
  SET nd:TIME TO t_a.
  land_set_deorbit_pe(nd).
  LOCAL err_a IS land_lng_error().
  LOCAL t_b IS 0.
  LOCAL found IS FALSE.
  FROM { LOCAL k IS 0. } UNTIL k >= 26 OR found STEP { SET k TO k + 1. } DO {
    SET t_b TO t_a + step.
    SET nd:TIME TO t_b.
    land_set_deorbit_pe(nd).
    LOCAL err_b IS land_lng_error().
    IF err_a < 0 AND err_b >= 0 AND err_b - err_a < 90 {
      SET found TO TRUE.
    } ELSE {
      SET t_a TO t_b.
      SET err_a TO err_b.
    }
  }
  IF NOT found {
    REMOVE nd.
    flog("Could not find a deorbit time that reaches the KSC.").
    RETURN FALSE.
  }
  FROM { LOCAL k IS 0. } UNTIL k >= 10 STEP { SET k TO k + 1. } DO {
    LOCAL t_m IS (t_a + t_b) / 2.
    SET nd:TIME TO t_m.
    land_set_deorbit_pe(nd).
    IF land_lng_error() < 0 {
      SET t_a TO t_m.
    } ELSE {
      SET t_b TO t_m.
    }
  }
  SET nd:TIME TO (t_a + t_b) / 2.
  land_set_deorbit_pe(nd).
  RETURN TRUE.
}

// === land_trim ===
// Short low-throttle pulses before entry to move the impact onto the KSC.
FUNCTION land_trim {
  LOCAL pulses IS 0.
  LOCAL err IS land_lng_error().
  UNTIL ABS(err) < 0.05 OR err = 999 OR pulses >= 30 OR SHIP:ALTITUDE < BODY:ATM:HEIGHT + 5000 {
    LOCAL shorten IS err > 0. // landing long (east): burn retrograde
    IF shorten {
      LOCK STEERING TO RETROGRADE.
      WAIT UNTIL VANG(SHIP:FACING:VECTOR, RETROGRADE:VECTOR) < 3.
    } ELSE {
      LOCK STEERING TO PROGRADE.
      WAIT UNTIL VANG(SHIP:FACING:VECTOR, PROGRADE:VECTOR) < 3.
    }
    LOCK THROTTLE TO 0.1.
    WAIT 0.5.
    LOCK THROTTLE TO 0.
    SET pulses TO pulses + 1.
    SET err TO land_lng_error().
  }
  UNLOCK THROTTLE.
  SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.
  flog("Trim done: impact " + ROUND(err, 2) + "° from the KSC.").
}

// === land_powered ===
// Suicide burn, then a gentle touchdown.
FUNCTION land_powered {
  IF SHIP:AVAILABLETHRUST <= 0 {
    flog("No parachutes and no engine: staging once.").
    WAIT UNTIL STAGE:READY.
    STAGE.
    WAIT 1.
  }
  LOCK STEERING TO SRFRETROGRADE.
  WHEN ALT:RADAR < 1000 THEN {
    GEAR ON.
  }
  LOCAL throttle_setting IS 0.
  LOCK THROTTLE TO throttle_setting.
  LOCAL burning IS FALSE.
  UNTIL SHIP:STATUS = "LANDED" OR SHIP:STATUS = "SPLASHED" {
    LOCAL g IS BODY:MU / (BODY:RADIUS + SHIP:ALTITUDE) ^ 2.
    LOCAL max_acc IS SHIP:AVAILABLETHRUST / SHIP:MASS.
    LOCAL h IS MAX(0.1, SHIP:BOUNDS:BOTTOMALTRADAR).
    LOCAL speed IS SHIP:VELOCITY:SURFACE:MAG.
    IF max_acc > g {
      IF NOT burning AND h <= speed ^ 2 / (2 * (max_acc - g)) * 1.05 + 10 {
        SET burning TO TRUE.
      }
      IF h < 15 {
        // Touchdown: hold about 2 m/s down, upright once moving slowly.
        IF SHIP:GROUNDSPEED < 1 {
          LOCK STEERING TO UP.
        }
        SET throttle_setting TO MAX(0, MIN(1, (g + (-2 - SHIP:VERTICALSPEED) * 2) / max_acc)).
      } ELSE IF burning {
        SET throttle_setting TO MAX(0, MIN(1, (speed ^ 2 / (2 * h) + g) / max_acc)).
      }
    } ELSE {
      SET throttle_setting TO 1. // not enough thrust to hover: slow down as much as possible
    }
    WAIT 0.
  }
  UNLOCK THROTTLE.
  SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.
}

// === land_main ===
FUNCTION land_main {
  IF NOT ADDONS:TR:AVAILABLE {
    flog("Trajectories mod not found.").
    RETURN.
  }
  IF BODY:NAME <> "Kerbin" OR SHIP:ORBIT:PERIAPSIS < BODY:ATM:HEIGHT {
    flog("Start from a stable Kerbin orbit.").
    RETURN.
  }
  IF SHIP:ORBIT:INCLINATION > 10 {
    flog("Orbit inclination " + ROUND(SHIP:ORBIT:INCLINATION, 1) + "°: needs a near-equatorial prograde orbit.").
    RETURN.
  }
  IF HASNODE {
    flog("Remove existing maneuver nodes first.").
    RETURN.
  }
  IF SAS {
    SAS OFF.
  }
  SET ADDONS:TR:RETROGRADE TO TRUE. // predict drag for a heat-shield-first entry

  flog("Planning the deorbit burn...").
  IF NOT land_plan_deorbit() {
    RETURN.
  }
  flog("Deorbit: " + ROUND(NEXTNODE:DELTAV:MAG, 1) + " m/s in " + ROUND(NEXTNODE:ETA) + " s.").
  execute_maneuver_node(NEXTNODE).

  flog("Trimming the landing point...").
  land_trim().
  IF drop_stage {
    flog("Staging before entry.").
    WAIT UNTIL STAGE:READY.
    STAGE.
    WAIT 1.
  }

  LOCK STEERING TO SRFRETROGRADE.
  WAIT UNTIL SHIP:ALTITUDE < BODY:ATM:HEIGHT.
  flog("Entry.").

  IF SHIP:MODULESNAMED("ModuleParachute"):LENGTH > 0 {
    flog("Parachutes will open when safe.").
    WHEN NOT CHUTESSAFE THEN {
      CHUTESSAFE ON.
      RETURN NOT CHUTES.
    }
    WAIT UNTIL CHUTES OR ALT:RADAR < 500.
    UNLOCK STEERING. // let the chutes hang the craft
    WAIT UNTIL SHIP:STATUS = "LANDED" OR SHIP:STATUS = "SPLASHED".
  } ELSE {
    flog("No parachutes: powered landing.").
    land_powered().
  }

  UNLOCK STEERING.
  flog(SHIP:STATUS + " " + ROUND(ksc:DISTANCE / 1000, 2) + " km from the KSC.").
}

flog_start("landksc").
land_main().
