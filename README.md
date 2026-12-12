# kos-scripts

Scripts to automate Kerbal Space Program with the [kOS](https://ksp-kos.github.io/KOS/) mod,
plus a few side projects: an LLM-written crew "lore" generator, a Teensy-based hardware
display fed by kRPC, and CadQuery models for its enclosure.

Tested with KSP 1.12.x and kOS 1.5.1.

## Layout

| Path | What's there |
|------|--------------|
| `scripts/` | kOS scripts (`.ks`). This folder *is* the kOS Archive volume (see Setup). |
| `lore_generator/` | Python: import kerbals from a save into TinyDB, generate profiles with OpenAI, serve crew lore to `lore.ks`. |
| `science_planner/` | Python + kRPC: pick a landing site for the science the vessel can still collect (see Science landing planner). |
| `controller/` | `krpc_relay.py` (kRPC → USB serial) and Teensy sketches for the LCD, LED bar and dot-matrix displays. |
| `tests/` | pytest checks of the kOS math, via Python ports of the `.ks` functions (see Testing). |
| `cadquery/` | CadQuery models (and STEP/3MF exports) for the LED bar enclosure. |
| `fritzing/` | Breadboard wiring for the Teensy. |
| `fonts/` | Share Tech Mono (OFL), used by the CAD labels. |

## Setup

kOS reads scripts from `Ships/Script` in the KSP install. Make that a symlink to this
repo's `scripts/` (move any existing `Script` folder aside first), so edits here are live
in game with no copy step:

```sh
KSP="$HOME/.local/share/Steam/steamapps/common/Kerbal Space Program"
ln -s "$PWD/scripts" "$KSP/Ships/Script"
```

Then, in the kOS terminal, `SWITCH TO 0.` and `RUN <name>.` (or `RUNPATH("<name>", args)`
to pass parameters).

For the Python tools (Python 3.14; the venv must be rebuilt when the system Python changes):

```sh
python3 -m venv venv && . venv/bin/activate
pip install -r requirements.txt
```

## Flight scripts

Libraries (load with `RUNONCEPATH`, they only define functions):

| Script | Provides |
|--------|----------|
| `execute_maneuver.ks` | `execute_maneuver_node(node)`: align, warp to the burn, start it so half the delta-v is done at the node (counting the stages it needs), burn, remove the node. |
| `execute_burn.ks` | `execute_burn(node, last_stage)`: the burn itself, with physics warp for long burns, staging as stages run out of fuel (down to `last_stage`) and throttle-down at the end. `burn_time_for(dv, thrust, isp)`: burn time across stages, from stock KSP's stage delta-v. Real Fuels engines: checks ignitions left and settles propellant with RCS before each ignition (`burn_*` helpers). |
| `orbit_lib.ks` | `orbit_rel_pos(obj, ut, body)`: predicted position relative to a body. `orbit_node_from_vector(ut, dv_vector)`, `orbit_apsis_node("ap"/"pe", alt)` and `orbit_circularize_node("ap"/"pe")`. Each adds the node and returns it. |
| `lambert.ks` | `lambert_solve(r1, r2, tof, mu, h_ref)`: velocities for the orbit from r1 to r2 in `tof` seconds (single revolution). `lambert_scan` and `lambert_refine`: grid search and pattern search over departure and flight times for a cost function you pass as a delegate (used by `rendezvous` and `transfer_planner`). |
| `safe_dv.ks` | `safe_boost_dv(dv_cap, max_ap_alt)` and `safe_encounter_ok(orbit, min_pe)` (is the next moon/planet encounter clear of the surface and atmosphere?). |
| `true_anomaly.ks` | `time_at_true_anomaly(ta, orbit, mu)` (next UT at a true anomaly) and `true_anomaly_at_time(ut, orbit, mu)`. Elliptical orbits only. |
| `lore.ks` | `show_lore()`: send the crew list to the lore watcher and print the reply. |
| `flightlog.ks` | `flog(msg)`: print a message and append it, time-stamped, to the ship's flight log. `flog_start(name)`: header line when a program starts. See Flight logs. |

Programs. Most refuse to start while other maneuver nodes exist, because the predictions
they use assume those nodes get flown.

| Script | Usage | Does |
|--------|-------|------|
| `maneuver.ks` | `RUN maneuver.` | Execute the next maneuver node. |
| `ap-pe.ks` | `RUNPATH("ap-pe", "pe", 80000).` | Make and execute a node that sets periapsis (`"pe"`, burns at apoapsis) or apoapsis (`"ap"`, burns at periapsis), altitude in meters. For a node you planned yourself, use `maneuver`. |
| `circularize.ks` | `RUN circularize.` or `RUNPATH("circularize", "pe").` | Circularize at apoapsis (default) or periapsis, after a Y/N prompt. |
| `capture.ks` | `RUN capture.` or `RUNPATH("capture", 500000).` | On arrival (before or after the SOI change): one burn at periapsis into an orbit with apoapsis at half the SOI radius, or at the altitude given. Refuses if periapsis is in the atmosphere or below the surface. |
| `oberth_burn.ks` | `RUN oberth_burn.` or `RUNPATH("oberth_burn", 150).` | Split the next node into passes of at most 100 (or N) m/s, each at the node's true anomaly on successive orbits. Shows crew lore first. |
| `rendezvous.ks` | Target a vessel, `RUN rendezvous.` | Match planes, fly the cheapest Lambert intercept, kill relative speed at closest approach, then close in to 150 m (or `RUNPATH("rendezvous", meters)`). |
| `dock.ks` | Target a port or vessel, `RUN dock.` | RCS docking: control from our port, face the target port, go round to its axis if we start behind it, then straight in. Optional standoff distance and speed limit. |
| `transfer_planner.ks` | `RUNPATH("transfer_planner", "Duna").` or `RUNPATH("transfer_planner", "Duna", TRUE).` | Scan departure dates and flight times (Lambert), let you pick one of up to five windows, refine it and place the node: an ejection burn from a parking orbit, or a direct burn from a solar orbit. Pass `TRUE` as a second argument to fly it. |
| `boost_burn.ks` | `RUN boost_burn.` | One prograde burn at periapsis using the current stage, keeping apoapsis below 80% of the SOI and clear of moons. |
| `spiral_out.ks` | `RUN spiral_out.` | Low-thrust escape: burn an arc around periapsis each orbit until escaping, then coast out of the SOI. Flies through safe moon encounters, corrects dangerous ones. |
| `main_transfer.ks` | `RUN main_transfer.` (Duna) or `RUNPATH("main_transfer", "Eve").` | Chemical boost (`boost_burn`), stage to the ion engines, `spiral_out`, then `transfer_planner` from solar orbit. `RUNPATH("main_transfer", "Duna", FALSE)` skips the chemical boost. |
| `landksc.ks` | `RUN landksc.` | From a low equatorial Kerbin orbit: time the deorbit burn with the Trajectories mod, trim the landing point before entry, then land on parachutes or with a powered landing. |
| `land_at.ks` | `RUNPATH("land_at").` or `RUNPATH("land_at", lat, lng).` | From a low circular orbit around an airless body: precision powered landing at the site in `landing_target.ks` (or the latitude and longitude given). Plane change if the orbit passes more than 2.5 km from the site, a deorbit burn that puts periapsis where braking should start, then one braking burn to touchdown. See Precision landing. |
| `science_run.ks` | `RUN science_run.` or `RUNPATH("science_run", TRUE).` | Run every stock or DMagic experiment that works here and holds no data, and log what each found. `TRUE` also transmits. EVA reports and surface samples need a kerbal. |
| `science_landing.ks` | `RUN science_landing.` (Mun) or `RUNPATH("science_landing", "Minmus").` | From a parking orbit around the parent planet: plan the transfer and check the delta-v for the whole trip before burning, fly it, fix the approach periapsis if needed, capture into a circular orbit, `land_at`, `science_run`. Run it again to resume after an interruption. |
| `eve_constellation.ks` | `RUN eve_constellation.` | Release satellites one per `STAGE` into evenly spaced slots of one circular orbit (default 3 at 1000 km), using resonant phasing orbits. The kOS CPU must be on the carrier. |

`rendezvous`, `dock`, `transfer_planner`, `boost_burn`, `spiral_out`, `main_transfer`,
`landksc` and `eve_constellation` were rewritten from non-working drafts in December 2026
and haven't been flown yet; `capture`, `ap-pe` and `circularize` were reworked on top of
`orbit_lib` at the same time. The Lambert solver and the ejection geometry were checked
numerically against a simulated two-body orbit; the rest needs in-game testing.
`science_run` and `science_landing` (December 2026) haven't been flown yet. `land_at`
flew once (2026-12-11): it landed on the site but used up all its propellant and RCS
hydrazine on the way down; the causes are fixed and the fixed version hasn't flown yet.

Removed in December 2026 because other scripts cover them: `spiral_new` (use
`spiral_out`), `plan_duna_transfer` and `low_thrust_duna` (one-line wrappers; use the
`RUNPATH` lines above), `capture_node` (read the node's suffixes directly) and `test`.
They're in the git history.

### Flight logs

Most programs and the maneuver libraries print through `flightlog.ks`, so their messages
also land in `scripts/logs/<ship name>.log` (gitignored), one file per craft, each line
stamped with the game date and time. When one program runs another (`main_transfer` runs
`spiral_out` and `transfer_planner`), everything reads in order in the same file, with a
header line where each program starts:

```
y1 d034 06:12:33  ==== rendezvous, final distance 150 m ==== ORBITING at Kerbin, Pe 84.2 km, Ap 86.0 km, inc 0.12°
y1 d034 06:12:41  Planes already match (0.12°).
```

Without a connection home the log goes to the CPU's own disk (`1:/logs/`) instead, and
lines are dropped once that disk is full. Copy it home with `COPYPATH`. Live status lines
(the ones redrawn in place at the bottom of the terminal) aren't logged.

### Third-party scripts

Gitignored, kept locally: `lib_navball.ks` and `lib_num_to_formatted_str.ks` from
[KSLib](https://github.com/KSP-KOS/KSLib) (MIT), and `exec_lvd_control.ks` /
`createDragData.ks` from KSPTOT's Launch Vehicle Designer (`createDragData` also needs
Ren0k's `dragProfile/` scripts, which aren't here).

## Science landing planner

`science_planner/landing_site.py` picks where to land on a body to collect the most
landed science the active vessel hasn't got yet, and writes it to `scripts/landing_target.ks`
(gitignored) for kOS. It needs KSP running with the kRPC server started (the kRPC mod in
GameData must match the `krpc` Python package, 0.8.0).

```sh
venv/bin/python science_planner/landing_site.py Mun
venv/bin/python science_planner/landing_site.py Mun --biome "Twin Craters"
```

It lists the vessel's experiments through kRPC (plus EVA report and surface sample if
there's crew), saves the game as `science_planner.sfs` to read the science already
collected (and deletes it again), samples the body's biome map (cached in
`science_planner/cache/`), ranks the biomes by science left, and picks a flat spot at
least 8 km inside the best biome, as near the equator as it can. In kOS,
`RUNPATH("landing_target").` then defines `landing_target`, a lexicon with `body`,
`biome`, `lat`, `lng`, `slope`, `science` and `experiments`.

`science_landing.ks` flies the whole trip from there; `land_at.ks` and `science_run.ks`
do the landing and the experiments on their own.

### Precision landing

`land_at.ks` needs an airless body, a near-circular orbit at least 7 km above the site,
an engine that can throttle below hover thrust at landing mass, and a TWR of at least 1.5
at the site, and a ship that turns at 6°/s or better (the flight log reports the fastest
turn seen). It checks these first, and also the delta-v (the deorbit burn plus 1.2 times
the speed at periapsis plus 120 m/s, checked again once the deorbit burn is planned) and
the Real Fuels ignitions it needs: two, or three with a plane change. If it's stopped
after the deorbit burn, running it again picks up the descent.

1. **Plane change**, only if the ground track passes more than 2.5 km from the site: a
   quarter orbit before the next pass, tilting the orbit to pass over the site one orbit
   later.
2. **Deorbit burn**: lowers periapsis to 5 km above the site (2 km above the highest
   terrain on the last 60 km of the approach, if that's higher), placed where braking
   should start. The Mun turns about 6° per low orbit, so the site's position is
   predicted for the landing time.
3. **Braking**: one burn to touchdown. The throttle never goes to zero, which would shut
   a Real Fuels engine down. The guidance is a velocity field: horizontal speed toward the
   site on a constant-deceleration profile, a descent paced to reach 50 m above the site
   as the horizontal speed runs out, then a slow vertical descent at 1.5 m/s. It looks
   8 s ahead for terrain higher than the site and stops descending if it gets within
   150 m. Gear goes down below 1000 m. Braking is timed so the ship has time to fall to
   the site while slowing, counting that near orbital speed it hardly falls (the first
   flight braked too gently, from 100 km out, because it counted the Mun's curvature as
   height). Physics warp (3x) runs on the coast to braking and on the long braking
   burn, never near the site. RCS is only on for the ullage push and is put back as it
   was, so steering doesn't burn the hydrazine; the log reports RCS propellant at the
   start of braking, at the 50 m gate and on landing.

## Testing

There's no offline kOS interpreter, so the scripts are tested by flying them. The math
can be checked offline: `tests/kos_ports.py` holds Python ports of `true_anomaly.ks`,
`lambert.ks` (solver and refine search), `burn_time_for` in `execute_burn.ks`, the ejection geometry in `transfer_planner.ks` and the descent guidance in `land_at.ks`, written line for line
with kOS's degree-based trig, and the tests check them against an independent orbit
propagator.

```sh
venv/bin/pip install -r requirements-dev.txt
venv/bin/python -m pytest tests
```

`tests/test_land_guidance.py` flies `land_at`'s descent guidance (ported as `la_*` in
`kos_ports.py`) in a 3D simulation of the Mun with slow turning, throttle lag, a slow kOS
loop, low thrust, minimum throttle, a ridge on the approach and the first flight's
256 km orbit, plus 20 random approaches (turn rates 6-15°/s), and checks each case lands
within 10 m at under 2.5 m/s. Below about 5°/s the guidance can't keep up.

`tests/test_science_planner.py` covers the science planner's save parsing, biome ranking and
site choice with made-up data.

When you change one of those `.ks` functions, change its port the same way, or the tests
check old code.

## Crew lore

`kerbals.json` (gitignored, at the repo root) is a TinyDB of the kerbals in a save. Run
everything from the repo root:

```sh
python lore_generator/load_kerbals.py "2025 Pre-Apocalypse"  # import kerbals + missions from a save
OPENAI_API_KEY=... python lore_generator/generate_profiles.py   # add an LLM profile to each kerbal
python lore_generator/backup_kerbals_db.py                      # copy kerbals.json to ../backups/
python lore_generator/generate_crew_lore.py                     # watcher for lore.ks (leave running)
```

How `lore.ks` and the watcher talk, through files in `scripts/`:

1. `show_lore()` deletes the old `crew_lore.txt` and writes the crew names to `crewlist.txt`.
2. `generate_crew_lore.py` sees `crewlist.txt` change and writes `crew_lore.txt` from the profiles.
3. `lore.ks` prints it. If nothing arrives in 15 s it says so and the flight script carries on.

`lore_generator/kerbal_ai.py` run directly (work in progress) writes an LLM crew conversation
for the current `crewlist.txt` to `scripts/crew_convo.txt`.

## Hardware display

`controller/krpc_relay.py` connects to the kRPC server in game and sends
`<altitude>:<charge %>\n` over USB serial every 0.5 s. A `T` from the board toggles between
surface and mean altitude. That's the protocol `led_bar/led_bar.ino` expects (altitude on a
16x2 serial LCD, electric charge on a 10-segment LED bar through two shift registers).
`teensy_sketch.ino` is the earlier LCD-only version, and `dot_matrix.ino` expects an
`A:<altitude>:...` line for its altitude graph, which the relay doesn't currently send.

## License

GPL-3.0; see `LICENSE`. Third-party pieces keep their own licenses (KSLib: MIT; Share Tech
Mono: OFL, `fonts/OFL.txt`).
