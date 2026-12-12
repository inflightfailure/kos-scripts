// lore.ks — Kerbal lore sync with lore_generator/generate_crew_lore.py
//
// Handshake (all files on the Archive volume, i.e. this scripts/ folder):
//   1. kOS deletes any old crew_lore.txt and writes crewlist.txt.
//   2. The Python watcher sees crewlist.txt and writes crew_lore.txt.
//   3. kOS prints crew_lore.txt. The watcher answers again the next time
//      crewlist.txt is rewritten (it watches the file's modification time).
// If the watcher isn't running, wait_for_lore gives up after a timeout.

// Writes crewlist.txt to ARCHIVE, one crew name per line
FUNCTION write_crewlist {
  IF ARCHIVE:EXISTS("crew_lore.txt") {
    ARCHIVE:DELETE("crew_lore.txt").
  }
  IF NOT ARCHIVE:EXISTS("crewlist.txt") {
    ARCHIVE:CREATE("crewlist.txt").
  }
  LOCAL crewfile IS ARCHIVE:OPEN("crewlist.txt").

  // One write, so the watcher never sees a half-written list
  LOCAL names IS "".
  FOR crew IN SHIP:CREW {
    SET names TO names + crew:NAME + CHAR(10).
  }
  crewfile:CLEAR().
  crewfile:WRITE(names).

  PRINT "📄 crewlist.txt written with " + SHIP:CREW:LENGTH + " names.".
}

// Waits for crew_lore.txt to appear in ARCHIVE; returns false on timeout
FUNCTION wait_for_lore {
  PARAMETER timeout IS 15. // seconds
  PRINT "⌛ Waiting for crew_lore.txt to appear...".
  LOCAL give_up IS TIME:SECONDS + timeout.
  UNTIL ARCHIVE:EXISTS("crew_lore.txt") OR TIME:SECONDS > give_up {
    WAIT 1.
  }
  IF ARCHIVE:EXISTS("crew_lore.txt") {
    PRINT "✅ Lore file detected!".
    RETURN TRUE.
  }
  PRINT "⚠️ No lore after " + timeout + " s. Is generate_crew_lore.py running?".
  RETURN FALSE.
}

// Prints the content of crew_lore.txt
FUNCTION print_lore {
  IF NOT ARCHIVE:EXISTS("crew_lore.txt") {
    PRINT "⚠️ No lore file found.".
    RETURN.
  }
  LOCAL lorefile IS ARCHIVE:OPEN("crew_lore.txt").
  PRINT "📚 Crew Lore:".
  FOR line IN lorefile:READALL() {
    PRINT line.
  }
}

// Complete lore sync in one call
FUNCTION show_lore {
  write_crewlist().
  IF wait_for_lore() {
    print_lore().
  }
}
