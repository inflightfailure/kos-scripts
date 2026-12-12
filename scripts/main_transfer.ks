// main_transfer.ks - From a parking orbit to an interplanetary transfer, for a
// craft with an optional chemical kick stage and low-thrust (ion) engines:
//   1. boost_burn: if a high-thrust engine is active, spend that stage on one
//      Oberth boost at periapsis (skipped when use_boost is FALSE).
//   2. Stage until a low-thrust engine (vacuum Isp > 1000 s) is active.
//   3. spiral_out: low-thrust spiral out of the planet's SOI.
//   4. transfer_planner: Lambert transfer from solar orbit, flown at once.
//      It asks you to pick a departure window.
//
// Usage:
//   RUN main_transfer.                        // to Duna
//   RUNPATH("main_transfer", "Eve").
//   RUNPATH("main_transfer", "Duna", FALSE).  // ion engines only

PARAMETER destination IS "Duna", use_boost IS TRUE.

LOCAL low_thrust_isp IS 1000.

// === mt_engines_active ===
// True if an engine of the given kind is lit: low_thrust TRUE means ion-like.
FUNCTION mt_engines_active {
  PARAMETER low_thrust.
  FOR eng IN SHIP:ENGINES {
    IF eng:IGNITION AND NOT eng:FLAMEOUT AND (eng:ISPAT(0) > low_thrust_isp) = low_thrust {
      RETURN TRUE.
    }
  }
  RETURN FALSE.
}

FUNCTION mt_main {
  LOCAL dest IS BODY(destination).
  IF NOT (SHIP:BODY:HASBODY AND dest:HASBODY AND SHIP:BODY:BODY = dest:BODY) {
    PRINT "Start in orbit around a planet that orbits " + dest:BODY:NAME + ".".
    RETURN.
  }
  IF SAS {
    SAS OFF.
  }
  PRINT "Transfer to " + dest:NAME + " from " + SHIP:BODY:NAME + ".".

  // 1. Chemical boost
  IF use_boost AND mt_engines_active(FALSE) {
    PRINT "High-thrust engine active: Oberth boost first.".
    RUNPATH("boost_burn").
  }

  // 2. Stage until the ion engines are lit (at most three stages)
  LOCAL stages IS 0.
  UNTIL mt_engines_active(TRUE) OR stages >= 3 {
    PRINT "Staging to reach the low-thrust engines...".
    WAIT UNTIL STAGE:READY.
    STAGE.
    SET stages TO stages + 1.
    WAIT 2.
  }
  IF NOT mt_engines_active(TRUE) {
    PRINT "No low-thrust engine active after " + stages + " stages. Stopping.".
    RETURN.
  }
  // Leftover chemical engines would fire with the ion engines; shut them down.
  FOR eng IN SHIP:ENGINES {
    IF eng:IGNITION AND eng:ISPAT(0) <= low_thrust_isp {
      eng:SHUTDOWN().
    }
  }

  // 3. Spiral out
  RUNPATH("spiral_out").
  IF SHIP:BODY <> dest:BODY {
    PRINT "Not in " + dest:BODY:NAME + " orbit after the spiral. Stopping.".
    RETURN.
  }

  // 4. Transfer
  RUNPATH("transfer_planner", destination, TRUE).
}

mt_main().
