"""Pick a landing site on a body for the most landed science the active vessel
can still collect there, and write it to scripts/landing_target.ks for kOS.

Needs KSP running with the kRPC server started (kRPC window: Start server).
Run from the repo root:

  venv/bin/python science_planner/landing_site.py              # the targeted body
  venv/bin/python science_planner/landing_site.py Mun
  venv/bin/python science_planner/landing_site.py Mun --biome "East Crater"
  venv/bin/python science_planner/landing_site.py Mun --save path/to/file.sfs

What it does:
  1. Lists the experiments on the active vessel (plus EVA report and surface
     sample if it has crew; --no-eva leaves those out).
  2. Saves the game as science_planner.sfs (deleted again afterwards) and reads
     which science you already have; --save reads a save file you name instead.
  3. Samples the body's biome map through kRPC (cached in science_planner/cache/).
  4. Ranks the biomes by landed science left for those experiments, and picks a
     flat spot well inside the best one, near the equator where it can.
"""

import argparse
import json
import os
import sys
import time
from datetime import datetime
from pathlib import Path

import science

REPO = Path(__file__).resolve().parent.parent
CACHE = REPO / "science_planner" / "cache"
TARGET_FILE = REPO / "scripts" / "landing_target.ks"
KSP_DIR = Path(os.environ.get(
    "KSP_DIR", Path.home() / ".local/share/Steam/steamapps/common/Kerbal Space Program"))
SAVE_NAME = "science_planner"


def biome_grid(body, step):
    """The body's biome map on a step-degree grid, from the cache or kRPC."""
    CACHE.mkdir(parents=True, exist_ok=True)
    cache = CACHE / f"{body.name}_{step:g}deg.json"
    if cache.exists():
        data = json.loads(cache.read_text())
        return data["lats"], data["lngs"], data["biomes"]
    lats = [-90 + step / 2 + i * step for i in range(int(round(180 / step)))]
    lngs = [-180 + step / 2 + j * step for j in range(int(round(360 / step)))]
    print(f"Sampling {body.name}'s biomes on a {step:g}° grid "
          f"({len(lats) * len(lngs)} points, cached afterwards)...")
    grid = []
    start = time.time()
    for i, lat in enumerate(lats):
        grid.append([body.biome_at(lat, lng) for lng in lngs])
        if i % 10 == 9:
            print(f"  {100 * (i + 1) // len(lats)}%  ({time.time() - start:.0f} s)")
    cache.write_text(json.dumps({"body": body.name, "step": step,
                                 "lats": lats, "lngs": lngs, "biomes": grid}))
    return lats, lngs, grid


def read_collected(conn, save_path):
    """Science records: from save_path, or from a fresh save of the game."""
    if save_path:
        return science.load_collected(save_path)
    conn.space_center.save(SAVE_NAME)
    time.sleep(1)
    saves = sorted((KSP_DIR / "saves").glob(f"*/{SAVE_NAME}.sfs"),
                   key=lambda p: p.stat().st_mtime)
    if not saves:
        sys.exit(f"kRPC saved the game, but no {SAVE_NAME}.sfs turned up under {KSP_DIR / 'saves'}.")
    path = saves[-1]
    collected = science.load_collected(path)
    for leftover in (path, path.with_suffix(".loadmeta")):
        leftover.unlink(missing_ok=True)
    return collected


def ks_string(text):
    # kOS strings have no escapes; drop double quotes rather than break the file.
    return '"' + str(text).replace('"', "'") + '"'


def write_target(body, biome, site, total, per_exp):
    exps = [e for e, v in per_exp.items() if v > 0.05]
    lines = [
        f"// landing_target.ks - written by science_planner/landing_site.py on {datetime.now():%Y-%m-%d %H:%M}.",
        "// Overwritten on every run; don't edit.",
        "GLOBAL landing_target IS LEXICON(",
        f'  "body", {ks_string(body)},',
        f'  "biome", {ks_string(biome)},',
        f'  "lat", {site["lat"]:.4f},',
        f'  "lng", {site["lng"]:.4f},',
        f'  "slope", {site["slope"]:.1f},',
        f'  "science", {total:.1f},',
        f'  "experiments", LIST({", ".join(ks_string(e) for e in exps)})',
        ").",
        "",
    ]
    TARGET_FILE.write_text("\n".join(lines))


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("body", nargs="?", help="target body (default: the targeted body)")
    ap.add_argument("--biome", help="land in this biome instead of the best one")
    ap.add_argument("--save", help="read science records from this .sfs instead of saving the game")
    ap.add_argument("--no-eva", action="store_true", help="leave out EVA report and surface sample")
    ap.add_argument("--step", type=float, default=1.0, help="biome grid spacing, degrees (default 1)")
    ap.add_argument("--min-depth", type=float, default=8.0,
                    help="km from the biome's edge to aim for (default 8)")
    ap.add_argument("--host", default="127.0.0.1")
    args = ap.parse_args()

    import krpc  # here, so --help works without the package
    conn = krpc.connect(name="science planner", address=args.host)
    sc = conn.space_center
    vessel = sc.active_vessel

    if args.body:
        if args.body not in sc.bodies:
            sys.exit(f"No body called {args.body}. Bodies: {', '.join(sorted(sc.bodies))}")
        body = sc.bodies[args.body]
    elif sc.target_body is not None:
        body = sc.target_body
    else:
        sys.exit("Name a body, or target one in game.")

    experiments = {e.name for e in vessel.parts.experiments}
    if vessel.crew_count > 0 and not args.no_eva:
        experiments.update(science.EVA_EXPERIMENTS)
    if not experiments:
        sys.exit(f"{vessel.name} carries no science experiments.")

    cache_file = KSP_DIR / "GameData" / "ModuleManager.ConfigCache"
    defs = science.load_experiments(cache_file)
    collected = read_collected(conn, args.save)
    multiplier = science.landed_multiplier(body.name, defs, collected)

    lats, lngs, grid = biome_grid(body, args.step)
    biomes = sorted({b for row in grid for b in row if b})
    ranking = science.rank_biomes(body.name, biomes, experiments, defs, collected,
                                  body.has_atmosphere, multiplier)

    print(f"\n{vessel.name}: {', '.join(sorted(experiments))}")
    print(f"Landed science left on {body.name} (multiplier {multiplier:g}):")
    for biome, total, _ in ranking:
        print(f"  {total:7.1f}  {biome}")

    min_depth = args.min_depth * 1000

    def site_for(biome):
        return science.choose_site(grid, lats, lngs, biome, body.equatorial_radius,
                                   body.surface_height, min_depth=min_depth)

    if args.biome:
        chosen = next((r for r in ranking if r[0].lower() == args.biome.lower()), None)
        if chosen is None:
            sys.exit(f"No biome called {args.biome} on {body.name}.")
        site = site_for(chosen[0])
        if site is None:
            sys.exit(f"{chosen[0]} doesn't show up on the {args.step:g}° grid; try a smaller --step.")
        picked = (*chosen, site)
    else:
        # Near-ties are common (biomes never landed in all score the same), so
        # among the biomes within 5% of the best, take the best landing site.
        picked = science.pick_landing(ranking, site_for, min_depth)
        if picked is None:
            sys.exit(f"Nothing left to collect on {body.name} with these experiments.")
    biome, total, per_exp, site = picked
    if total <= 0.05:
        sys.exit(f"Nothing left to collect in {biome} with these experiments.")
    write_target(body.name, biome, site, total, per_exp)

    print(f"\nLanding site: {biome}, lat {site['lat']:.2f}, lng {site['lng']:.2f}, "
          f"{site['depth'] / 1000:.0f} km inside the biome, slope {site['slope']:.1f}°")
    for exp, left in sorted(per_exp.items(), key=lambda kv: -kv[1]):
        print(f"  {left:6.1f}  {exp}")
    print(f"Wrote {TARGET_FILE.relative_to(REPO)}.")


if __name__ == "__main__":
    main()
