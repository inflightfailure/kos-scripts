# TODO

Open items from the December 2026 review (README and CLAUDE.md describe the current state).

## 1. Flight-test the rewritten scripts — OPEN

Rewritten or reworked in December 2026 and not yet flown. Quicksave the starting
situation first; each run's decisions are in `scripts/logs/<ship name>.log`.
Roughly from fewest moving parts to most:

- [ ] `capture`, `ap-pe`, `circularize` (now built on `orbit_lib`; `capture` changed behavior:
  periapsis node to an apoapsis at half the SOI radius, refuses atmospheric periapsis)
- [ ] `transfer_planner` without `TRUE`: check the node in map view before flying it
- [ ] `rendezvous` with a target ~20 km away
- [ ] `dock` (needs RCS)
- [ ] `landksc` (needs the Trajectories mod with node prediction on)
- [ ] `boost_burn`, then `spiral_out`, then `main_transfer`
- [ ] `eve_constellation` (kOS CPU on the carrier)
- [ ] `flightlog`: logs land in `scripts/logs/`, and on the local disk without a connection home

## 2. Hardware display: kRPC — OPEN

- [x] Reinstall the kRPC mod (0.8.0, 2026-12-11) and pin the Python `krpc` client to it
- [ ] Check `controller/krpc_relay.py` against the display with kRPC 0.8

## 3. Lore generator — OPEN

- [ ] Make one real request: the venv now has openai 3.67 (was 1.82)
- [ ] Replace the default models (`gpt-4`, `gpt-4o`) with a current, cheaper one
- [ ] Add a cooldown or cache keyed on crew and situation, so repeated triggers don't each
  call OpenAI

## 4. Boot script — IDEA

- [ ] A script in `scripts/boot/` that copies the libraries a craft needs to its local
  volume, so programs run without a connection home

## 5. Separate third-party scripts — IDEA

- [ ] Move the gitignored KSLib and KSPTOT LVD scripts to `scripts/vendor/`, and update
  `.gitignore` and the README

## 6. Remove dead code in transfer_planner — OPEN

- [ ] `tp_place_ejection`: the `sense` factor is always +1 (applying kOS's VCRS twice cancels
  its handedness), so remove it and the comment saying it matters. The ejection test in
  `tests/test_ejection.py` covers the change.

## 7. kOS language-server check tool — OPEN

VS Code's kOS diagnostics go stale when files change from the shell. A script that runs
the extension's server directly (`node ~/.vscode/extensions/johnchabot.kos-vscode-*/server/dist/server.js --stdio`,
send `initialize` and `didOpen` per file, collect `publishDiagnostics`) checks files on
demand; a throwaway version was used in December 2026.

- [ ] Add it as `tools/check_kos.py`
- [ ] Make it resolve `RUNONCEPATH` so library functions stop showing as "may not exist"
  (probably a server setting for the script root)
- [ ] Document it in CLAUDE.md's Testing section

## 8. transfer_planner: absurd Mun transfer costs — OPEN

From "Munar Observatory", 80 km circular Kerbin orbit, `RUNPATH("transfer_planner", "Mun")`
offered only 6,822–11,086 m/s transfers, all at the shortest flight time scanned
(0.7 d = 0.6 × Hohmann). The real cost is about 860 m/s.

Cause: KSP predicts `POSITIONAT(x, ut)` as the orbited body's current position plus x's
offset, but the scripts subtracted `POSITIONAT(body, ut)`, where the body will be. For
Kerbin that's off by 9.3 km/s times the wait; simulating that error reproduces the bad
numbers. Ejection-mode scans (central = Sun) were fine, but its burn-point refinement,
`rendezvous` and `orbit_node_from_vector` were affected.

- [x] Find the cause (2026-12-11)
- [x] Fix: `orbit_rel_pos` in `orbit_lib.ks` (subtracts `body:POSITION`), used everywhere
- [ ] Check in game: Mun transfer from 80 km should offer about 860 m/s
- [ ] Check `rendezvous` and an interplanetary ejection node again

## 9. Real Fuels: ignitions and ullage — OPEN

Limited ignitions and ullage are on (`RealFuels/RealSettings.cfg`). `execute_burn.ks` reads
"Ignitions Remaining" and "Propellant" from `ModuleEnginesRF`, refuses a burn with no
ignitions, pushes forward with RCS until the propellant is stable before each ignition
(starting 8 s before the burn), throttles to zero before staging, and stops instead of
staging when an engine dies with fuel left. `oberth_burn` refuses if its passes need
more ignitions than the engine has.

- [ ] Check in game that the field names match (the log lists ignitions left per engine)
- [ ] Check the RCS ullage push before a burn and after staging mid-burn
- [ ] Check what happens when an engine has 0 ignitions

## 10. Mun science landing mission — IN PROGRESS

Land where the vessel can collect the most science it doesn't have yet. Mun first
(no atmosphere), Real Fuels ignitions in mind (as few separate burns as possible).

- [x] `science_planner/landing_site.py`: rank biomes by landed science left for the
  vessel's experiments (save file + ModuleManager.ConfigCache), pick a flat site deep
  inside the best one via kRPC, write `scripts/landing_target.ks`
- [x] Run it in game against the Mun (2026-12-11): 1° biome map in 19 s; 11 biomes tie at
  968 science, so near-ties are broken by site quality. Picked Farside Crater, 0.5°, -58.5°,
  24 km inside the biome, slope 3.8°
- [ ] kOS: plane change so the orbit passes over the site's latitude
- [ ] kOS: precision powered landing at a lat/lng on an airless body (from `landksc`'s
  powered landing), with few ignitions
- [ ] kOS: run the experiments once landed
- [ ] kOS mission script: transfer, capture, plane change, land, science

