// execute_maneuver.ks
// execute_maneuver_node(node): point at the node, warp to it, burn, remove it.
// Burn time comes from the Tsiolkovsky equation so the burn is centred on the node.

RUNONCEPATH("execute_burn").
RUNONCEPATH("flightlog").

DECLARE FUNCTION execute_maneuver_node {
  PARAMETER nicenode.

  LOCAL g0 IS 9.80665. // Standard gravity; Isp is defined against it on every body

  IF SAS {
    SAS OFF.
    flog("SAS disabled.").
  }

  // Thrust and thrust-weighted Isp of the engines that can fire now.
  LOCAL total_thrust IS 0.
  LOCAL isp_weighted IS 0.
  FOR eng IN SHIP:ENGINES {
    IF eng:AVAILABLETHRUST > 0 AND NOT eng:FLAMEOUT {
      SET total_thrust TO total_thrust + eng:AVAILABLETHRUST.
      SET isp_weighted TO isp_weighted + eng:ISP * eng:AVAILABLETHRUST.
    }
  }
  IF total_thrust <= 0 {
    flog("No active engines: stage or activate an engine, then run again.").
    RETURN.
  }
  LOCAL isp IS isp_weighted / total_thrust.

  // Point to maneuver node direction
  LOCK STEERING TO nicenode:BURNVECTOR.
  flog("Locking steering to maneuver node.").
  WAIT UNTIL VANG(SHIP:FACING:VECTOR, nicenode:BURNVECTOR) < 1.
  flog("Ship aligned with maneuver node.").

  // Burn time from the rocket equation, using the average mass during the burn.
  LOCAL delta_v IS nicenode:DELTAV:MAG.
  LOCAL m0 IS SHIP:MASS.
  LOCAL mf IS m0 / CONSTANT:E ^ (delta_v / (isp * g0)).
  LOCAL accel IS total_thrust / ((m0 + mf) / 2).
  LOCAL burn_time IS delta_v / accel.

  // Burn starts half the burn time before the node
  LOCAL burn_start_time IS nicenode:TIME - (burn_time / 2).

  // Timewarp to just before burn start
  IF burn_start_time - TIME:SECONDS > 30 {
    KUNIVERSE:TIMEWARP:WARPTO(burn_start_time - 5).
    WAIT 1.
    WAIT UNTIL KUNIVERSE:TIMEWARP:RATE = 1.
    WAIT 0.2.
  }

  WAIT UNTIL burn_start_time - TIME:SECONDS <= 1.
  flog("Burning for " + ROUND(burn_time, 1) + " seconds.").

  execute_burn(nicenode).

  UNLOCK STEERING.
  REMOVE nicenode.
  flog("Maneuver complete.").
}
