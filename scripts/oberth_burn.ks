// oberth_burn.ks
// Split a large maneuver node into several smaller burns, each made at the
// same true anomaly (normally periapsis) on successive orbits. Useful for
// low-TWR craft where one long burn would waste delta-v away from the node.
//
// Usage: plan a maneuver node, then
//   RUNPATH("oberth_burn").        // up to 100 m/s per pass
//   RUNPATH("oberth_burn", 150).   // up to 150 m/s per pass

PARAMETER max_dv_per_burn IS 100.

RUNONCEPATH("true_anomaly").
RUNONCEPATH("execute_maneuver").
RUNONCEPATH("lore").
RUNONCEPATH("flightlog").

DECLARE FUNCTION oberth_main {
  IF SHIP:AVAILABLETHRUST <= 0 {
    flog("No active engines found. Aborting.").
    RETURN.
  }

  flog("Checking for maneuver node...").
  WAIT UNTIL HASNODE.

  // Record the soonest node, then replace it with smaller passes.
  LOCAL man_node IS NEXTNODE.
  LOCAL node_time IS man_node:TIME.
  LOCAL total_dv IS man_node:DELTAV:MAG.
  IF total_dv < 0.1 {
    flog("Maneuver node has no delta-v. Nothing to do.").
    RETURN.
  }

  // Real Fuels: each pass relights the engines, so check there are enough
  // ignitions before removing the node.
  LOCAL passes_needed IS CEILING(total_dv / max_dv_per_burn).
  FOR eng IN burn_firing_engines() {
    LOCAL left IS burn_ignitions_left(eng).
    IF left >= 0 AND left < passes_needed {
      flog(eng:TITLE + " has " + left + " ignition(s) left; " + passes_needed + " passes need " + passes_needed + ". Raise the per-pass limit or fly the node with RUN maneuver.").
      RETURN.
    }
  }
  LOCAL unit_prograde IS man_node:PROGRADE / total_dv.
  LOCAL unit_normal IS man_node:NORMAL / total_dv.
  LOCAL unit_radial IS man_node:RADIALOUT / total_dv.
  LOCAL burn_ta IS true_anomaly_at_time(node_time, SHIP:ORBIT, BODY:MU).

  REMOVE man_node.
  flog("Loaded maneuver node: " + ROUND(total_dv, 1) + " m/s at true anomaly " + ROUND(burn_ta, 1) + "°.").
  flog("Splitting into burns of up to " + max_dv_per_burn + " m/s.").

  LOCAL dv_done IS 0.
  LOCAL pass_count IS 0.

  UNTIL total_dv - dv_done < 0.1 {
    IF pass_count > 0 {
      IF SHIP:ORBIT:ECCENTRICITY >= 1 {
        flog("Orbit is now hyperbolic; " + ROUND(total_dv - dv_done, 1) + " m/s left to plan by hand.").
        BREAK.
      }
      SET node_time TO time_at_true_anomaly(burn_ta, SHIP:ORBIT, BODY:MU).
    }

    LOCAL pass_dv IS MIN(max_dv_per_burn, total_dv - dv_done).
    // NODE() takes (time, radial, normal, prograde).
    LOCAL pass_node IS NODE(node_time, unit_radial * pass_dv, unit_normal * pass_dv, unit_prograde * pass_dv).
    ADD pass_node.
    WAIT 0.

    flog("Pass " + (pass_count + 1) + ": " + ROUND(pass_dv, 1) + " m/s in " + ROUND(node_time - TIME:SECONDS) + " s.").
    execute_maneuver_node(pass_node).

    SET dv_done TO dv_done + pass_dv.
    SET pass_count TO pass_count + 1.
    flog("Burn complete. Remaining Δv: " + ROUND(total_dv - dv_done, 1) + " m/s").
    flog("Pe " + ROUND(SHIP:ORBIT:PERIAPSIS / 1000, 1) + " km, Ap " + ROUND(SHIP:ORBIT:APOAPSIS / 1000, 1) + " km").
    WAIT 1.
  }

  flog("Oberth burn sequence complete after " + pass_count + " passes.").
}

flog_start("oberth_burn, " + max_dv_per_burn + " m/s per pass").
IF SAS {
  SAS OFF.
  flog("SAS disabled.").
}
show_lore().
oberth_main().
