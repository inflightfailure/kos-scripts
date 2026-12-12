// science_run.ks - Run every science experiment on the ship that works and
// doesn't hold data yet, and log what each one found.
//
// Usage:
//   RUN science_run.                 keep the results in the experiments
//   RUNPATH("science_run", TRUE).    also transmit them
//
// kOS can run stock and DMagic experiments. EVA reports and surface samples
// need a kerbal on EVA, so do those by hand. An experiment that already holds
// data is skipped: transmit, store or reset it first to run it again.

PARAMETER transmit IS FALSE.

RUNONCEPATH("flightlog").

// === sci_experiments ===
// Every experiment module on the ship (stock or DMagic), with its part.
FUNCTION sci_experiments {
  LOCAL found IS LIST().
  FOR p IN SHIP:PARTS {
    FROM { LOCAL i IS 0. } UNTIL i >= p:MODULES:LENGTH STEP { SET i TO i + 1. } DO {
      LOCAL m IS p:GETMODULEBYINDEX(i).
      IF m:HASSUFFIX("DEPLOY") AND m:HASSUFFIX("HASDATA") {
        found:ADD(LIST(p, m)).
      }
    }
  }
  RETURN found.
}

// === sci_run_one ===
// Run one experiment; returns the science it found (0 if none).
FUNCTION sci_run_one {
  PARAMETER p, m.
  IF m:INOPERABLE {
    flog(p:TITLE + ": inoperable, skipped.").
    RETURN 0.
  }
  IF m:HASDATA {
    flog(p:TITLE + ": already holds data, skipped.").
    RETURN 0.
  }
  m:DEPLOY.
  LOCAL give_up IS TIME:SECONDS + 15.
  UNTIL m:HASDATA OR TIME:SECONDS > give_up {
    WAIT 0.2.
  }
  IF NOT m:HASDATA {
    flog(p:TITLE + ": no data after 15 s (not possible here?).").
    RETURN 0.
  }
  LOCAL value IS 0.
  FOR d IN m:DATA {
    flog(d:TITLE + ": " + ROUND(d:SCIENCEVALUE, 1) + " science (" + ROUND(d:TRANSMITVALUE, 1) + " if transmitted).").
    SET value TO value + d:SCIENCEVALUE.
  }
  IF transmit {
    m:TRANSMIT.
  }
  RETURN value.
}

flog_start("science_run").
flog("Situation: " + SHIP:STATUS + " at " + BODY:NAME + ".").
LOCAL total IS 0.
LOCAL count IS 0.
FOR pm IN sci_experiments() {
  LOCAL got IS sci_run_one(pm[0], pm[1]).
  IF got > 0 {
    SET total TO total + got.
    SET count TO count + 1.
  }
}
flog(count + " experiment(s) ran, about " + ROUND(total) + " science.").
IF SHIP:CREW:LENGTH > 0 AND SHIP:STATUS = "LANDED" {
  flog("For an EVA report and a surface sample, send a kerbal out.").
}
