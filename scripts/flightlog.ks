// flightlog.ks
// Flight log: each message is printed and appended to logs/<ship name>.log,
// stamped with the game date and time, so you can read afterwards what a
// script decided after the terminal has scrolled away.
//
// The log goes to the archive (0:/logs/, which is scripts/logs/ in the repo)
// while the ship has a connection home, otherwise to the CPU's own disk
// (1:/logs/). A full local disk drops log lines rather than stopping the
// script. Copy local logs home later with
//   COPYPATH("1:/logs/<ship name>.log", "0:/logs/<ship name> (local).log").
//
// Usage:
//   RUNONCEPATH("flightlog").
//   flog_start("rendezvous").   // header line naming the program and situation
//   flog("Intercept: " + ROUND(dv, 1) + " m/s").

GLOBAL flog_local_full_warned IS FALSE.

// === flog_file ===
// Log file name for this ship, without characters that file systems refuse.
FUNCTION flog_file {
  LOCAL name IS SHIP:NAME.
  FOR bad IN LIST("/", "\", ":", "*", "?", CHAR(34), "<", ">", "|") {
    SET name TO name:REPLACE(bad, "_").
  }
  RETURN "logs/" + name + ".log".
}

// === flog_stamp ===
// "y1 d034 06:12:33": KSP's calendar date and clock.
FUNCTION flog_stamp {
  LOCAL now IS TIME.
  RETURN "y" + now:YEAR + " d" + ("" + now:DAY):PADLEFT(3):REPLACE(" ", "0") + " " + now:CLOCK.
}

// === flog_write ===
// Append one line to the log file, without printing it.
FUNCTION flog_write {
  PARAMETER line.
  IF HOMECONNECTION:ISCONNECTED OR SHIP:STATUS = "PRELAUNCH" {
    LOG line TO "0:/" + flog_file().
    RETURN.
  }
  // LOG stops the script with an error when the disk is full, so check first.
  IF VOLUME(1):FREESPACE > line:LENGTH + 64 {
    LOG line TO "1:/" + flog_file().
  } ELSE IF NOT flog_local_full_warned {
    PRINT "Flight log: local disk full, no longer logging.".
    SET flog_local_full_warned TO TRUE.
  }
}

// === flog ===
// Print a message and log it.
FUNCTION flog {
  PARAMETER msg.
  PRINT msg.
  flog_write(flog_stamp() + "  " + msg).
}

// === flog_start ===
// Header line for a program run: name, where the ship is, its orbit.
FUNCTION flog_start {
  PARAMETER program_name.
  LOCAL where IS SHIP:STATUS + " at " + SHIP:BODY:NAME.
  IF SHIP:STATUS = "ORBITING" OR SHIP:STATUS = "ESCAPING" OR SHIP:STATUS = "SUB_ORBITAL" {
    SET where TO where + ", Pe " + ROUND(SHIP:ORBIT:PERIAPSIS / 1000, 1) + " km, Ap " + ROUND(SHIP:ORBIT:APOAPSIS / 1000, 1) + " km, inc " + ROUND(SHIP:ORBIT:INCLINATION, 2) + "°".
  }
  flog_write("").
  flog_write(flog_stamp() + "  ==== " + program_name + " ==== " + where).
}
