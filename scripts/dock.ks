// dock.ks - Dock with a target docking port using RCS translation.
//
// Usage: target a docking port (or a vessel: a free port of the same size is
// picked), come within a few hundred meters at low relative speed
// (rendezvous.ks ends there), then
//   RUN dock.
//   RUNPATH("dock", 30, 1).
//     standoff:  distance in front of the target port where the final
//                straight-in approach starts, meters
//     max_speed: speed limit while moving between waypoints, m/s
//
// Needs RCS that can translate in all six directions and enough monopropellant.
// The ship controls from its docking port, points at the target port, then
// moves: out to the side if it starts behind the port, to the standoff point
// on the port's axis, and straight in at a crawl.

PARAMETER standoff IS 30, max_speed IS 1.

RUNONCEPATH("flightlog").

LOCAL my_port IS 0.
LOCAL target_port IS 0.

// === dock_find_ports ===
// Pick our port and the target port; false if there's no matching pair.
FUNCTION dock_find_ports {
  IF NOT HASTARGET {
    flog("Set a target vessel or docking port first.").
    RETURN FALSE.
  }
  LOCAL candidates IS LIST().
  IF TARGET:ISTYPE("DockingPort") {
    candidates:ADD(TARGET).
  } ELSE IF TARGET:ISTYPE("Vessel") {
    FOR port IN TARGET:DOCKINGPORTS {
      IF port:STATE = "Ready" {
        candidates:ADD(port).
      }
    }
  }
  FOR mine IN SHIP:DOCKINGPORTS {
    IF mine:STATE = "Ready" {
      FOR theirs IN candidates {
        IF theirs:NODETYPE = mine:NODETYPE {
          SET my_port TO mine.
          SET target_port TO theirs.
          RETURN TRUE.
        }
      }
    }
  }
  flog("No free pair of matching docking ports found.").
  RETURN FALSE.
}

// === dock_translate ===
// Command RCS to change our velocity relative to the target toward want_vel.
FUNCTION dock_translate {
  PARAMETER want_vel.
  LOCAL rel_vel IS SHIP:VELOCITY:ORBIT - target_port:SHIP:VELOCITY:ORBIT.
  LOCAL cmd IS (want_vel - rel_vel) * 2.
  IF cmd:MAG < 0.04 {
    SET cmd TO V(0, 0, 0). // deadband: save monopropellant
  }
  SET SHIP:CONTROL:TRANSLATION TO V(
    MAX(-1, MIN(1, VDOT(cmd, SHIP:FACING:STARVECTOR))),
    MAX(-1, MIN(1, VDOT(cmd, SHIP:FACING:TOPVECTOR))),
    MAX(-1, MIN(1, VDOT(cmd, SHIP:FACING:FOREVECTOR)))).
}

// === dock_docked ===
FUNCTION dock_docked {
  RETURN my_port:STATE:CONTAINS("Docked") OR my_port:STATE:CONTAINS("PreAttached").
}

// === dock_cleanup ===
FUNCTION dock_cleanup {
  SET SHIP:CONTROL:TRANSLATION TO V(0, 0, 0).
  SET SHIP:CONTROL:NEUTRALIZE TO TRUE.
  UNLOCK STEERING.
}

// === dock_main ===
FUNCTION dock_main {
  IF NOT dock_find_ports() {
    RETURN.
  }
  LOCAL start_dist IS (target_port:NODEPOSITION - my_port:NODEPOSITION):MAG.
  IF start_dist > 2000 {
    flog("Target is " + ROUND(start_dist) + " m away: run rendezvous first.").
    RETURN.
  }
  flog("Docking " + my_port:NAME + " to " + target_port:NAME + " (" + ROUND(start_dist) + " m).").

  IF SAS {
    SAS OFF.
  }
  RCS ON.
  my_port:CONTROLFROM().
  LOCK STEERING TO LOOKDIRUP(-target_port:PORTFACING:FOREVECTOR, target_port:PORTFACING:UPVECTOR).

  // Hold position while turning to face the port.
  LOCAL give_up IS TIME:SECONDS + 90.
  UNTIL (VANG(SHIP:FACING:FOREVECTOR, -target_port:PORTFACING:FOREVECTOR) < 2 AND SHIP:ANGULARVEL:MAG < 0.02) OR TIME:SECONDS > give_up {
    dock_translate(V(0, 0, 0)).
    WAIT 0.
  }

  // Waypoints as offsets from the target port: LIST(along its axis, sideways).
  LOCAL fore IS target_port:PORTFACING:FOREVECTOR.
  LOCAL rel0 IS my_port:NODEPOSITION - target_port:NODEPOSITION.
  LOCAL side IS VXCL(fore, rel0).
  IF side:MAG < 1 {
    SET side TO target_port:PORTFACING:STARVECTOR.
  }
  SET side TO side:NORMALIZED.
  LOCAL clearance IS MAX(standoff, target_port:SHIP:BOUNDS:SIZE:MAG / 2 + 10).
  LOCAL waypoints IS LIST().
  IF VDOT(rel0, fore) < standoff * 0.8 AND VDOT(rel0, side) < clearance {
    waypoints:ADD(LIST(VDOT(rel0, fore), clearance)). // out to the side first
    waypoints:ADD(LIST(standoff, clearance)).
  }
  waypoints:ADD(LIST(standoff, 0)).

  FOR wp IN waypoints {
    flog("Moving to " + ROUND(wp[0]) + " m in front, " + ROUND(wp[1]) + " m to the side.").
    LOCAL arrived IS FALSE.
    UNTIL arrived {
      LOCAL target_pos IS target_port:NODEPOSITION + fore * wp[0] + side * wp[1].
      LOCAL err IS target_pos - my_port:NODEPOSITION.
      LOCAL want_speed IS MIN(max_speed, err:MAG / 10).
      dock_translate(err:NORMALIZED * want_speed).
      LOCAL rel_speed IS (SHIP:VELOCITY:ORBIT - target_port:SHIP:VELOCITY:ORBIT):MAG.
      SET arrived TO err:MAG < 1 AND rel_speed < 0.1.
      WAIT 0.
    }
  }

  // Final approach: fix sideways error first, then creep in along the axis.
  flog("Final approach.").
  UNTIL dock_docked() {
    SET fore TO target_port:PORTFACING:FOREVECTOR.
    LOCAL rel IS my_port:NODEPOSITION - target_port:NODEPOSITION.
    LOCAL axial IS VDOT(rel, fore).
    LOCAL lateral IS VXCL(fore, rel).
    LOCAL want_vel IS -lateral * 0.2.
    IF want_vel:MAG > 0.5 {
      SET want_vel TO want_vel:NORMALIZED * 0.5.
    }
    IF lateral:MAG < MAX(0.2, axial * 0.05) {
      SET want_vel TO want_vel - fore * MIN(max_speed, 0.1 + axial / 20).
    }
    dock_translate(want_vel).
    PRINT "  axial " + ROUND(axial, 1) + " m, lateral " + ROUND(lateral:MAG, 2) + " m   " AT (0, TERMINAL:HEIGHT - 2).
    IF rel:MAG > 3 * clearance {
      flog("Drifted away. Stopping.").
      BREAK.
    }
    WAIT 0.
  }

  dock_cleanup().
  IF dock_docked() {
    flog("Docked.").
    RCS OFF.
  }
}

flog_start("dock").
dock_main().
