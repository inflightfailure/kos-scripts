// science_landing.ks - From a parking orbit around a planet to a science
// landing on one of its moons:
//   1. transfer_planner: plan the transfer; check the whole delta-v budget
//      (transfer, capture, landing) before burning anything; fly it.
//   2. Correct the approach if its periapsis is too low or too high.
//   3. capture: straight into a circular orbit at the arrival periapsis.
//   4. land_at: land at the site in landing_target.ks.
//   5. science_run: run the experiments.
//
// Usage (run science_planner/landing_site.py for the moon first):
//   RUN science_landing.                 to the Mun
//   RUNPATH("science_landing", "Minmus").
//
// Run it again after an interruption: it picks up from where the ship is
// (on the way, in orbit around the moon, or landed).

PARAMETER dest_name IS "Mun".

RUNONCEPATH("execute_maneuver").
RUNONCEPATH("flightlog").

// Arrival periapsis window, m above the surface.
GLOBAL sl_pe_min IS 15000.
GLOBAL sl_pe_max IS 150000.
GLOBAL sl_pe_aim IS 30000.

// === sl_ve ===
// Effective exhaust velocity of the active engines, m/s.
FUNCTION sl_ve {
  LOCAL thrust IS 0.
  LOCAL flow IS 0.
  FOR en IN SHIP:ENGINES {
    IF en:AVAILABLETHRUST > 0 AND en:ISPAT(0) > 0 {
      SET thrust TO thrust + en:AVAILABLETHRUST.
      SET flow TO flow + en:AVAILABLETHRUST / en:ISPAT(0).
    }
  }
  IF flow = 0 {
    RETURN 0.
  }
  RETURN thrust / flow * CONSTANT:G0.
}

// === sl_dv_have ===
// Delta-v left in the active stage, from the rocket equation (Real Fuels
// engines can be left out of KSP's own delta-v readout).
FUNCTION sl_dv_have {
  RETURN sl_ve() * LN(SHIP:MASS / SHIP:DRYMASS).
}

// === sl_arrival_costs ===
// LIST(capture dv, landing dv) for an arrival with periapsis radius r_p on a
// hyperbola of semi-major axis sma (negative) around body b.
FUNCTION sl_arrival_costs {
  PARAMETER b, r_p, sma.
  LOCAL v_p IS SQRT(b:MU * (2 / r_p - 1 / sma)).
  LOCAL v_c IS SQRT(b:MU / r_p).
  RETURN LIST(v_p - v_c, 1.25 * v_c + 100).
}

// === sl_correct_approach ===
// Radial burn now that puts the arrival periapsis at sl_pe_aim (bisection on
// the node's predicted next patch). Returns the node, or 0 if none works.
FUNCTION sl_correct_approach {
  PARAMETER dest.
  LOCAL t IS TIME:SECONDS + 120.
  LOCAL nd IS NODE(t, 0, 0, 0).
  ADD nd.
  // Periapsis at the destination for a radial burn of r m/s, or -1E9 if the
  // node's orbit doesn't reach it.
  LOCAL pe_for IS {
    PARAMETER r.
    SET nd:RADIALOUT TO r.
    WAIT 0.
    IF NOT nd:ORBIT:HASNEXTPATCH OR nd:ORBIT:NEXTPATCH:BODY <> dest {
      RETURN -1E9.
    }
    RETURN nd:ORBIT:NEXTPATCH:PERIAPSIS.
  }.
  LOCAL lo IS -40.
  LOCAL hi IS 40.
  LOCAL pe_lo IS pe_for(lo).
  LOCAL pe_hi IS pe_for(hi).
  IF (pe_lo - sl_pe_aim) * (pe_hi - sl_pe_aim) > 0 {
    REMOVE nd.
    RETURN 0.
  }
  FROM { LOCAL k IS 0. } UNTIL k >= 25 STEP { SET k TO k + 1. } DO {
    LOCAL mid IS (lo + hi) / 2.
    LOCAL pe_mid IS pe_for(mid).
    IF (pe_mid - sl_pe_aim) * (pe_lo - sl_pe_aim) > 0 {
      SET lo TO mid.
      SET pe_lo TO pe_mid.
    } ELSE {
      SET hi TO mid.
    }
  }
  pe_for((lo + hi) / 2).
  RETURN nd.
}

// === sl_main ===
FUNCTION sl_main {
  IF NOT BODYEXISTS(dest_name) {
    flog("No body called " + dest_name + ".").
    RETURN.
  }
  LOCAL dest IS BODY(dest_name).
  IF NOT EXISTS("0:/landing_target.ks") {
    flog("No landing_target.ks: run science_planner/landing_site.py " + dest_name + " first.").
    RETURN.
  }
  RUNPATH("0:/landing_target.ks").
  IF landing_target["body"] <> dest_name {
    flog("landing_target.ks is for " + landing_target["body"] + ": rerun science_planner/landing_site.py " + dest_name + ".").
    RETURN.
  }
  flog("Destination: " + landing_target["biome"] + " on " + dest_name + ", " + ROUND(landing_target["science"]) + " science.").

  // 1. Transfer, if we're still around the parent planet.
  IF SHIP:BODY = dest:BODY AND NOT (SHIP:ORBIT:HASNEXTPATCH AND SHIP:ORBIT:NEXTPATCH:BODY = dest) {
    IF HASNODE {
      flog("Remove the existing maneuver nodes first.").
      RETURN.
    }
    RUNPATH("transfer_planner", dest_name).
    IF NOT HASNODE {
      flog("No transfer planned.").
      RETURN.
    }
    LOCAL nd IS NEXTNODE.
    IF NOT nd:ORBIT:HASNEXTPATCH OR nd:ORBIT:NEXTPATCH:BODY <> dest {
      flog("The planned transfer doesn't reach " + dest_name + "; check the node.").
      RETURN.
    }
    LOCAL arr IS nd:ORBIT:NEXTPATCH.
    LOCAL r_p IS dest:RADIUS + MAX(arr:PERIAPSIS, sl_pe_aim).
    LOCAL costs IS sl_arrival_costs(dest, r_p, arr:SEMIMAJORAXIS).
    LOCAL need IS nd:DELTAV:MAG + costs[0] + costs[1] + 50.
    LOCAL have IS sl_dv_have().
    flog("Delta-v: transfer " + ROUND(nd:DELTAV:MAG) + ", capture " + ROUND(costs[0]) + ", landing " + ROUND(costs[1])
      + ", correction 50: " + ROUND(need) + " m/s needed, " + ROUND(have) + " m/s in the active stage.").
    IF have < need {
      flog("Not enough delta-v for the whole trip; the transfer node is left for you to check.").
      RETURN.
    }
    execute_maneuver_node(nd).
  }

  // 2. Correct the approach.
  IF SHIP:ORBIT:HASNEXTPATCH AND SHIP:ORBIT:NEXTPATCH:BODY = dest {
    LOCAL pe IS SHIP:ORBIT:NEXTPATCH:PERIAPSIS.
    IF pe < sl_pe_min OR pe > sl_pe_max {
      flog("Arrival periapsis " + ROUND(pe / 1000, 1) + " km; correcting to " + ROUND(sl_pe_aim / 1000) + " km.").
      LOCAL fix IS sl_correct_approach(dest).
      IF fix = 0 {
        flog("A radial burn of up to 40 m/s can't fix the approach: correct it by hand, then run this again.").
        RETURN.
      }
      execute_maneuver_node(fix).
    }
  }

  // 3. Capture into a circular orbit at the arrival periapsis.
  IF SHIP:BODY <> dest {
    IF NOT (SHIP:ORBIT:HASNEXTPATCH AND SHIP:ORBIT:NEXTPATCH:BODY = dest) {
      flog("Not on the way to " + dest_name + ".").
      RETURN.
    }
    RUNPATH("capture", SHIP:ORBIT:NEXTPATCH:PERIAPSIS).
  } ELSE IF SHIP:ORBIT:ECCENTRICITY >= 1 {
    RUNPATH("capture", SHIP:ORBIT:PERIAPSIS).
  }
  IF SHIP:BODY <> dest OR SHIP:ORBIT:ECCENTRICITY >= 1 {
    flog("Capture didn't happen; stopping.").
    RETURN.
  }

  // 4. Land.
  IF SHIP:STATUS = "ORBITING" {
    RUNPATH("land_at").
  }
  IF SHIP:STATUS <> "LANDED" {
    flog("Not landed; stopping.").
    RETURN.
  }

  // 5. Science.
  RUNPATH("science_run").
}

flog_start("science_landing").
sl_main().
