// execute_maneuver.ks
// execute_maneuver_node(node): point at the node, warp to it, burn, remove it.
// Burn time comes from the Tsiolkovsky equation so the burn is centred on the node.
//
// This is a library: running it on its own only defines the function.
//
// Usage, from the kOS terminal: plan a maneuver node, then
//   SWITCH TO 0.
//   RUN maneuver.          // flies the next node with this function
//
// Usage, from a script:
//   RUNONCEPATH("execute_maneuver").
//   execute_maneuver_node(NEXTNODE).
//
// Needs an active engine (staged, with fuel). The throttle is left at zero.

RUNONCEPATH("execute_burn").
RUNONCEPATH("flightlog").

DECLARE FUNCTION execute_maneuver_node {
  PARAMETER nicenode.

  LOCAL g0 IS 9.80665. // Standard gravity; Isp is defined against it on every body

  IF SAS {
    SAS OFF.
    flog("SAS disabled.").
  }

  // Thrust and combined Isp of the engines that can fire now. ISPAT reads the
  // engine's Isp curve; ISP is the current value, 0 until the engine has fired.
  // Isps combine as total thrust over total fuel flow (thrust / Isp).
  LOCAL pressure IS 0.
  IF BODY:ATM:EXISTS {
    SET pressure TO BODY:ATM:ALTITUDEPRESSURE(ALTITUDE).
  }
  LOCAL total_thrust IS 0.
  LOCAL total_flow IS 0.
  FOR eng IN SHIP:ENGINES {
    LOCAL eng_isp IS eng:ISPAT(pressure).
    IF eng:AVAILABLETHRUST > 0 AND NOT eng:FLAMEOUT AND eng_isp > 0 {
      SET total_thrust TO total_thrust + eng:AVAILABLETHRUST.
      SET total_flow TO total_flow + eng:AVAILABLETHRUST / eng_isp.
    }
  }
  IF total_thrust <= 0 {
    flog("No active engines: stage or activate an engine, then run again.").
    RETURN.
  }
  LOCAL isp IS total_thrust / total_flow.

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
