// execute_maneuver.ks
// execute_maneuver_node(node): point at the node, warp to it, burn, remove it.
// The burn starts when the first half of its delta-v would be done by the node
// time, counting the stages it needs; execute_burn stages as each burns out.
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
// Needs an active engine (staged, with fuel). Stages during the burn only as far
// as the burn needs (stock KSP's stage delta-v). The throttle is left at zero.
// Real Fuels engines: checks ignitions left, and settles the propellant with
// RCS before lighting (see execute_burn.ks).

RUNONCEPATH("execute_burn").
RUNONCEPATH("flightlog").

DECLARE FUNCTION execute_maneuver_node {
  PARAMETER nicenode.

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

  // Burn time across the stages the burn needs; start so that half the
  // delta-v is done at the node.
  LOCAL delta_v IS nicenode:DELTAV:MAG.
  LOCAL full IS burn_time_for(delta_v, total_thrust, isp).
  LOCAL half IS burn_time_for(delta_v / 2, total_thrust, isp).
  LOCAL burn_time IS full[0].
  LOCAL last_stage IS full[1].
  IF full[2] > 0.1 {
    flog("WARNING: the ship has about " + ROUND(full[2]) + " m/s less than this node needs (stock delta-v).").
  }
  IF last_stage < STAGE:NUMBER {
    flog("Burn uses stages " + STAGE:NUMBER + " to " + last_stage + "; staging as each burns out.").
  }
  LOCAL burn_start_time IS nicenode:TIME - half[0].

  // Timewarp to just before burn start, leaving time to settle propellant.
  IF burn_start_time - TIME:SECONDS > 30 {
    KUNIVERSE:TIMEWARP:WARPTO(burn_start_time - 15).
    WAIT 1.
    WAIT UNTIL KUNIVERSE:TIMEWARP:RATE = 1.
    WAIT 0.2.
  }

  // Real Fuels: start the ullage push 8 s early so the engines can light on time.
  UNTIL burn_start_time - TIME:SECONDS <= 8 {
    WAIT 0.1.
  }
  LOCAL ullage IS burn_ullage_start().
  WAIT UNTIL burn_start_time - TIME:SECONDS <= 1.
  IF ullage AND NOT burn_all_settled() {
    flog("Waiting for the propellant to settle; the burn will start late.").
    burn_wait_settled(10).
  }
  flog("Burning for " + ROUND(burn_time, 1) + " seconds.").

  execute_burn(nicenode, last_stage).

  UNLOCK STEERING.
  REMOVE nicenode.
  flog("Maneuver complete (" + burn_rcs_text() + ").").
}
