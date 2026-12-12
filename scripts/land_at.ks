// land_at.ks - Precision powered landing at a latitude/longitude on an
// airless body, from a low circular orbit around it.
//
// Usage:
//   RUNPATH("land_at").              lands at the site in landing_target.ks
//                                    (science_planner/landing_site.py writes it)
//   RUNPATH("land_at", lat, lng).    lands at the given site
//
// Real Fuels: uses at most three ignitions, one per burn: a plane change
// (only if the orbit passes more than 2.5 km from the site), the deorbit burn,
// and one continuous braking burn to touchdown. The throttle never goes to
// zero during braking, which would shut the engine down.
//
// Needs: an engine that can throttle below hover thrust at landing mass, a
// TWR of at least 1.5 at the site, and an orbit at least 7 km above the site.

PARAMETER tgt_lat IS "none", tgt_lng IS 0.

RUNONCEPATH("execute_maneuver").
RUNONCEPATH("orbit_lib").
RUNONCEPATH("flightlog").

// === Tuning ===
// The guidance was tuned in a 3D simulation; tests/kos_ports.py ports
// la_braking_decel, la_guidance, la_steer and la_throttle line for line.
GLOBAL la_gate IS 50.        // m above the site where the final descent starts
GLOBAL la_touch IS 1.5.      // m/s touchdown speed
GLOBAL la_k_h IS 0.6.        // horizontal braking: at most this fraction of full thrust
GLOBAL la_k_v IS 0.15.       // vertical braking profile: this fraction of spare thrust
GLOBAL la_tau IS 1.5.        // s, velocity error response time
GLOBAL la_lead IS 1.1.       // start braking this much before the stopping distance
GLOBAL la_fall_margin IS 1.1. // braking lasts this much longer than the fall takes
GLOBAL la_max_xtrack IS 2500. // m; farther than this from the ground track: plane change

// === Globals ===
GLOBAL la_site IS 0.           // GeoCoordinates of the site
GLOBAL la_site_alt IS 0.       // terrain height at the site, m
GLOBAL la_steer_vec IS V(0, 0, 0).
GLOBAL la_thr IS 0.

// === la_braking_decel ===
// Horizontal deceleration for the braking burn: at most la_k_h of full thrust,
// and low enough that braking lasts long enough for gravity alone to bring the
// ship down h_go meters (thrust can't push it down). Near orbital speed the
// ship barely falls (v²/r nearly cancels g): with the horizontal speed falling
// linearly to zero over time T, it drops T² (g/2 - v²/4r). r: ship's radius.
FUNCTION la_braking_decel {
  PARAMETER v_h, h_go, a_max, g, r.
  LOCAL fall IS MAX(0.05, g / 2 - v_h ^ 2 / (4 * r)).
  LOCAL t_brake IS la_fall_margin * SQRT(MAX(0, h_go) / fall).
  RETURN MIN(la_k_h * a_max, v_h / MAX(t_brake, 1)).
}

// === la_guidance ===
// Desired thrust acceleration (m/s², raw-frame vector) for one control step.
//   rel:   site position minus ship position
//   upv:    unit vector up
//   vel:   surface velocity
//   h:     height of the ship's bottom above the site
//   a_max: full-thrust acceleration; g: local gravity
//   st:    LEXICON with "a_hb" (horizontal braking deceleration, fixed when
//          braking starts) and "terminal" (latched once over the site)
//   clear_h: lowest height above the terrain now and just ahead
// Approach: horizontal speed on a constant-deceleration profile toward the
// site; vertical descent paced to reach la_gate above the site as the
// horizontal speed runs out. Terminal: slow vertical descent, staying nearly
// upright.
FUNCTION la_guidance {
  PARAMETER rel, upv, vel, h, a_max, g, st, clear_h.
  LOCAL rel_h IS VXCL(upv, rel).
  LOCAL d IS rel_h:MAG.
  LOCAL v_v IS VDOT(vel, upv).
  LOCAL v_h IS VXCL(upv, vel).
  LOCAL a_hb IS st["a_hb"].
  LOCAL a_vb IS la_k_v * (a_max - g).
  LOCAL dir_h IS V(0, 0, 0).
  IF d > 0.01 {
    SET dir_h TO rel_h / d.
  }
  IF d < 30 AND h < la_gate * 1.5 {
    SET st["terminal"] TO TRUE.
  }
  LOCAL v_h_des IS V(0, 0, 0).
  LOCAL v_v_des IS 0.
  LOCAL ff IS V(0, 0, 0).
  LOCAL tau_h IS la_tau.
  IF st["terminal"] {
    SET v_h_des TO rel_h * 0.15.
    IF v_h_des:MAG > 3 {
      SET v_h_des TO v_h_des:NORMALIZED * 3.
    }
    SET v_v_des TO -MAX(la_touch, MIN(5, h * 0.2)).
    // Hold height until over the site and not drifting.
    IF (v_h:MAG > 2 OR d > 10) AND h > 2 AND h < la_gate {
      SET v_v_des TO (la_gate - h) * 0.2.
    }
    SET tau_h TO 3.
  } ELSE {
    LOCAL sp IS SQRT(2 * a_hb * d).
    SET v_h_des TO dir_h * sp.
    // Feedforward: the profile itself decelerates at a_hb.
    SET ff TO -dir_h * a_hb * MAX(0, MIN(1.5, VDOT(v_h, dir_h) / MAX(sp, 1))).
    LOCAL t_go IS MAX(3, 2 * d / MAX(v_h:MAG, 0.5)).
    LOCAL h_go IS h - la_gate.
    LOCAL prof IS -SQRT(2 * a_vb * MAX(0, h_go)).
    // Constant deceleration that reaches the gate at zero vertical speed when
    // the horizontal braking ends: v = 2 h / t.
    SET v_v_des TO MIN(0, MAX(-2 * h_go / t_go, prof)).
    // Terrain on the way: when the ground is higher than the site, stop
    // descending once it is closer than 150 m plus the stopping distance.
    IF clear_h < h - 20 AND clear_h < 150 + v_v ^ 2 / (2 * a_vb) {
      SET v_v_des TO MAX(v_v_des, MIN(10, (150 - clear_h) * 0.2)).
    }
  }
  LOCAL a IS (v_h_des - v_h) / tau_h + upv * ((v_v_des - v_v) / la_tau + g) + ff.
  IF VDOT(a, upv) < 0 {
    SET a TO VXCL(upv, a).
  }
  IF st["terminal"] {
    // Near the ground, stay nearly upright: sideways push at most 0.3 of the
    // upward push (about 17 degrees).
    LOCAL a_up IS VDOT(a, upv).
    LOCAL a_hz IS VXCL(upv, a).
    IF a_hz:MAG > 0.3 * a_up {
      SET a TO upv * a_up + a_hz * (0.3 * a_up / a_hz:MAG).
    }
  }
  RETURN a.
}

// === la_steer ===
// Direction to point: the desired thrust, leaning up as stopping the descent
// becomes urgent, and toward straight up when little thrust is wanted, so the
// ship is already pointed when it has to brake.
FUNCTION la_steer {
  PARAMETER a, upv, vel, h, g, a_max.
  LOCAL a_up IS VDOT(a, upv).
  LOCAL a_hz IS VXCL(upv, a).
  LOCAL v_v IS VDOT(vel, upv).
  LOCAL need IS 0.
  IF v_v < 0 {
    SET need TO v_v ^ 2 / (2 * MAX(h, 10)) + g.
  }
  LOCAL plan IS la_k_v * (a_max - g) + g.
  LOCAL urgency IS MIN(1, MAX(0, (need / plan - 0.5) / 0.5)).
  LOCAL lean IS g * MAX(0, 1 - a:MAG / (0.25 * a_max)).
  RETURN (a_hz + upv * MAX(a_up + lean, need * urgency)):NORMALIZED.
}

// === la_throttle ===
// Throttle for the part of the demand along where the ship points; minimum
// throttle while it points more than 20° off.
FUNCTION la_throttle {
  PARAMETER a, face_v, steer_dir, a_max, min_thr.
  IF VANG(face_v, steer_dir) > 20 {
    RETURN min_thr.
  }
  RETURN MIN(1, MAX(min_thr, VDOT(a, face_v) / a_max)).
}

// === la_clearance ===
// Lowest height above the terrain now and 2, 4 and 8 s ahead.
FUNCTION la_clearance {
  PARAMETER v_h.
  LOCAL best IS ALT:RADAR.
  FOR t IN LIST(2, 4, 8) {
    LOCAL p IS BODY:GEOPOSITIONOF(SHIP:POSITION + v_h * t).
    SET best TO MIN(best, SHIP:ALTITUDE - p:TERRAINHEIGHT).
  }
  RETURN best.
}

// === la_site_rel ===
// Direction (from the body's center, current frame) the site will be in at
// time ut: the body turns east, so it's where longitude lng + turn is now.
FUNCTION la_site_rel {
  PARAMETER ut.
  LOCAL turn IS 360 * (ut - TIME:SECONDS) / BODY:ROTATIONPERIOD.
  RETURN LATLNG(la_site:LAT, la_site:LNG + turn):POSITION - BODY:POSITION.
}

// === la_ground_at ===
// The ground under direction dir (current frame) at time ut.
FUNCTION la_ground_at {
  PARAMETER dir, ut.
  LOCAL geo IS BODY:GEOPOSITIONOF(BODY:POSITION + dir:NORMALIZED * BODY:RADIUS).
  LOCAL turn IS 360 * (ut - TIME:SECONDS) / BODY:ROTATIONPERIOD.
  RETURN LATLNG(geo:LAT, geo:LNG - turn).
}

// === la_ahead_angle ===
// Degrees (0-360) the direction x is ahead of the ship along its orbit.
FUNCTION la_ahead_angle {
  PARAMETER x.
  LOCAL r0 IS SHIP:POSITION - BODY:POSITION.
  LOCAL n IS VCRS(r0, SHIP:VELOCITY:ORBIT):NORMALIZED.
  LOCAL x_p IS VXCL(n, x).
  LOCAL ang IS VANG(r0, x_p).
  IF VDOT(x_p, VXCL(r0, SHIP:VELOCITY:ORBIT)) < 0 {
    SET ang TO 360 - ang.
  }
  RETURN ang.
}

// === la_next_pass ===
// Time the ship next passes the site's along-track position, at least
// min_ahead seconds from now. Assumes a near-circular orbit.
FUNCTION la_next_pass {
  PARAMETER min_ahead.
  LOCAL per IS SHIP:ORBIT:PERIOD.
  LOCAL t IS TIME:SECONDS + min_ahead.
  FOR iter IN RANGE(5) {
    LOCAL t_new IS TIME:SECONDS + la_ahead_angle(la_site_rel(t)) / 360 * per.
    UNTIL t_new >= TIME:SECONDS + min_ahead {
      SET t_new TO t_new + per.
    }
    SET t TO t_new.
  }
  RETURN t.
}

// === la_xtrack ===
// Distance (m, along the surface) from the ground track to the site at ut.
FUNCTION la_xtrack {
  PARAMETER ut.
  LOCAL n IS VCRS(SHIP:POSITION - BODY:POSITION, SHIP:VELOCITY:ORBIT):NORMALIZED.
  LOCAL s IS la_site_rel(ut):NORMALIZED.
  RETURN ABS(ARCSIN(VDOT(s, n))) * CONSTANT:DEGTORAD * (BODY:RADIUS + la_site_alt).
}

// === la_plane_change ===
// Node a quarter orbit before the next site pass that tilts the orbit to pass
// over the site one orbit later.
FUNCTION la_plane_change {
  LOCAL per IS SHIP:ORBIT:PERIOD.
  LOCAL t_pass IS la_next_pass(per / 4 + 180).
  LOCAL t_pc IS t_pass - per / 4.
  LOCAL s IS la_site_rel(t_pass + per).
  LOCAL n IS VCRS(SHIP:POSITION - BODY:POSITION, SHIP:VELOCITY:ORBIT):NORMALIZED.
  LOCAL r_b IS orbit_rel_pos(SHIP, t_pc, BODY).
  LOCAL v_b IS VELOCITYAT(SHIP, t_pc):ORBIT.
  LOCAL n_new IS VCRS(r_b, s):NORMALIZED.
  IF VDOT(n_new, n) < 0 {
    SET n_new TO -n_new.
  }
  LOCAL fwd IS VCRS(n_new, r_b):NORMALIZED.
  IF VDOT(fwd, v_b) < 0 {
    SET fwd TO -fwd.
  }
  LOCAL radial_v IS r_b:NORMALIZED * VDOT(v_b, r_b:NORMALIZED).
  LOCAL v_new IS fwd * VXCL(r_b, v_b):MAG + radial_v.
  RETURN orbit_node_from_vector(t_pc, v_new - v_b).
}

// === la_track_max_terrain ===
// Highest terrain along the last `arc_m` meters of ground track before the
// site, for a pass at time t_land.
FUNCTION la_track_max_terrain {
  PARAMETER t_land, arc_m.
  LOCAL r0 IS SHIP:POSITION - BODY:POSITION.
  LOCAL n IS VCRS(r0, SHIP:VELOCITY:ORBIT):NORMALIZED.
  LOCAL fwd_sign IS 1.
  IF VDOT(VCRS(n, r0), SHIP:VELOCITY:ORBIT) < 0 {
    SET fwd_sign TO -1.
  }
  LOCAL e1 IS VXCL(n, la_site_rel(t_land)):NORMALIZED.
  LOCAL e2 IS VCRS(n, e1):NORMALIZED * fwd_sign.
  LOCAL r_s IS BODY:RADIUS + la_site_alt.
  LOCAL top IS la_site_alt.
  FROM { LOCAL k IS 0. } UNTIL k * 2000 > arc_m STEP { SET k TO k + 1. } DO {
    LOCAL ang IS k * 2000 / r_s * CONSTANT:RADTODEG.
    LOCAL p IS e1 * COS(ang) - e2 * SIN(ang).
    SET top TO MAX(top, la_ground_at(p, t_land):TERRAINHEIGHT).
  }
  RETURN top.
}

// === la_plan_deorbit ===
// Deorbit burn that puts periapsis at pe_alt where braking should start, so
// braking ends over the site. Returns LEXICON(node, t_peri, v_p, a_hb).
FUNCTION la_plan_deorbit {
  PARAMETER pe_target, a_max.
  LOCAL mu IS BODY:MU.
  LOCAL per IS SHIP:ORBIT:PERIOD.
  LOCAL r_p IS BODY:RADIUS + pe_target.
  LOCAL r0 IS SHIP:ORBIT:SEMIMAJORAXIS.
  LOCAL a_t IS (r0 + r_p) / 2.
  LOCAL t_half IS CONSTANT:PI * SQRT(a_t ^ 3 / mu).
  LOCAL v_p IS SQRT(mu * (2 / r_p - 1 / a_t)).
  LOCAL g_s IS mu / (BODY:RADIUS + la_site_alt) ^ 2.
  LOCAL a_hb IS la_braking_decel(v_p, pe_target - la_site_alt - la_gate, a_max, g_s, r_p).
  LOCAL d_brk IS la_lead * v_p ^ 2 / (2 * a_hb).
  LOCAL th_b IS d_brk / (BODY:RADIUS + la_site_alt) * CONSTANT:RADTODEG.
  LOCAL t_brk IS 2 * v_p / a_hb.
  LOCAL t_land IS la_next_pass(t_half + 300).
  LOCAL t_burn IS 0.
  FOR iter IN RANGE(6) {
    LOCAL th_burn IS la_ahead_angle(la_site_rel(t_land)) - th_b - 180.
    UNTIL th_burn / 360 * per >= 120 {
      SET th_burn TO th_burn + 360.
    }
    SET t_burn TO TIME:SECONDS + th_burn / 360 * per.
    SET t_land TO t_burn + t_half + t_brk.
  }
  LOCAL r_b IS orbit_rel_pos(SHIP, t_burn, BODY):MAG.
  LOCAL v_now IS VELOCITYAT(SHIP, t_burn):ORBIT:MAG.
  LOCAL v_new IS SQRT(mu * (2 / r_b - 1 / ((r_b + r_p) / 2))).
  LOCAL nd IS NODE(t_burn, 0, 0, v_new - v_now).
  ADD nd.
  RETURN LEXICON("node", nd, "t_peri", t_burn + t_half, "v_p", v_p, "a_hb", a_hb).
}

// === la_dv_estimate ===
// Delta-v to land from the current near-circular orbit with braking from
// periapsis pe_alt: the deorbit burn, plus 1.2 times the speed at periapsis
// and 120 m/s for gravity losses and the final descent (the simulation used
// 1.05-1.3 times the speed at periapsis).
FUNCTION la_dv_estimate {
  PARAMETER pe_alt_m.
  LOCAL mu IS BODY:MU.
  LOCAL r0 IS SHIP:ORBIT:SEMIMAJORAXIS.
  LOCAL r_p IS BODY:RADIUS + pe_alt_m.
  LOCAL a_t IS (r0 + r_p) / 2.
  LOCAL deorbit IS SQRT(mu / r0) - SQRT(mu * (2 / r0 - 1 / a_t)).
  LOCAL v_p IS SQRT(mu * (2 / r_p - 1 / a_t)).
  RETURN deorbit + 1.2 * v_p + 120.
}

// === la_engine_info ===
// LEXICON("thrust", "min_thrust", "ve", "ignitions") of the active engines.
FUNCTION la_engine_info {
  LOCAL thrust IS 0.
  LOCAL min_thrust IS 0.
  LOCAL flow IS 0.
  LOCAL ign IS -1.
  FOR en IN SHIP:ENGINES {
    IF en:AVAILABLETHRUST > 0 {
      LOCAL t IS en:AVAILABLETHRUST.
      SET thrust TO thrust + t.
      LOCAL m IS en:MINTHROTTLE.
      IF en:THROTTLELOCK {
        SET m TO 1.
      }
      SET min_thrust TO min_thrust + t * MAX(m, 0.01).
      LOCAL isp IS en:ISPAT(0).
      IF isp > 0 {
        SET flow TO flow + t / isp.
      }
      LOCAL left IS en:IGNITIONS.
      IF left >= 0 AND (ign < 0 OR left < ign) {
        SET ign TO left.
      }
    }
  }
  LOCAL ve IS 0.
  IF flow > 0 {
    SET ve TO thrust / flow * CONSTANT:G0.
  }
  RETURN LEXICON("thrust", thrust, "min_thrust", min_thrust, "ve", ve, "ignitions", ign).
}

// === la_set_warp ===
// Physics warp level (0 = off, 1 = 2x, 2 = 3x).
FUNCTION la_set_warp {
  PARAMETER level.
  IF KUNIVERSE:TIMEWARP:WARP <> level OR KUNIVERSE:TIMEWARP:MODE <> "PHYSICS" {
    IF KUNIVERSE:TIMEWARP:MODE <> "PHYSICS" {
      SET KUNIVERSE:TIMEWARP:WARP TO 0.
      SET KUNIVERSE:TIMEWARP:MODE TO "PHYSICS".
    }
    SET KUNIVERSE:TIMEWARP:WARP TO level.
  }
}

// === la_descend ===
// Braking burn from just before braking starts to touchdown.
FUNCTION la_descend {
  PARAMETER a_hb_plan, min_thr.
  LOCAL st IS LEXICON("a_hb", a_hb_plan, "terminal", FALSE).
  LOCAL leg IS SHIP:ALTITUDE - SHIP:BOUNDS:BOTTOMALT.
  LOCAL r_site IS BODY:RADIUS + la_site_alt.
  LOCAL burning IS FALSE.
  LOCAL ullage IS FALSE.
  LOCAL t_lit IS 0.
  LOCAL gear_down IS FALSE.
  LOCAL said_gate IS FALSE.
  LOCAL max_turn IS 0.
  LOCAL flew_ok IS TRUE.
  SET la_steer_vec TO -SHIP:VELOCITY:SURFACE:NORMALIZED.
  SET la_thr TO 0.
  LOCK STEERING TO la_steer_vec.
  LOCK THROTTLE TO la_thr.

  UNTIL SHIP:STATUS = "LANDED" OR SHIP:STATUS = "SPLASHED" {
    LOCAL upv IS SHIP:UP:VECTOR.
    LOCAL vel IS SHIP:VELOCITY:SURFACE.
    // Height is the altitude difference and distance is along the surface, so
    // the curve of the ground doesn't count as height to lose.
    LOCAL h IS SHIP:ALTITUDE - la_site_alt - leg.
    LOCAL d IS VANG(SHIP:POSITION - BODY:POSITION, la_site:POSITION - BODY:POSITION) * CONSTANT:DEGTORAD * r_site.
    LOCAL rel IS VXCL(upv, la_site:POSITION):NORMALIZED * d - upv * h.
    LOCAL g IS BODY:MU / (SHIP:POSITION - BODY:POSITION):SQRMAGNITUDE.
    LOCAL v_h IS VXCL(upv, vel).
    IF SHIP:AVAILABLETHRUST = 0 {
      IF NOT burning OR TIME:SECONDS - t_lit > 3 {
        flog("ERROR: no thrust available (out of fuel or engine failure) at " + ROUND(h) + " m above the site.").
        SET flew_ok TO FALSE.
        BREAK.
      }
    } ELSE {
      LOCAL a_max IS SHIP:AVAILABLETHRUST / SHIP:MASS.

      IF NOT burning {
        // Pick the braking deceleration for where we are now; start braking
        // at the stopping distance (or if the ground is getting close).
        SET st["a_hb"] TO la_braking_decel(v_h:MAG, h - la_gate, a_max, g, (SHIP:POSITION - BODY:POSITION):MAG).
        LOCAL d_start IS la_lead * v_h:MAG ^ 2 / (2 * st["a_hb"]).
        LOCAL t_to_start IS (d - d_start) / MAX(v_h:MAG, 1).
        SET la_steer_vec TO la_steer(la_guidance(rel, upv, vel, h, a_max, g, st, 1E9), upv, vel, h, g, a_max).
        IF t_to_start > 40 {
          la_set_warp(2).
        } ELSE {
          la_set_warp(0).
        }
        IF NOT ullage AND t_to_start < 12 {
          SET ullage TO burn_ullage_start().
          IF NOT ullage {
            SET ullage TO TRUE. // nothing to settle; don't ask again
          }
        }
        IF d <= d_start OR ALT:RADAR < 1000 {
          la_set_warp(0).
          flog("Braking: " + ROUND(d / 1000, 1) + " km out, " + ROUND(h) + " m above the site, "
            + ROUND(v_h:MAG) + " m/s, decelerating at " + ROUND(st["a_hb"], 1) + " m/s² (" + burn_rcs_text() + ").").
          SET burning TO TRUE.
          SET t_lit TO TIME:SECONDS.
        }
        PRINT "Braking in " + ROUND(t_to_start) + " s     " AT (0, TERMINAL:HEIGHT - 3).
      }

      IF burning {
        LOCAL clear_h IS la_clearance(v_h).
        LOCAL a IS la_guidance(rel, upv, vel, h, a_max, g, st, clear_h).
        SET la_steer_vec TO la_steer(a, upv, vel, h, g, a_max).
        LOCAL thr IS la_throttle(a, SHIP:FACING:VECTOR, la_steer_vec, a_max, min_thr).
        // Real Fuels needs some throttle to ignite; hold it until lit.
        IF TIME:SECONDS - t_lit < 2 {
          SET thr TO MAX(thr, 0.15).
        }
        SET la_thr TO thr.
        // The ullage push is over once lit; this also puts RCS back off, so
        // steering doesn't burn RCS propellant for the rest of the descent.
        IF ullage AND TIME:SECONDS - t_lit > 1.5 {
          burn_ullage_stop().
          SET ullage TO FALSE.
        }
        // Physics warp through the long, high part of the braking.
        IF TIME:SECONDS - t_lit > 5 AND NOT st["terminal"] AND h > 3000 AND d > 15000 {
          la_set_warp(2).
        } ELSE {
          la_set_warp(0).
        }
        SET max_turn TO MAX(max_turn, SHIP:ANGULARVEL:MAG * CONSTANT:RADTODEG).
        IF NOT gear_down AND ALT:RADAR < 1000 {
          GEAR ON.
          SET gear_down TO TRUE.
        }
        IF st["terminal"] AND NOT said_gate {
          SET said_gate TO TRUE.
          flog("Over the site, " + ROUND(h) + " m up: about "
            + ROUND(la_engine_info()["ve"] * LN(SHIP:MASS / SHIP:DRYMASS)) + " m/s left (" + burn_rcs_text() + ").").
        }
        PRINT "Site " + ROUND(d) + " m away, " + ROUND(h) + " m below. Speed "
          + ROUND(v_h:MAG, 1) + " across, " + ROUND(VDOT(vel, upv), 1) + " up.     " AT (0, TERMINAL:HEIGHT - 3).
        IF st["terminal"] {
          PRINT "Final descent.            " AT (0, TERMINAL:HEIGHT - 2).
        }
      }
    }
    WAIT 0.
  }

  la_set_warp(0).
  burn_ullage_stop().
  SET la_thr TO 0.
  SET la_steer_vec TO SHIP:UP:VECTOR.
  WAIT 3.
  UNLOCK THROTTLE.
  SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.
  UNLOCK STEERING.
  flog("Fastest turn during the descent: " + ROUND(max_turn, 1) + "°/s (land_at needs about 6°/s); " + burn_rcs_text() + ".").
  RETURN flew_ok AND (SHIP:STATUS = "LANDED" OR SHIP:STATUS = "SPLASHED").
}

// === Main ===
flog_start("land_at").

IF tgt_lat = "none" {
  IF NOT EXISTS("0:/landing_target.ks") {
    flog("No site given and no landing_target.ks: run science_planner/landing_site.py, or pass a latitude and longitude.").
  } ELSE {
    RUNPATH("0:/landing_target.ks").
    IF landing_target["body"] <> BODY:NAME {
      flog("landing_target.ks is for " + landing_target["body"] + ", but we're orbiting " + BODY:NAME + ".").
    } ELSE {
      SET tgt_lat TO landing_target["lat"].
      SET tgt_lng TO landing_target["lng"].
      flog("Target: " + landing_target["biome"] + " (" + ROUND(landing_target["science"]) + " science).").
    }
  }
}

LOCAL ok IS tgt_lat <> "none".
IF ok AND BODY:ATM:EXISTS {
  flog(BODY:NAME + " has an atmosphere; land_at only handles airless bodies.").
  SET ok TO FALSE.
}
// Already deorbited (e.g. run again after an error): go straight to the descent.
LOCAL resume IS ok AND SHIP:STATUS = "SUB_ORBITAL" AND SHIP:ORBIT:PERIAPSIS < 30000.
IF resume {
  flog("Already on a descent (periapsis " + ROUND(SHIP:ORBIT:PERIAPSIS / 1000, 1) + " km): skipping the plane change and deorbit burn.").
}
IF ok AND NOT resume AND (SHIP:STATUS <> "ORBITING" OR SHIP:ORBIT:ECCENTRICITY > 0.05) {
  flog("Start from a near-circular orbit around " + BODY:NAME + " (status " + SHIP:STATUS
    + ", eccentricity " + ROUND(SHIP:ORBIT:ECCENTRICITY, 3) + ").").
  SET ok TO FALSE.
}

LOCAL eng_info IS la_engine_info().
LOCAL pe_alt IS 0.
LOCAL need_pc IS FALSE.
IF ok {
  SET la_site TO LATLNG(tgt_lat, tgt_lng).
  SET la_site_alt TO la_site:TERRAINHEIGHT.
  flog("Site " + ROUND(tgt_lat, 3) + ", " + ROUND(tgt_lng, 3) + ", terrain " + ROUND(la_site_alt) + " m.").
  IF eng_info["thrust"] = 0 {
    flog("No active engine: stage to the landing engine first.").
    SET ok TO FALSE.
  }
}
IF ok AND NOT resume {
  LOCAL g_s IS BODY:MU / (BODY:RADIUS + la_site_alt) ^ 2.
  LOCAL t_pass IS la_next_pass(SHIP:ORBIT:PERIOD / 4 + 180).
  SET need_pc TO la_xtrack(t_pass + SHIP:ORBIT:PERIOD) > la_max_xtrack.
  // Periapsis where braking starts: 5 km above the site and 2 km above the
  // highest terrain on the approach.
  SET pe_alt TO la_site_alt + 5000.
  LOCAL top IS la_track_max_terrain(t_pass + SHIP:ORBIT:PERIOD, 60000).
  SET pe_alt TO MAX(pe_alt, top + 2000).
  IF SHIP:ORBIT:PERIAPSIS < pe_alt + 2000 {
    flog("Orbit too low: raise it above " + ROUND((pe_alt + 2000) / 1000, 1) + " km (highest terrain on the approach " + ROUND(top) + " m).").
    SET ok TO FALSE.
  }
  LOCAL dv_need IS la_dv_estimate(pe_alt).
  LOCAL ign_need IS 2.
  IF need_pc {
    SET ign_need TO 3.
  }
  LOCAL dv_have IS eng_info["ve"] * LN(SHIP:MASS / SHIP:DRYMASS).
  LOCAL m_land IS SHIP:MASS * CONSTANT:E ^ (-dv_need / eng_info["ve"]).
  LOCAL twr IS eng_info["thrust"] / SHIP:MASS / g_s.
  flog("Thrust " + ROUND(eng_info["thrust"]) + " kN (TWR " + ROUND(twr, 1) + " here at the site), about "
    + ROUND(dv_have) + " m/s available, about " + ROUND(dv_need) + " m/s needed.").
  IF twr < 1.5 {
    flog("TWR at the site must be at least 1.5.").
    SET ok TO FALSE.
  }
  IF eng_info["min_thrust"] / m_land > 0.9 * g_s {
    flog("Minimum thrust (" + ROUND(eng_info["min_thrust"]) + " kN) can't hover at landing mass: land_at needs an engine that throttles lower.").
    SET ok TO FALSE.
  }
  IF dv_have < dv_need {
    flog("Not enough delta-v to land: lower the orbit first, or refuel.").
    SET ok TO FALSE.
  }
  IF eng_info["ignitions"] >= 0 AND eng_info["ignitions"] < ign_need {
    flog("Needs " + ign_need + " ignitions; the engine has " + eng_info["ignitions"] + ".").
    SET ok TO FALSE.
  }
}

IF ok {
  LOCAL old_ipu IS CONFIG:IPU.
  SET CONFIG:IPU TO MAX(CONFIG:IPU, 2000).
  IF HASNODE {
    flog("Removing existing maneuver nodes.").
    UNTIL NOT HASNODE {
      REMOVE NEXTNODE.
      WAIT 0.
    }
  }
  LOCAL t_peri IS TIME:SECONDS + SHIP:ORBIT:ETA:PERIAPSIS.
  LOCAL a_hb IS 1.
  IF NOT resume {
    IF need_pc {
      LOCAL pc IS la_plane_change().
      flog("Plane change: " + ROUND(pc:DELTAV:MAG, 1) + " m/s.").
      execute_maneuver_node(pc).
    }
    LOCAL plan IS la_plan_deorbit(pe_alt, eng_info["thrust"] / SHIP:MASS).
    flog("Deorbit: " + ROUND(plan["node"]:DELTAV:MAG, 1) + " m/s, periapsis " + ROUND(pe_alt / 1000, 1)
      + " km, braking from " + ROUND(plan["v_p"]) + " m/s.").
    // Check again now the burn is known (and after any plane change): once
    // deorbited there is no going back.
    LOCAL dv_now IS eng_info["ve"] * LN(SHIP:MASS / SHIP:DRYMASS).
    LOCAL dv_plan IS plan["node"]:DELTAV:MAG + 1.2 * plan["v_p"] + 120.
    IF dv_now < dv_plan {
      flog("Not enough delta-v to land: about " + ROUND(dv_now) + " m/s left, about " + ROUND(dv_plan)
        + " m/s needed. Deorbit node removed.").
      REMOVE plan["node"].
      SET ok TO FALSE.
    } ELSE {
      execute_maneuver_node(plan["node"]).
      SET t_peri TO plan["t_peri"].
      SET a_hb TO plan["a_hb"].
    }
  }
  IF ok {
    flog("Coasting to the braking point.").
    IF t_peri - TIME:SECONDS > 150 AND SHIP:ORBIT:ETA:PERIAPSIS < SHIP:ORBIT:PERIOD / 2 {
      WARPTO(t_peri - 120).
      WAIT UNTIL KUNIVERSE:TIMEWARP:ISSETTLED AND TIME:SECONDS >= t_peri - 121.
    }
    LOCAL min_thr IS eng_info["min_thrust"] / eng_info["thrust"].
    IF la_descend(a_hb, min_thr) {
      LOCAL miss IS VXCL(SHIP:UP:VECTOR, la_site:POSITION):MAG.
      LOCAL dv_left IS eng_info["ve"] * LN(SHIP:MASS / SHIP:DRYMASS).
      flog("Landed " + ROUND(miss) + " m from the site, about " + ROUND(dv_left) + " m/s left.").
    }
  }
  SET CONFIG:IPU TO old_ipu.
}
