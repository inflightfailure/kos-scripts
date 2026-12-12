// brachistochrone.ks
// Flip-and-burn transfer to another body: thrust straight at it, flip halfway,
// brake to a stop just outside it, then burn sideways into a circular orbit.
// Needs a torch drive: see the delta-v table below.
//
// Usage, with the engines staged and active:
//   RUNPATH("brachistochrone", "Duna").           at 1 g
//   RUNPATH("brachistochrone", "Duna", 0.3).      at 0.3 g
//   RUNPATH("brachistochrone", "Mun", 1, 50000).  stop 50 km up
//   RUNPATH("brachistochrone", "Duna", 1, -1, FALSE).  no thrust warp
// With no body name it uses the targeted body.
//
// Parameters: body name, acceleration in g (capped at what the engines give),
// orbit altitude in m (-1: the default, which keeps the body's gravity there
// under a third of the acceleration and clears the atmosphere), and whether to
// try on-rails warp while thrusting (KSP Interstellar engines keep thrusting
// in time warp with SAS on; others don't, and the script falls back to 4x
// physics warp when it sees no thrust).
//
// Rest to rest over a distance d at acceleration a: delta-v 2*sqrt(d*a), time
// 2*sqrt(d/a). The script brakes at 90% of a to keep a margin, which takes
// about 3% less delta-v and 3% more time. On top come escaping the departure
// body, matching the target's velocity and the final circular orbit (a few
// km/s at most). At the closest approach (Duna and Jool):
//
//   Kerbin -> Mun (12 Mm)      0.1 g: 6.9 km/s, 1.9 h    1 g: 22 km/s, 37 min
//   Kerbin -> Duna (6.1 Gm)    0.1 g: 154 km/s, 44 h     1 g: 488 km/s, 14 h
//   Kerbin -> Laythe (52 Gm)   0.1 g: 451 km/s, 21 days  1 g: 1,425 km/s, 40 h
//
// The README has the full table and the mass ratios for the installed engines.
// The trip is a straight line: it refuses one that passes close to the Sun,
// and it doesn't steer around moons on the way.

PARAMETER tgt_name IS "", accel_g IS 1, orbit_alt IS -1, thrust_warp IS TRUE.

RUNONCEPATH("flightlog").
RUNONCEPATH("execute_burn").

// === Tuning ===
GLOBAL bc_k_b IS 0.9.        // brake at this fraction of the acceleration
GLOBAL bc_tau IS 5.          // s, velocity-error time constant
GLOBAL bc_align IS 20.       // degrees off before throttling down
GLOBAL bc_reaim IS 3.        // degrees of drift before leaving a warp leg to re-aim
GLOBAL bc_warp_event IS 300. // s: no warp within this of the flip or the end
GLOBAL bc_sun_clear IS 10.   // refuse a line passing within this many Sun radii

// Steering and throttle the locks follow.
GLOBAL bc_steer_v IS SHIP:FACING:VECTOR.
GLOBAL bc_thr IS 0.

// === bc_brake_speed ===
// Closing speed from which braking at a_b stops d_go further on (at r_stop
// from the target's centre), after d_lead metres allowed for the flip, while
// the target's gravity (mu) pulls the ship in from d.
FUNCTION bc_brake_speed {
  PARAMETER d_go, d_lead, a_b, mu, r_stop, d.
  LOCAL pull IS mu * (1 / r_stop - 1 / MAX(d, r_stop)).
  RETURN SQRT(MAX(0, 2 * a_b * MAX(0, d_go - d_lead) - 2 * pull)).
}

// === bc_thrust_vector ===
// Thrust acceleration giving the ship acceleration f against relative gravity
// g, at most a_lim: gravity is cancelled first and f scaled to fit.
FUNCTION bc_thrust_vector {
  PARAMETER f, g, a_lim.
  LOCAL want IS f - g.
  IF want:MAG <= a_lim {
    RETURN want.
  }
  LOCAL ff IS f * f.
  LOCAL fg IS f * g.
  LOCAL disc IS fg * fg - ff * (g * g - a_lim * a_lim).
  IF ff < 1e-12 OR disc < 0 {
    RETURN want:NORMALIZED * a_lim.
  }
  LOCAL k IS (fg + SQRT(disc)) / ff.
  IF k < 0 {
    RETURN want:NORMALIZED * a_lim.
  }
  RETURN k * f - g.
}

// === bc_guidance ===
// Thrust acceleration vector for the transfer. x, u: ship position and
// velocity relative to the target; g_rel: gravity on the ship minus gravity on
// the target; mu: the target's. A velocity field: toward the target at the
// speed braking can stop from, so the ship accelerates flat out, flips where
// it meets that curve and follows it in. t_turn: seconds the flip takes.
// Before the flip the curve allows for flying t_turn seconds at the current
// speed; after it that allowance shrinks with the square of the speed.
// st: LEXICON with "flipped" (latched) and "s_flip"; "d_go", "s" (closing
// speed) and "v_s" (curve speed) are written back.
FUNCTION bc_guidance {
  PARAMETER x, u, g_rel, a_lim, r_stop, mu, t_turn, st.
  LOCAL d IS x:MAG.
  LOCAL xh IS x / d.
  LOCAL d_go IS MAX(0, d - r_stop).
  LOCAL s IS -(u * xh).
  LOCAL a_b IS bc_k_b * a_lim.
  LOCAL s_pos IS MAX(0, s).
  LOCAL d_lead IS s_pos * t_turn.
  IF st["flipped"] {
    SET d_lead TO t_turn * s_pos * MIN(1, s_pos / st["s_flip"]).
  }
  LOCAL v_s IS bc_brake_speed(d_go, d_lead, a_b, mu, r_stop, d).
  LOCAL v_des IS -xh * v_s.
  LOCAL ff IS xh * a_b * MIN(1, s_pos / MAX(v_s, 1)).
  LOCAL f IS (v_des - u) / bc_tau + ff.
  LOCAL thrust IS bc_thrust_vector(f, g_rel, a_lim).
  IF NOT st["flipped"] AND thrust * xh > 0 AND s > 0.5 * v_s {
    SET st["flipped"] TO TRUE.
    SET st["s_flip"] TO MAX(s, 1).
  }
  SET st["d_go"] TO d_go.
  SET st["s"] TO s.
  SET st["v_s"] TO v_s.
  RETURN thrust.
}

// === bc_throttle ===
// Throttle for thrust acceleration vector thrust; a_full is the acceleration
// at full throttle. Minimum throttle while more than align degrees off, so a
// Real Fuels engine stays lit through the flip.
FUNCTION bc_throttle {
  PARAMETER face_v, thrust, a_full, min_thr, align.
  IF thrust:MAG < 1e-6 OR VANG(face_v, thrust) > align {
    RETURN min_thr.
  }
  RETURN MIN(1, MAX(min_thr, (face_v * thrust) / a_full)).
}

// === bc_time_to_flip ===
// Seconds of full acceleration a until closing speed s meets the braking
// curve sqrt(2 a_b d_go).
FUNCTION bc_time_to_flip {
  PARAMETER d_go, s, a, a_b.
  LOCAL qa IS a * (a + a_b).
  LOCAL qb IS 2 * s * (a + a_b).
  LOCAL qc IS s * s - 2 * a_b * d_go.
  IF qc >= 0 {
    RETURN 0.
  }
  RETURN (-qb + SQRT(qb * qb - 4 * qa * qc)) / (2 * qa).
}

// === bc_estimate ===
// LIST(delta-v, time, peak speed) for a rest-to-rest trip of dist with
// acceleration a and braking at bc_k_b * a.
FUNCTION bc_estimate {
  PARAMETER dist, a.
  LOCAL v_peak IS SQRT(2 * bc_k_b * a * dist / (1 + bc_k_b)).
  RETURN LIST(2 * v_peak, v_peak / a + v_peak / (bc_k_b * a), v_peak).
}

// === bc_circ_guidance ===
// Thrust acceleration vector from near rest to a circular orbit heading east
// at the current radius, and the velocity error left (m/s): LIST(thrust, err).
FUNCTION bc_circ_guidance {
  PARAMETER x, u, g_rel, a_lim, mu, east.
  LOCAL r IS x:MAG.
  LOCAL rh IS x / r.
  LOCAL v_des IS east * SQRT(mu / r).
  LOCAL u_t IS VXCL(rh, u):MAG.
  LOCAL f IS (v_des - u) / bc_tau - rh * (u_t * u_t / r).
  RETURN LIST(bc_thrust_vector(f, g_rel, a_lim), (v_des - u):MAG).
}

// === bc_abs_vel ===
// Velocity of a vessel or body relative to the Sun (orbital velocities added
// up the chain of parent bodies).
FUNCTION bc_abs_vel {
  PARAMETER orb.
  IF NOT orb:HASBODY {
    RETURN V(0, 0, 0).
  }
  RETURN orb:VELOCITY:ORBIT + bc_abs_vel(orb:BODY).
}

// === bc_acc ===
// Gravitational acceleration of a vessel or body as KSP's patched conics
// apply it: its parent's pull plus the parent's own acceleration.
FUNCTION bc_acc {
  PARAMETER orb.
  IF NOT orb:HASBODY {
    RETURN V(0, 0, 0).
  }
  LOCAL par IS orb:BODY.
  LOCAL r IS orb:POSITION - par:POSITION.
  RETURN -par:MU * r / r:MAG ^ 3 + bc_acc(par).
}

// === bc_star ===
// The body at the top of the parent chain (the Sun in the stock system).
FUNCTION bc_star {
  LOCAL b IS SHIP:BODY.
  UNTIL NOT b:HASBODY {
    SET b TO b:BODY.
  }
  RETURN b.
}

// === bc_east ===
// Unit vector east along the target's surface under the ship, horizontal.
FUNCTION bc_east {
  PARAMETER tgt, x.
  LOCAL geo IS tgt:GEOPOSITIONOF(SHIP:POSITION).
  LOCAL p0 IS tgt:GEOPOSITIONLATLNG(geo:LAT, geo:LNG):ALTITUDEPOSITION(0).
  LOCAL p1 IS tgt:GEOPOSITIONLATLNG(geo:LAT, geo:LNG + 0.1):ALTITUDEPOSITION(0).
  RETURN VXCL(x, p1 - p0):NORMALIZED.
}

// === bc_set_warp ===
// Time warp: mode "RAILS" or "PHYSICS", level 0 for none.
FUNCTION bc_set_warp {
  PARAMETER mode, level.
  IF level = 0 {
    IF KUNIVERSE:TIMEWARP:WARP <> 0 {
      SET KUNIVERSE:TIMEWARP:WARP TO 0.
    }
    RETURN.
  }
  IF KUNIVERSE:TIMEWARP:MODE <> mode {
    SET KUNIVERSE:TIMEWARP:WARP TO 0.
    WAIT UNTIL KUNIVERSE:TIMEWARP:ISSETTLED.
    SET KUNIVERSE:TIMEWARP:MODE TO mode.
  }
  IF KUNIVERSE:TIMEWARP:WARP <> level {
    SET KUNIVERSE:TIMEWARP:WARP TO level.
  }
}

// === bc_rails_level ===
// Highest on-rails warp level whose rate leaves at least 30 real seconds
// before an event t_ev game seconds away.
FUNCTION bc_rails_level {
  PARAMETER t_ev.
  LOCAL rates IS KUNIVERSE:TIMEWARP:RAILSRATELIST.
  LOCAL level IS 0.
  FROM { LOCAL i IS 1. } UNTIL i >= rates:LENGTH STEP { SET i TO i + 1. } DO {
    IF rates[i] <= t_ev / 30 {
      SET level TO i.
    }
  }
  RETURN level.
}

// === bc_state ===
// LIST(x, u, g_rel): ship position, velocity and gravity relative to tgt.
FUNCTION bc_state {
  PARAMETER tgt.
  RETURN LIST(-tgt:POSITION, bc_abs_vel(SHIP) - bc_abs_vel(tgt), bc_acc(SHIP) - bc_acc(tgt)).
}

// === bc_hold_steering ===
// Back from a warp leg: SAS off and the kOS steering locks on again.
FUNCTION bc_hold_steering {
  SAS OFF.
  LOCK STEERING TO bc_steer_v.
}

// === Main ===
flog_start("brachistochrone").
LOCAL ok IS TRUE.
LOCAL tgt IS 0.
LOCAL old_ipu IS CONFIG:IPU.
LOCAL t_turn IS 60.
IF tgt_name = "" {
  IF HASTARGET AND TARGET:ISTYPE("Body") {
    SET tgt TO TARGET.
  } ELSE {
    flog("Give a body name, or target a body.").
    SET ok TO FALSE.
  }
} ELSE IF BODYEXISTS(tgt_name) {
  SET tgt TO BODY(tgt_name).
} ELSE {
  flog("No body called " + tgt_name + ".").
  SET ok TO FALSE.
}
IF ok AND tgt:NAME = SHIP:BODY:NAME {
  flog("Already in " + tgt:NAME + "'s sphere of influence.").
  SET ok TO FALSE.
}

LOCAL eng_info IS burn_engine_info().
LOCAL a_lim IS 0.
LOCAL r_stop IS 0.
LOCAL min_thr IS 0.01.
IF ok AND eng_info["thrust"] <= 0 {
  flog("No active engines: stage until the torch drive is active.").
  SET ok TO FALSE.
}
IF ok {
  LOCAL a_full IS eng_info["thrust"] / SHIP:MASS.
  SET a_lim TO MIN(accel_g * CONSTANT:G0, a_full).
  IF a_lim < 0.99 * accel_g * CONSTANT:G0 {
    flog("The engines give " + ROUND(a_full / CONSTANT:G0, 2) + " g; using that.").
  }
  SET min_thr TO MAX(0.01, eng_info["min_thrust"] / eng_info["thrust"]).
  IF orbit_alt < 0 {
    LOCAL atm_top IS 0.
    IF tgt:ATM:EXISTS {
      SET atm_top TO tgt:ATM:HEIGHT + 10000.
    }
    SET orbit_alt TO MAX(MAX(atm_top, 0.2 * tgt:RADIUS), SQRT(3 * tgt:MU / a_lim) - tgt:RADIUS).
  }
  SET r_stop TO tgt:RADIUS + orbit_alt.
  IF r_stop > 0.5 * tgt:SOIRADIUS {
    flog("A " + ROUND(orbit_alt / 1000) + " km orbit is too far out for " + tgt:NAME + "'s sphere of influence: use more acceleration.").
    SET ok TO FALSE.
  }
  IF tgt:MU / r_stop ^ 2 > a_lim / 2 {
    flog(tgt:NAME + "'s gravity at " + ROUND(orbit_alt / 1000) + " km is more than half the acceleration: stop higher.").
    SET ok TO FALSE.
  }
}
IF ok {
  LOCAL st0 IS bc_state(tgt).
  LOCAL dist IS st0[0]:MAG - r_stop.
  LOCAL est IS bc_estimate(dist, a_lim).
  LOCAL extra IS st0[1]:MAG + SQRT(tgt:MU / r_stop).
  IF SHIP:BODY:HASBODY {
    // Escape from the body the ship starts around.
    SET extra TO extra + SQRT(2 * SHIP:BODY:MU / (SHIP:BODY:RADIUS + SHIP:ALTITUDE)).
  }
  LOCAL dv_need IS 1.03 * est[0] + extra.
  LOCAL dv_have IS eng_info["ve"] * LN(SHIP:MASS / SHIP:DRYMASS).
  LOCAL t_text IS ROUND(est[1] / 3600, 1) + " h".
  IF est[1] < 7200 {
    SET t_text TO ROUND(est[1] / 60) + " min".
  }
  flog("To " + tgt:NAME + ": " + ROUND(dist / 1e6, 1) + " Mm at " + ROUND(a_lim / CONSTANT:G0, 2) + " g, about "
    + ROUND(dv_need / 1000, 1) + " km/s and " + t_text + ", peak " + ROUND(est[2] / 1000, 1) + " km/s; stopping "
    + ROUND(orbit_alt / 1000) + " km up. Delta-v available: about " + ROUND(dv_have / 1000, 1) + " km/s.").
  IF dv_have < dv_need {
    flog("Not enough delta-v: use less acceleration, or wait for a closer approach.").
    SET ok TO FALSE.
  }
  IF SHIP:BODY:HASBODY {
    LOCAL g_here IS SHIP:BODY:MU / (SHIP:BODY:RADIUS + SHIP:ALTITUDE) ^ 2.
    IF a_lim < 1.5 * g_here {
      flog("Gravity here is " + ROUND(g_here, 2) + " m/s2; the transfer needs at least 1.5 times that. Raise the orbit first.").
      SET ok TO FALSE.
    }
  }
  // The straight line must not pass close to the Sun.
  LOCAL star IS bc_star().
  LOCAL seg IS tgt:POSITION.
  LOCAL sun_p IS star:POSITION.
  LOCAL k IS MIN(1, MAX(0, (sun_p * seg) / (seg * seg))).
  LOCAL sun_d IS (sun_p - k * seg):MAG.
  IF sun_d < bc_sun_clear * star:RADIUS {
    flog("The line to " + tgt:NAME + " passes " + ROUND(sun_d / 1e9, 1) + " Gm from " + star:NAME + ": wait until the planets are on the same side.").
    SET ok TO FALSE.
  }
  IF eng_info["ignitions"] = 0 {
    flog("The engines have no ignitions left.").
    SET ok TO FALSE.
  }
}

IF ok {
  SET CONFIG:IPU TO MAX(CONFIG:IPU, 2000).
  SAS OFF.
  IF HASNODE {
    flog("Removing existing maneuver nodes.").
    UNTIL NOT HASNODE {
      REMOVE NEXTNODE.
      WAIT 0.
    }
  }

  // Leave from the side of the orbit facing the target, so the line doesn't
  // go through the departure body.
  IF SHIP:BODY:HASBODY AND VANG(SHIP:UP:VECTOR, tgt:POSITION) > 70 {
    flog("Waiting until " + tgt:NAME + " is above the horizon.").
    UNTIL VANG(SHIP:UP:VECTOR, tgt:POSITION) < 70 {
      IF VANG(SHIP:UP:VECTOR, tgt:POSITION) > 85 {
        bc_set_warp("RAILS", 3).
      } ELSE {
        bc_set_warp("RAILS", 0).
      }
      WAIT 0.5.
    }
    bc_set_warp("RAILS", 0).
    WAIT UNTIL KUNIVERSE:TIMEWARP:ISSETTLED.
  }

  LOCAL st IS LEXICON("flipped", FALSE, "s_flip", 1, "d_go", 0, "s", 0, "v_s", 0).
  LOCAL sv IS bc_state(tgt).
  SET bc_steer_v TO bc_guidance(sv[0], sv[1], sv[2], a_lim, r_stop, tgt:MU, 60, st).
  LOCK STEERING TO bc_steer_v.
  SET bc_thr TO 0.
  LOCK THROTTLE TO bc_thr.

  // Turn to the burn direction, timing the turn to size the flip allowance.
  LOCAL ang0 IS VANG(SHIP:FACING:VECTOR, bc_steer_v).
  LOCAL t0 IS TIME:SECONDS.
  UNTIL VANG(SHIP:FACING:VECTOR, bc_steer_v) < 2 OR TIME:SECONDS - t0 > 300 {
    SET sv TO bc_state(tgt).
    SET bc_steer_v TO bc_guidance(sv[0], sv[1], sv[2], a_lim, r_stop, tgt:MU, 60, st).
    WAIT 0.
  }
  IF ang0 > 45 {
    SET t_turn TO MAX(20, 1.3 * 180 / (ang0 / MAX(1, TIME:SECONDS - t0))).
  }
  flog("Flip allowance " + ROUND(t_turn) + " s (turned " + ROUND(ang0) + " degrees in " + ROUND(TIME:SECONDS - t0) + " s).").

  IF NOT burn_check_ignitions() {
    SET ok TO FALSE.
  }
}

IF ok {
  LOCAL m0 IS SHIP:MASS.
  LOCAL t_start IS TIME:SECONDS.
  IF burn_ullage_start() {
    burn_wait_settled(10).
  }
  SET bc_thr TO MIN(1, a_lim / (SHIP:AVAILABLETHRUST / SHIP:MASS)).
  LOCAL t_lit IS TIME:SECONDS.
  LOCAL ullage_on IS burn_rcs_was <> "unset".
  LOCAL st IS LEXICON("flipped", FALSE, "s_flip", 1, "d_go", 0, "s", 0, "v_s", 0).
  LOCAL phase IS "transfer".
  LOCAL warp_mode IS "none".
  LOCAL rails_ok IS thrust_warp.
  LOCAL rails_t0 IS 0.
  LOCAL rails_real0 IS 0.
  LOCAL rails_u0 IS V(0, 0, 0).
  LOCAL t_flip IS -1.
  LOCAL said_flip_done IS FALSE.
  LOCAL next_tenth IS 1.
  LOCAL dist0 IS 0.
  LOCAL soi_was IS SHIP:BODY:NAME.
  LOCAL t_circ IS -1.
  LOCAL done IS FALSE.
  CLEARSCREEN.
  UNTIL done {
    LOCAL sv IS bc_state(tgt).
    LOCAL x IS sv[0].
    LOCAL u IS sv[1].
    LOCAL g_rel IS sv[2].
    IF SHIP:AVAILABLETHRUST <= 0 {
      flog("ERROR: no thrust (out of propellant or the engine stopped), "
        + ROUND(x:MAG / 1000) + " km from " + tgt:NAME + " at " + ROUND(u:MAG) + " m/s.").
      SET ok TO FALSE.
      BREAK.
    }
    LOCAL a_full IS SHIP:AVAILABLETHRUST / SHIP:MASS.
    IF ullage_on AND TIME:SECONDS - t_lit > 1.5 {
      burn_ullage_stop().
      SET ullage_on TO FALSE.
    }
    IF SHIP:BODY:NAME <> soi_was {
      flog("Entered " + SHIP:BODY:NAME + "'s sphere of influence, " + ROUND(x:MAG / 1e6, 1) + " Mm from " + tgt:NAME
        + " at " + ROUND(u:MAG / 1000, 1) + " km/s.").
      SET soi_was TO SHIP:BODY:NAME.
    }
    LOCAL thrust IS V(0, 0, 0).
    LOCAL t_ev IS 0.
    IF phase = "transfer" {
      SET thrust TO bc_guidance(x, u, g_rel, a_lim, r_stop, tgt:MU, t_turn, st).
      IF dist0 = 0 {
        SET dist0 TO st["d_go"].
      }
      IF st["flipped"] {
        SET t_ev TO st["s"] / (bc_k_b * a_lim).
        IF t_flip < 0 {
          SET t_flip TO TIME:SECONDS.
          flog("Flip: " + ROUND(st["d_go"] / 1e6, 2) + " Mm to go at " + ROUND(st["s"] / 1000, 1) + " km/s.").
        }
      } ELSE {
        SET t_ev TO bc_time_to_flip(st["d_go"], st["s"], a_lim, bc_k_b * a_lim).
      }
      IF t_flip > 0 AND NOT said_flip_done AND VANG(SHIP:FACING:VECTOR, thrust) < bc_align {
        flog("Flip took " + ROUND(TIME:SECONDS - t_flip) + " s (allowed " + ROUND(t_turn) + " s).").
        SET said_flip_done TO TRUE.
      }
      IF dist0 > 0 AND st["d_go"] < dist0 * (1 - next_tenth / 10) {
        flog(ROUND(100 * (1 - st["d_go"] / dist0)) + "%: " + ROUND(st["d_go"] / 1e6, 1) + " Mm to go at "
          + ROUND(st["s"] / 1000, 1) + " km/s, " + ROUND((m0 - SHIP:MASS) / m0 * 100, 1) + "% of the mass used.").
        SET next_tenth TO next_tenth + 1.
      }
      IF (st["d_go"] < 1000 AND u:MAG < 2) OR (x:MAG - tgt:RADIUS < 0.5 * orbit_alt) {
        flog("Stopped " + ROUND((x:MAG - tgt:RADIUS) / 1000, 1) + " km above " + tgt:NAME + " at " + ROUND(u:MAG, 1)
          + " m/s after " + ROUND((TIME:SECONDS - t_start) / 3600, 2) + " h. Circularizing.").
        SET phase TO "circularize".
        SET t_circ TO TIME:SECONDS.
        IF warp_mode <> "none" {
          bc_set_warp(KUNIVERSE:TIMEWARP:MODE, 0).
          WAIT UNTIL KUNIVERSE:TIMEWARP:ISSETTLED.
          IF warp_mode = "rails" {
            bc_hold_steering().
          }
          SET warp_mode TO "none".
        }
      }
    }
    IF phase = "circularize" {
      LOCAL res IS bc_circ_guidance(x, u, g_rel, a_lim, tgt:MU, bc_east(tgt, x)).
      SET thrust TO res[0].
      IF res[1] < 3 OR TIME:SECONDS - t_circ > 1500 {
        IF res[1] >= 3 {
          flog("WARNING: circularizing stopped after 1500 s, " + ROUND(res[1]) + " m/s off.").
        }
        SET done TO TRUE.
      }
    }

    // Warp: on rails (thrust warp) or 4x physics on the long straight legs.
    LOCAL steady IS phase = "transfer" AND t_ev > bc_warp_event AND SHIP:BODY:NAME <> tgt:NAME.
    // KSP limits on-rails warp low over a body anyway: don't try it there.
    LOCAL high IS NOT SHIP:BODY:HASBODY OR SHIP:ALTITUDE > 0.1 * SHIP:BODY:SOIRADIUS.
    IF warp_mode = "rails" {
      LOCAL leave IS NOT steady OR VANG(SHIP:FACING:VECTOR, thrust) > bc_reaim.
      LOCAL real_dt IS KUNIVERSE:REALTIME - rails_real0.
      LOCAL game_dt IS TIME:SECONDS - rails_t0.
      IF real_dt > 3 AND KUNIVERSE:TIMEWARP:RATE <= 1 {
        flog("KSP won't time warp on rails while thrusting here; using physics warp.").
        SET rails_ok TO FALSE.
        SET leave TO TRUE.
      } ELSE IF game_dt > 60 AND real_dt > 2 AND rails_u0:MAG > 0 {
        // Thrust warp works if the velocity changed by about the thrust.
        LOCAL seen IS (u - rails_u0 - g_rel * game_dt):MAG / game_dt.
        IF seen < 0.5 * bc_thr * a_full {
          flog("The engines don't thrust in on-rails warp (" + ROUND(seen, 2) + " of " + ROUND(bc_thr * a_full, 2)
            + " m/s2); using physics warp.").
          SET rails_ok TO FALSE.
          SET leave TO TRUE.
        } ELSE {
          SET rails_u0 TO V(0, 0, 0).
        }
      }
      IF leave {
        bc_set_warp("RAILS", 0).
        WAIT UNTIL KUNIVERSE:TIMEWARP:ISSETTLED.
        bc_hold_steering().
        SET warp_mode TO "none".
      } ELSE {
        LOCAL lv IS bc_rails_level(t_ev).
        IF lv < KUNIVERSE:TIMEWARP:WARP {
          bc_set_warp("RAILS", lv).
        }
      }
    } ELSE IF steady AND high AND VANG(SHIP:FACING:VECTOR, thrust) < 1 AND rails_ok AND bc_rails_level(t_ev) > 0 {
      SET bc_steer_v TO thrust.
      SET bc_thr TO bc_throttle(SHIP:FACING:VECTOR, thrust, a_full, min_thr, bc_align).
      IF warp_mode = "physics" {
        bc_set_warp("PHYSICS", 0).
        WAIT UNTIL KUNIVERSE:TIMEWARP:ISSETTLED.
      }
      UNLOCK STEERING.
      SAS ON.
      WAIT 0.5.
      SET SASMODE TO "STABILITYASSIST".
      bc_set_warp("RAILS", bc_rails_level(t_ev)).
      SET warp_mode TO "rails".
      SET rails_t0 TO TIME:SECONDS.
      SET rails_real0 TO KUNIVERSE:REALTIME.
      SET rails_u0 TO u.
    } ELSE {
      IF steady AND VANG(SHIP:FACING:VECTOR, thrust) < 2 {
        bc_set_warp("PHYSICS", 3).
        SET warp_mode TO "physics".
      } ELSE IF warp_mode = "physics" {
        bc_set_warp("PHYSICS", 0).
        SET warp_mode TO "none".
      }
    }
    IF warp_mode <> "rails" {
      IF thrust:MAG > 1e-6 {
        SET bc_steer_v TO thrust.
      }
      SET bc_thr TO bc_throttle(SHIP:FACING:VECTOR, thrust, a_full, min_thr, bc_align).
    }

    PRINT "Brachistochrone to " + tgt:NAME + " (" + phase + ")        " AT (0, 0).
    PRINT "Distance   " + ROUND(x:MAG / 1e6, 3) + " Mm        " AT (0, 2).
    PRINT "Closing    " + ROUND(st["s"]) + " m/s (curve " + ROUND(st["v_s"]) + ")        " AT (0, 3).
    PRINT "Flipped    " + st["flipped"] + ", next event " + ROUND(t_ev) + " s        " AT (0, 4).
    PRINT "Throttle   " + ROUND(bc_thr, 2) + ", warp " + warp_mode + " x" + ROUND(KUNIVERSE:TIMEWARP:RATE) + "        " AT (0, 5).
    WAIT 0.
  }

  bc_set_warp(KUNIVERSE:TIMEWARP:MODE, 0).
  SET bc_thr TO 0.
  UNLOCK THROTTLE.
  SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.
  burn_ullage_stop().
  UNLOCK STEERING.
  SAS OFF.
  LOCAL dv_used IS eng_info["ve"] * LN(m0 / SHIP:MASS).
  IF ok {
    flog("In orbit of " + tgt:NAME + ": periapsis " + ROUND(SHIP:ORBIT:PERIAPSIS / 1000, 1) + " km, apoapsis "
      + ROUND(SHIP:ORBIT:APOAPSIS / 1000, 1) + " km, after " + ROUND((TIME:SECONDS - t_start) / 3600, 2)
      + " h and " + ROUND(dv_used / 1000, 1) + " km/s (" + burn_rcs_text() + ").").
  } ELSE {
    flog("Stopped after " + ROUND(dv_used / 1000, 1) + " km/s.").
  }
}
UNLOCK STEERING.
UNLOCK THROTTLE.
SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.
SET CONFIG:IPU TO old_ipu.
