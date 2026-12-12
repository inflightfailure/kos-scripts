"""true_anomaly.ks: time <-> true anomaly round trips on random orbits."""

import math
import random

import pytest

from kos_ports import time_at_true_anomaly, true_anomaly_at_time

MU_KERBIN = 3.5316e12


def random_orbits(count, seed):
    rng = random.Random(seed)
    for _ in range(count):
        ecc = rng.choice([0.0, rng.random() * 0.3, rng.random() * 0.99])
        sma = rng.uniform(7e5, 8e7)
        t0 = rng.uniform(0, 1e7)
        m0 = rng.uniform(0, 360)
        now = t0 + rng.uniform(-1e7, 1e7)
        ta = rng.uniform(-400, 800)  # outside 0-360 on purpose
        yield ecc, sma, t0, m0, now, ta


@pytest.mark.parametrize("seed", [1, 2, 3])
def test_round_trip_and_next_pass(seed):
    worst = 0.0
    for ecc, sma, t0, m0, now, ta in random_orbits(5000, seed):
        t = time_at_true_anomaly(ta, ecc, sma, t0, m0, MU_KERBIN, now)
        period = 2 * math.pi * math.sqrt(sma ** 3 / MU_KERBIN)
        # The next pass: after now, within one period.
        assert now - 1e-6 <= t <= now + period + 1e-6
        back = true_anomaly_at_time(t, ecc, sma, t0, m0, MU_KERBIN)
        assert 0 <= back < 360
        worst = max(worst, abs((back - ta + 180) % 360 - 180))
    assert worst < 1e-6, f"worst round-trip error {worst} deg"


def test_circular_orbit_is_linear_in_time():
    sma = 700000.0
    period = 2 * math.pi * math.sqrt(sma ** 3 / MU_KERBIN)
    # Starting at periapsis (mean anomaly 0 at epoch 0), a quarter period is 90 degrees.
    t = time_at_true_anomaly(90, 0.0, sma, 0.0, 0.0, MU_KERBIN, 0.0)
    assert t == pytest.approx(period / 4)
    assert true_anomaly_at_time(period / 4, 0.0, sma, 0.0, 0.0, MU_KERBIN) == pytest.approx(90)
