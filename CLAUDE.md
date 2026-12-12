# kOS Scripts

This repo contains KerboScript (.ks) files for kOS in Kerbal Space Program.

## What kOS is
- Mod that adds an in-game scripting computer with a custom language (KerboScript)
- Scripts run on an in-vessel CPU with limited instructions-per-tick
- File extension is .ks; archive scripts live in ~/.local/share/Steam/steamapps/common/Kerbal Space Program/Ships/Script
- Reference source: ../KOS (added via --add-dir).
  When in doubt about syntax, suffixes, or built-in structures, grep that
  tree — especially src/kOS.Safe/ and doc/source/.

## Project layout
- scripts/         All kOS scripts, flat. Ships/Script in the KSP install is a symlink
                   to this folder, so it *is* the Archive volume (0:); there's no copy step.
                   Libraries (execute_maneuver, execute_burn, orbit_lib, lambert, safe_dv,
                   true_anomaly, lore, flightlog) sit next to the programs that
                   RUNONCEPATH them. scripts/logs/ holds flight logs (gitignored).
                   scripts/boot/ is the (empty) boot folder.
- lore_generator/  Python: kerbals.json TinyDB, OpenAI profiles, lore watcher for lore.ks
- science_planner/ Python + kRPC: landing site for uncollected science -> scripts/landing_target.ks
- controller/      krpc_relay.py and Teensy sketches for the hardware display
- tests/           pytest: Python ports of the kOS math (kos_ports.py) + checks
- cadquery/, fritzing/, fonts/  Display enclosure CAD and wiring
- README.md documents each script and says which haven't been flown yet.
- TODO.md holds open items; after editing it, sync it to Vikunja (see the global CLAUDE.md).
- Gitignored third-party scripts in scripts/ (KSLib, KSPTOT LVD): don't edit them.

## Conventions
- Indentation: 2 spaces, no tabs
- Block comments use `// ===` banner headers
- All globals declared at top of file with `global` keyword
- Library functions prefixed with the library name (e.g. nav_burn_dv)
- Messages a user would want afterwards go through flog() (flightlog.ks), not PRINT;
  keep PRINT ... AT for live status lines
- File-level functions in programs are global too, and programs RUNPATH each other,
  so give each program's functions its own prefix (dock_, rdv_, tp_, land_, ...)
- Prefer `lock` over `set` for values that should update every tick
- Wrap long-running waits in `until ... { wait 0. }` not `wait until`
  when readable state matters

## Things to avoid
- `run` (deprecated); use `runOncePath` / `runPath`
- Implicit globals — always declare
- Long synchronous loops without `wait 0.` (will hit IPU limits)

## kOS gotchas that have bitten this repo
- SIN/COS/TAN/ARCSIN/ARCCOS/ARCTAN2 work in DEGREES. Convert with
  CONSTANT:DEGTORAD / RADTODEG wherever radians are needed (Kepler's equation).
- There is no EXP, SINH or COSH: use CONSTANT:E ^ x.
- NODE(time, radial, normal, prograde): prograde is LAST.
- ORBIT:PERIAPSIS / APOAPSIS are already altitudes; there is no PERIAPSISALTITUDE.
  Add BODY:RADIUS for a radius.
- POSITIONAT(orbitable, ut) and VELOCITYAT(orbitable, ut) are global functions,
  not ORBIT suffixes.
- POSITIONAT(x, ut) is the orbited body's position NOW plus x's predicted offset.
  For a position relative to a body use POSITIONAT(x, ut) - body:POSITION
  (orbit_rel_pos in orbit_lib.ks), never minus POSITIONAT(body, ut): that is off
  by the body's own travel (9 km/s for Kerbin). VELOCITYAT(x, ut):ORBIT is already
  relative to the orbited body.
- Real Fuels is installed with limited ignitions and ullage on: every engine start
  uses an ignition and needs settled propellant (burn_* helpers in execute_burn.ks).
- A user function with no explicit RETURN returns 0, so `success.` as the
  last line returns 0, not success.
- TERMINAL:INPUT is a structure (GETCHAR, HASCHAR, CLEAR), not a prompt function.
- ARCHIVE:OPEN returns false for a missing file; ARCHIVE:CREATE it first.
- Leave the throttle at zero when done: UNLOCK THROTTLE then
  SET SHIP:CONTROL:PILOTMAINTHROTTLE TO 0.

## Testing
- No offline compiler — testing happens in-game: save the file, then `run` it from
  the kOS terminal in KSP (the symlink makes edits live immediately).
- The VS Code kOS language server catches parse errors and undefined symbols
  (Claude: use getDiagnostics). Its "unable to find suffix" hints are usually
  false alarms on untyped parameters; check suffixes against ../KOS/src instead.
- Pure math is checked offline: tests/kos_ports.py ports true_anomaly.ks, lambert.ks
  (lambert_solve, lambert_refine), execute_burn.ks (burn_time_for), the tp_place_ejection
  geometry, land_at.ks's descent guidance (la_braking_decel, la_guidance, la_steer,
  la_throttle, flown in tests/test_land_guidance.py) and brachistochrone.ks's guidance
  (bc_*, flown in tests/test_brachistochrone.py) line for line; run `venv/bin/python -m pytest tests`.
  Changing one of those .ks functions means changing its port too.
- The VS Code language server doesn't notice files changed from the shell, so its
  diagnostics go stale after a Bash/Python edit.
- Python tools run from the repo root (paths are relative to it). The venv was
  built for Python 3.14 (December 2026); rebuild it if the system Python has moved on.

## My environment
- Nobara Linux, KSP 1.12.x with kOS 1.5.1