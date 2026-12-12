"""science_planner: config parsing, biome ranking and site choice (no game needed)."""

import math

import pytest

import science
from cfgnodes import iter_nodes

SAVE = """
GAME
{
	SCENARIO
	{
		name = ResearchAndDevelopment
		Science
		{
			id = mysteryGoo@MunSrfLandedMidlands
			title = Mystery Goo = observation   // a comment
			sci = 30
			cap = 52
		}
		Science {
			id = crewReport@MunSrfLandedMidlands
			sci = 20
			cap = 20
			CHILD
			{
				id = not-this-one
			}
		}
	}
}
"""

DEFS = """
EXPERIMENT_DEFINITION
{
	id = mysteryGoo
	scienceCap = 13
	situationMask = 63
	biomeMask = 3
}
EXPERIMENT_DEFINITION
{
	id = crewReport
	scienceCap = 5
	situationMask = 63
	biomeMask = 7
}
EXPERIMENT_DEFINITION
{
	id = seismicScan
	scienceCap = 22
	situationMask = 1
	biomeMask = 0
}
EXPERIMENT_DEFINITION
{
	id = barometerScan
	scienceCap = 12
	situationMask = 1
	biomeMask = 1
	requireAtmosphere = True
}
"""


def test_iter_nodes_reads_values_and_skips_children():
    nodes = list(iter_nodes(SAVE.splitlines(), "Science"))
    assert [n["id"] for n in nodes] == ["mysteryGoo@MunSrfLandedMidlands",
                                         "crewReport@MunSrfLandedMidlands"]
    assert nodes[0]["title"].startswith("Mystery Goo = observation")


def test_rank_biomes():
    defs = science.load_experiments(DEFS.splitlines())
    collected = science.load_collected(SAVE.splitlines())
    mult = science.landed_multiplier("Mun", defs, collected)
    assert mult == pytest.approx(4)  # 52 / 13

    ranking = science.rank_biomes(
        "Mun", ["Midlands", "Twin Craters"],
        {"mysteryGoo", "crewReport", "seismicScan", "barometerScan", "unknownExp"},
        defs, collected, body_has_atmosphere=False, multiplier=mult)
    by_biome = {b: (t, per) for b, t, per in ranking}
    assert ranking[0][0] == "Twin Craters"
    # Midlands: goo 52 - 30, crew report done, seismic (not biome-specific) 88.
    assert by_biome["Midlands"][1] == {"crewReport": 0, "mysteryGoo": 22, "seismicScan": 88}
    # No atmosphere on the Mun: the barometer can't run landed; unknown ids are skipped.
    assert "barometerScan" not in by_biome["Twin Craters"][1]
    assert by_biome["Twin Craters"][0] == pytest.approx(20 + 52 + 88)


def test_subject_ids():
    assert science.landed_subject("mysteryGoo", "Mun", "Twin Craters", True) == "mysteryGoo@MunSrfLandedTwinCraters"
    assert science.landed_subject("seismicScan", "Mun", "Twin Craters", False) == "seismicScan@MunSrfLanded"


def band_grid(step=2.0):
    """Biome A between 20°S and 20°N, B elsewhere."""
    lats = [-90 + step / 2 + i * step for i in range(int(180 / step))]
    lngs = [-180 + step / 2 + j * step for j in range(int(360 / step))]
    grid = [["A" if abs(lat) < 20 else "B" for _ in lngs] for lat in lats]
    return lats, lngs, grid


def test_edge_distance_grows_toward_the_middle_of_the_band():
    lats, lngs, grid = band_grid()
    radius = 200000.0
    depth = science.edge_distance(grid, lats, lngs, "A", radius)
    by_lat = {lat: depth[i][0] for i, lat in enumerate(lats) if depth[i][0] is not None}
    deepest = max(by_lat, key=by_lat.get)
    assert abs(deepest) < 2
    # The band is 20° from middle to edge: ~70 km on a 200 km-radius body.
    assert by_lat[deepest] == pytest.approx(math.radians(20) * radius, rel=0.1)
    assert depth[0][0] is None  # B cells have no depth


def test_choose_site_prefers_flat_ground_near_the_equator():
    lats, lngs, grid = band_grid()

    def height(lat, lng):
        # Steep slope west of 0° longitude, flat to the east.
        return 1000 * lng if lng < 0 else 0.0

    site = science.choose_site(grid, lats, lngs, "A", 200000.0, height, tries=400)
    assert abs(site["lat"]) < 2
    assert site["lng"] > 0 and site["slope"] < 1
    assert science.choose_site(grid, lats, lngs, "C", 200000.0, height) is None


def test_pick_landing_breaks_ties_by_site():
    ranking = [("Narrow", 100.0, {}), ("Wide North", 99.0, {}), ("Wide South", 98.0, {}),
               ("Poor", 50.0, {})]
    sites = {
        "Narrow": {"lat": 0.5, "lng": 0, "depth": 3000, "slope": 1},
        "Wide North": {"lat": 30.5, "lng": 0, "depth": 20000, "slope": 1},
        "Wide South": {"lat": -10.5, "lng": 0, "depth": 15000, "slope": 1},
        "Poor": {"lat": 0.0, "lng": 0, "depth": 90000, "slope": 0},
    }
    biome, total, _, site = science.pick_landing(ranking, sites.get, min_depth=8000)
    # Deep enough beats shallow; then nearer the equator; "Poor" is outside 5%.
    assert biome == "Wide South" and site["lat"] == -10.5
    assert science.pick_landing([("X", 0.0, {})], sites.get, 8000) is None
