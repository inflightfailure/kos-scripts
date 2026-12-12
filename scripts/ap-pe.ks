// ap-pe.ks - Change periapsis or apoapsis with one burn, then execute it.
//
// Usage:
//   RUNPATH("ap-pe", "pe", 80000).  // burn at apoapsis to set periapsis to 80 km
//   RUNPATH("ap-pe", "ap", 250000). // burn at periapsis to set apoapsis to 250 km
//   RUNPATH("ap-pe").               // no target: wait for a node you plan by hand
// Altitudes are in meters above sea level.

PARAMETER mode IS "", target_alt IS 0.

RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").
flog_start("ap-pe " + mode + " " + target_alt).

SET mode TO mode:TOLOWER().

IF mode = "pe" OR mode = "ap" {
  LOCAL mu IS BODY:MU.
  LOCAL node_time IS 0.
  LOCAL r_burn IS 0.  // radius where we burn
  LOCAL r_other IS 0. // radius of the opposite apsis after the burn

  IF mode = "pe" {
    SET node_time TO TIME:SECONDS + ETA:APOAPSIS.
    SET r_burn TO SHIP:ORBIT:APOAPSIS + BODY:RADIUS.
  } ELSE {
    SET node_time TO TIME:SECONDS + ETA:PERIAPSIS.
    SET r_burn TO SHIP:ORBIT:PERIAPSIS + BODY:RADIUS.
  }
  SET r_other TO target_alt + BODY:RADIUS.

  // Vis-viva: speed at r_burn now, and on the orbit through r_burn and r_other.
  LOCAL v_now IS SQRT(mu * (2 / r_burn - 1 / SHIP:ORBIT:SEMIMAJORAXIS)).
  LOCAL v_new IS SQRT(mu * (2 / r_burn - 2 / (r_burn + r_other))).

  ADD NODE(node_time, 0, 0, v_new - v_now).
  flog("Node created to set " + mode + " to " + target_alt + " m (" + ROUND(v_new - v_now, 1) + " m/s).").
} ELSE {
  flog("No ap/pe target given. Waiting for a maneuver node...").
}

WAIT UNTIL HASNODE.
execute_maneuver_node(NEXTNODE).
