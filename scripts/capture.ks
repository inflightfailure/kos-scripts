// Passive capture script - burns retrograde at periapsis to capture into orbit
// Compatible with kOS 1.4+

RUNONCEPATH("flightlog").
flog_start("capture").

// Disable SAS to prevent steering conflict
IF SAS {
    SAS OFF.
    flog("SAS disabled.").
}

// Wait until vessel is on an escape trajectory
WAIT UNTIL SHIP:ORBIT:ECCENTRICITY >= 1.
flog("Escape trajectory detected. Waiting for periapsis...").

// Warp to shortly before periapsis
IF ETA:PERIAPSIS > 60 {
    KUNIVERSE:TIMEWARP:WARPTO(TIME:SECONDS + ETA:PERIAPSIS - 45).
    WAIT 1.
    WAIT UNTIL KUNIVERSE:TIMEWARP:RATE = 1.
}
WAIT UNTIL ETA:PERIAPSIS < 30.

flog("Approaching periapsis. Preparing for capture burn...").
LOCK STEERING TO RETROGRADE.
WAIT UNTIL ETA:PERIAPSIS < 5.

LOCK THROTTLE TO 1.
flog("Burning retrograde...").

// Burn until captured (eccentricity < 1) or timeout
SET burnStart TO TIME:SECONDS.
UNTIL SHIP:ORBIT:ECCENTRICITY < 1 OR SHIP:ORBIT:PERIAPSIS < 0 {
    IF TIME:SECONDS - burnStart > 60 {
        flog("Capture failed or timed out.").
        BREAK.
    }
    WAIT 0.1.
}

UNLOCK THROTTLE.
SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.
UNLOCK STEERING.

IF SHIP:ORBIT:ECCENTRICITY < 1 {
    flog("Capture successful. Final Periapsis: " + ROUND(SHIP:ORBIT:PERIAPSIS, 0) + " m").
} ELSE {
    flog("Capture failed or periapsis too low.").
}
