"""execute_burn.ks: burn_time_for, the burn time across stages."""

import math

import pytest

from kos_ports import burn_time_for

G0 = 9.80665


def stage(thrust, isp, m_full, m_empty):
    """Stock-style numbers for one stage: (delta-v, burn duration)."""
    ve = isp * G0
    return ve * math.log(m_full / m_empty), (m_full - m_empty) * ve / thrust


def test_single_stage_matches_rocket_equation():
    thrust, isp, mass = 60.0, 345.0, 10.0
    dv = 1000.0
    t, last, short = burn_time_for(dv, thrust, isp, mass, 3, 3000.0, {})
    ve = isp * G0
    expected = (mass - mass / math.exp(dv / ve)) * ve / thrust  # fuel used / flow rate
    assert t == pytest.approx(expected)
    assert last == 3 and short == 0


def test_first_half_of_the_dv_takes_more_than_half_the_time():
    # The ship gets lighter, so it accelerates faster later in the burn.
    full, _, _ = burn_time_for(2000, 60, 345, 10, 3, 3000, {})
    half, _, _ = burn_time_for(1000, 60, 345, 10, 3, 3000, {})
    assert half > full / 2


def test_burn_into_a_weaker_upper_stage():
    # A big first stage (4000 kN), a decoupler-only stage, then a weak engine (60 kN).
    lower_dv, _ = stage(4000, 315, 200.0, 80.0)
    upper = stage(60, 345, 30.0, 15.0)
    data = {4: (0, 0), 3: upper}
    dv = lower_dv + 0.5 * upper[0]
    t, last, short = burn_time_for(dv, 4000, 315, 200.0, 5, lower_dv, data)
    t_lower = (200.0 - 80.0) * 315 * G0 / 4000
    assert t == pytest.approx(t_lower + 0.5 * upper[1])
    assert last == 3 and short == 0
    # Assuming the first stage did it all would badly underestimate the burn.
    t_naive, _, _ = burn_time_for(dv, 4000, 315, 200.0, 5, 0, {})
    assert t_naive < 0.5 * t


def test_reports_missing_delta_v():
    t, last, short = burn_time_for(5000, 60, 345, 10, 1, 1000, {0: (500, 100)})
    assert last == 0
    assert short == pytest.approx(3500)
