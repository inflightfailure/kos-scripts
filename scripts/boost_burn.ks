// boost_burn.ks - High-thrust Oberth boost: one prograde burn at periapsis
// that raises apoapsis as far as the current stage allows, while staying
// inside the SOI and clear of moons. main_transfer runs it before switching
// to ion engines.
//
// Usage:
//   RUN boost_burn.
//   RUNPATH("boost_burn", 0.8, 10000).
//     max_ap_fraction:  highest apoapsis allowed, as a fraction of the SOI radius
//     min_encounter_pe: closest allowed approach to a moon, meters

PARAMETER max_ap_fraction IS 0.8, min_encounter_pe IS 10000.

RUNONCEPATH("safe_dv").
RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").

FUNCTION boost_main {
  IF HASNODE {
    flog("Remove existing maneuver nodes first.").
    RETURN.
  }
  IF SHIP:AVAILABLETHRUST <= 0 {
    flog("No active engines. Aborting.").
    RETURN.
  }
  IF SHIP:ORBIT:ECCENTRICITY >= 1 {
    flog("Already on an escape trajectory.").
    RETURN.
  }

  // Leave a little of the stage for steering losses.
  LOCAL stage_dv IS STAGE:DELTAV:CURRENT * 0.98.
  LOCAL max_ap_alt IS BODY:SOIRADIUS * max_ap_fraction - BODY:RADIUS.
  LOCAL dv IS safe_boost_dv(stage_dv, max_ap_alt).
  IF dv < 1 {
    flog("Nothing to gain: apoapsis is already at the limit or the stage is empty.").
    RETURN.
  }
  flog("Stage Δv " + ROUND(stage_dv) + " m/s; boost of " + ROUND(dv, 1) + " m/s at periapsis.").

  LOCAL boost_node IS NODE(TIME:SECONDS + ETA:PERIAPSIS, 0, 0, dv).
  ADD boost_node.

  // Try the next few periapsis passes for one without a dangerous encounter.
  LOCAL first_time IS boost_node:TIME.
  LOCAL tries IS 0.
  UNTIL safe_encounter_ok(boost_node:ORBIT, min_encounter_pe) OR tries >= 5 {
    SET boost_node:TIME TO boost_node:TIME + SHIP:ORBIT:PERIOD.
    SET tries TO tries + 1.
  }
  // Still unsafe: go back to the first pass and shrink the burn until it is.
  IF NOT safe_encounter_ok(boost_node:ORBIT, min_encounter_pe) {
    SET boost_node:TIME TO first_time.
    UNTIL safe_encounter_ok(boost_node:ORBIT, min_encounter_pe) OR boost_node:PROGRADE < 1 {
      SET boost_node:PROGRADE TO boost_node:PROGRADE * 0.9.
    }
  }
  IF boost_node:PROGRADE < 1 {
    REMOVE boost_node.
    flog("No safe boost found.").
    RETURN.
  }

  flog("Boost: " + ROUND(boost_node:PROGRADE, 1) + " m/s, apoapsis to " + ROUND(boost_node:ORBIT:APOAPSIS / 1000) + " km.").
  execute_maneuver_node(boost_node).
  flog("Boost complete. Pe " + ROUND(SHIP:ORBIT:PERIAPSIS / 1000, 1) + " km, Ap " + ROUND(SHIP:ORBIT:APOAPSIS / 1000) + " km.").
}

flog_start("boost_burn").
boost_main().
