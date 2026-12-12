"""Landed science still to collect on a body, by biome, and where to land for it.

Pure functions: no kRPC here, so it can be tested offline. landing_site.py
gathers the inputs from the game.

KSP names a landed science subject `<experiment>@<Body>SrfLanded<Biome>`, the
biome without spaces, or `<experiment>@<Body>SrfLanded` when the experiment's
result doesn't depend on the biome (bit 1 of its biomeMask clear).
"""

import heapq
import math
from dataclasses import dataclass

from cfgnodes import iter_nodes

SRF_LANDED = 1  # situationMask / biomeMask bit

# Stock landed science multipliers (CelestialBody.scienceValues.LandedDataValue).
# Used only when the save has no landed record on the body to derive it from.
LANDED_MULTIPLIER = {
    "Kerbin": 0.3, "Mun": 4, "Minmus": 5, "Moho": 10, "Eve": 8, "Gilly": 9,
    "Duna": 8, "Ike": 8, "Dres": 8, "Laythe": 14, "Vall": 12, "Tylo": 10,
    "Bop": 8, "Pol": 8, "Eeloo": 15,
}

# Experiments a kerbal does on EVA rather than a part.
EVA_EXPERIMENTS = ("evaReport", "surfaceSample")


@dataclass
class ExperimentDef:
    id: str
    title: str
    science_cap: float
    situation_mask: int
    biome_mask: int
    require_atmosphere: bool

    def can_run_landed(self, body_has_atmosphere: bool) -> bool:
        if not self.situation_mask & SRF_LANDED:
            return False
        return body_has_atmosphere or not self.require_atmosphere

    def biome_dependent_landed(self) -> bool:
        return bool(self.biome_mask & SRF_LANDED)


def _num(value, default=0.0):
    try:
        return float(value)
    except (TypeError, ValueError):
        return default


def load_experiments(source) -> dict:
    """EXPERIMENT_DEFINITION nodes from ModuleManager.ConfigCache, by id."""
    defs = {}
    for node in iter_nodes(source, "EXPERIMENT_DEFINITION"):
        if "id" not in node:
            continue
        defs[node["id"]] = ExperimentDef(
            id=node["id"],
            title=node.get("title", node["id"]),
            science_cap=_num(node.get("scienceCap")),
            situation_mask=int(_num(node.get("situationMask"))),
            biome_mask=int(_num(node.get("biomeMask"))),
            require_atmosphere=node.get("requireAtmosphere", "False").lower() == "true",
        )
    return defs


def load_collected(source) -> dict:
    """Science records from a save: {subject id: (science collected, cap)}."""
    collected = {}
    for node in iter_nodes(source, "Science"):
        if "id" in node:
            collected[node["id"]] = (_num(node.get("sci")), _num(node.get("cap")))
    return collected


def biome_tag(biome: str) -> str:
    return biome.replace(" ", "")


def landed_subject(experiment: str, body: str, biome: str, biome_dependent: bool) -> str:
    where = f"{body}SrfLanded"
    return f"{experiment}@{where}{biome_tag(biome) if biome_dependent else ''}"


def landed_multiplier(body: str, defs: dict, collected: dict) -> float:
    """The body's landed multiplier, from an existing record if there is one."""
    marker = f"@{body}SrfLanded"
    for subject, (_, cap) in collected.items():
        exp_id, at, rest = subject.partition("@")
        exp = defs.get(exp_id)
        if at and ("@" + rest).startswith(marker) and exp and exp.science_cap > 0 and cap > 0:
            return cap / exp.science_cap
    return LANDED_MULTIPLIER.get(body, 1.0)


def rank_biomes(body, biomes, experiments, defs, collected, body_has_atmosphere, multiplier):
    """Landed science left per biome for the given experiments, best first.

    Returns [(biome, total, {experiment: science left})]. Experiments without a
    definition or that can't run landed on this body are left out.
    """
    usable = [defs[e] for e in sorted(set(experiments))
              if e in defs and defs[e].can_run_landed(body_has_atmosphere)]
    ranking = []
    for biome in biomes:
        per_exp = {}
        for exp in usable:
            subject = landed_subject(exp.id, body, biome, exp.biome_dependent_landed())
            if subject in collected:
                sci, cap = collected[subject]
                left = max(0.0, cap - sci)
            else:
                left = exp.science_cap * multiplier
            per_exp[exp.id] = left
        ranking.append((biome, sum(per_exp.values()), per_exp))
    ranking.sort(key=lambda r: -r[1])
    return ranking


# === Biome grids ===
# A grid is a list of rows, one per latitude in `lats` (degrees), each a list of
# biome names, one per longitude in `lngs`. Longitudes wrap around.

def edge_distance(grid, lats, lngs, biome, radius):
    """Distance in meters from each cell to the nearest cell of another biome
    (None for cells of other biomes). 8-neighbour Dijkstra on the sphere."""
    rows, cols = len(lats), len(lngs)
    d_lat = math.radians(abs(lats[1] - lats[0])) if rows > 1 else math.pi
    d_lng = math.radians(abs(lngs[1] - lngs[0])) if cols > 1 else 2 * math.pi
    inf = float("inf")
    dist = [[inf] * cols for _ in range(rows)]
    heap = []
    for i in range(rows):
        for j in range(cols):
            if grid[i][j] != biome:
                dist[i][j] = 0.0
                heap.append((0.0, i, j))
    heapq.heapify(heap)
    while heap:
        d, i, j = heapq.heappop(heap)
        if d > dist[i][j]:
            continue
        for di in (-1, 0, 1):
            ni = i + di
            if not 0 <= ni < rows:
                continue
            ns = radius * d_lat * abs(di)
            for dj in (-1, 0, 1):
                if di == 0 and dj == 0:
                    continue
                nj = (j + dj) % cols
                cos_lat = math.cos(math.radians((lats[i] + lats[ni]) / 2))
                ew = radius * d_lng * cos_lat * abs(dj)
                nd = d + math.hypot(ns, ew)
                if nd < dist[ni][nj]:
                    dist[ni][nj] = nd
                    heapq.heappush(heap, (nd, ni, nj))
    return [[dist[i][j] if grid[i][j] == biome else None for j in range(cols)]
            for i in range(rows)]


def slope_deg(height_fn, lat, lng, radius, offset=300.0):
    """Steepest slope around (lat, lng), degrees, from heights offset meters
    north, south, east and west. height_fn(lat, lng) -> meters."""
    d_lat = math.degrees(offset / radius)
    d_lng = d_lat / max(0.05, math.cos(math.radians(lat)))
    h_n, h_s = height_fn(lat + d_lat, lng), height_fn(lat - d_lat, lng)
    h_e, h_w = height_fn(lat, lng + d_lng), height_fn(lat, lng - d_lng)
    rise = max(abs(h_n - h_s), abs(h_e - h_w))
    return math.degrees(math.atan2(rise, 2 * offset))


def choose_site(grid, lats, lngs, biome, radius, height_fn,
                min_depth=8000.0, max_slope=5.0, tries=40):
    """A landing site well inside `biome`: at least min_depth meters from its
    edge (or 60% of the deepest point, if the biome is smaller), as close to
    the equator as possible (less plane change), with a gentle slope.

    Returns a dict (lat, lng, depth, slope), or None if the biome isn't on the grid.
    """
    depth = edge_distance(grid, lats, lngs, biome, radius)
    cells = [(depth[i][j], i, j) for i in range(len(lats)) for j in range(len(lngs))
             if depth[i][j] is not None]
    if not cells:
        return None
    deepest = max(c[0] for c in cells)
    need = min(min_depth, 0.6 * deepest)
    good = [c for c in cells if c[0] >= need]
    good.sort(key=lambda c: (abs(lats[c[1]]), -c[0]))
    best = None
    for d, i, j in good[:tries]:
        s = slope_deg(height_fn, lats[i], lngs[j], radius)
        site = {"lat": lats[i], "lng": lngs[j], "depth": d, "slope": s}
        if s <= max_slope:
            return site
        if best is None or s < best["slope"]:
            best = site
    return best


def pick_landing(ranking, site_fn, min_depth, tolerance=0.95):
    """Choose among the biomes within `tolerance` of the most science left the
    one with the best site: deep enough inside its biome first, then nearest
    the equator, then most science. site_fn(biome) -> choose_site's dict or None.

    Returns (biome, total, per_exp, site), or None if no candidate has a site.
    """
    if not ranking or ranking[0][1] <= 0:
        return None
    top = ranking[0][1]
    best, best_key = None, None
    for biome, total, per_exp in ranking:
        if total < tolerance * top:
            break
        site = site_fn(biome)
        if site is None:
            continue
        key = (site["depth"] < min_depth, abs(site["lat"]), -total)
        if best_key is None or key < best_key:
            best, best_key = (biome, total, per_exp, site), key
    return best
