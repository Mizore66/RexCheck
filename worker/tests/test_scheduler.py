"""Unit tests for the pure scheduling rules in scheduler.py."""

import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from scheduler import (  # noqa: E402
    ACTIVE,
    BUSY,
    DORMANT,
    QUIET,
    Discovery,
    Planner,
    PoolBatch,
    RateBudget,
    classify,
)

NOW = datetime(2026, 6, 1, 12, 0, tzinfo=timezone.utc).timestamp()


def attrs(h1=0, h24=0, volume_h1="0", age_hours=48):
    created = datetime.fromtimestamp(NOW, timezone.utc) - timedelta(hours=age_hours)
    return {
        "pool_created_at": created.strftime("%Y-%m-%dT%H:%M:%SZ"),
        "volume_usd": {"h1": volume_h1},
        "transactions": {
            "h1": {"buys": h1 // 2, "sells": h1 - h1 // 2},
            "h24": {"buys": h24 // 2, "sells": h24 - h24 // 2},
        },
    }


def no_jitter():
    return 0.0


# ---------------------------------------------------------------------------
# Tiers
# ---------------------------------------------------------------------------


@pytest.mark.parametrize(
    "reading, tier",
    [
        (attrs(h1=60, h24=500), BUSY),
        (attrs(h1=2, h24=10, volume_h1="75000"), BUSY),
        (attrs(h1=0, h24=0, age_hours=0.5), BUSY),
        (attrs(h1=6, h24=40), ACTIVE),
        (attrs(h1=1, h24=3), QUIET),
        (attrs(h1=0, h24=0), DORMANT),
    ],
)
def test_activity_picks_the_tier(reading, tier):
    assert classify(reading, NOW) is tier


def test_missing_activity_data_is_checked_at_the_middle_rate():
    assert classify({"volume_usd": {}}, NOW) is ACTIVE


def test_tiers_never_poll_faster_than_the_api_cache():
    # GeckoTerminal sends s-maxage=60: faster polling returns cached data.
    assert min(t.interval for t in (BUSY, ACTIVE, QUIET, DORMANT)) >= 60


# ---------------------------------------------------------------------------
# Rate budget
# ---------------------------------------------------------------------------


def test_budget_allows_a_burst_then_paces_to_the_rate():
    budget = RateBudget(per_minute=5, burst=2, jitter=no_jitter)
    assert budget.try_spend(NOW)
    assert budget.try_spend(NOW)
    assert not budget.try_spend(NOW)
    assert budget.wait_time(NOW) == pytest.approx(12.0)  # 60s / 5 calls
    assert budget.try_spend(NOW + 12)


def test_budget_never_exceeds_the_limit_over_ten_minutes():
    budget = RateBudget(per_minute=5, burst=2, jitter=no_jitter)
    calls = [t for t in range(600) if budget.try_spend(NOW + t)]
    assert len(calls) <= 5 * 10 + 2
    # No 60-second window holds more than the rate plus the burst.
    for start in calls:
        assert sum(1 for t in calls if start <= t < start + 60) <= 5 + 2


def test_429_pauses_with_exponential_backoff_and_honours_retry_after():
    budget = RateBudget(rate_limit_backoff=30, jitter=no_jitter)
    assert budget.on_rate_limited(NOW) == 30
    assert budget.on_rate_limited(NOW) == 60
    assert budget.on_rate_limited(NOW) == 120
    assert budget.wait_time(NOW + 10) == pytest.approx(110)
    budget.on_success()
    assert budget.on_rate_limited(NOW, retry_after=90) == 90


def test_backoff_is_capped():
    budget = RateBudget(rate_limit_backoff=30, max_backoff=600, jitter=no_jitter)
    for _ in range(10):
        paused = budget.on_rate_limited(NOW)
    assert paused == 600


def test_errors_back_off_more_gently_and_success_resets():
    budget = RateBudget(error_backoff=5, jitter=no_jitter)
    assert budget.on_error(NOW) == 5
    assert budget.on_error(NOW) == 10
    budget.on_success()
    assert budget.on_error(NOW + 100) == 5


def test_a_pause_empties_the_bucket():
    budget = RateBudget(per_minute=5, burst=2, jitter=no_jitter)
    budget.wait_time(NOW)
    budget.on_error(NOW)
    assert not budget.try_spend(NOW + 5)  # paused until NOW+5, then no tokens yet
    assert budget.wait_time(NOW + 5) == pytest.approx(12.0)


# ---------------------------------------------------------------------------
# Planner
# ---------------------------------------------------------------------------


def planner_with(pools, networks=("eth",), **kw):
    planner = Planner(networks=list(networks), **kw)
    for network in networks:
        planner.discovered(network, NOW)  # discovery not due
    for network, address, tier, due in pools:
        pool = planner.track(network, address, NOW)
        pool.tier = tier
        pool.next_due = due
    return planner


def test_nothing_due_means_no_call():
    planner = planner_with([("eth", "0xa", ACTIVE, NOW + 100)])
    assert planner.next_task(NOW) is None


def test_lateness_is_measured_against_each_pools_own_interval():
    planner = planner_with(
        [
            ("eth", "0xbusy", BUSY, NOW - 60),          # one full interval late
            ("solana", "dormant", DORMANT, NOW - 300),  # a sixth of an interval late
        ],
        networks=("eth", "solana"),
    )
    task = planner.next_task(NOW)
    assert isinstance(task, PoolBatch)
    assert task.network == "eth"


def test_batch_takes_due_pools_and_fills_with_ones_due_soon():
    planner = planner_with(
        [
            ("eth", "0xdue", ACTIVE, NOW - 10),
            ("eth", "0xsoon", ACTIVE, NOW + 60),      # within half of 180s
            ("eth", "0xlater", ACTIVE, NOW + 170),    # not within half
            ("base", "0xother", ACTIVE, NOW - 5),     # another network
        ],
        networks=("eth", "base"),
    )
    task = planner.next_task(NOW)
    assert [p.address for p in task.pools] == ["0xdue", "0xsoon"]


def test_batch_is_capped_at_thirty_addresses():
    pools = [("eth", f"0x{i:02x}", ACTIVE, NOW - i) for i in range(45)]
    planner = planner_with(pools)
    task = planner.next_task(NOW)
    assert len(task.pools) == 30
    # The most overdue go first.
    assert task.pools[0].address == "0x2c"


def test_overdue_discovery_competes_with_overdue_pools():
    planner = planner_with([("eth", "0xa", ACTIVE, NOW - 18)], discovery_interval=600)  # ratio 0.1
    planner.discovery_due["eth"] = NOW - 120                                           # ratio 0.2
    assert planner.next_task(NOW) == Discovery("eth")
    planner.discovered("eth", NOW)
    assert isinstance(planner.next_task(NOW), PoolBatch)


def test_observation_reclassifies_and_reschedules():
    planner = planner_with([("eth", "0xa", ACTIVE, NOW - 1)])
    pool = planner.observed("eth", "0xa", attrs(h1=100, h24=900), NOW)
    assert pool.tier is BUSY
    assert pool.next_due == NOW + 60
    assert pool.to_state() == {
        "tier": "busy",
        "interval": 60,
        "label": "Busy",
        "next_due": NOW + 60,
        "last_polled": NOW,
    }


def test_pools_missing_from_responses_become_dormant():
    planner = planner_with([("eth", "0xgone", BUSY, NOW)], max_misses=3)
    pool = planner.pools["eth:0xgone"]
    planner.missing(pool, NOW)
    planner.missing(pool, NOW)
    assert pool.tier is BUSY
    planner.missing(pool, NOW)
    assert pool.tier is DORMANT
    assert pool.next_due == NOW + DORMANT.interval


def test_saved_state_survives_a_restart():
    planner = Planner(networks=["eth"])
    pool = planner.track("eth", "0xa", NOW, state={"tier": "quiet", "next_due": NOW + 400, "last_polled": NOW - 200})
    assert pool.tier is QUIET
    assert pool.next_due == NOW + 400


def test_past_the_cap_the_quietest_pools_are_dropped_first():
    planner = planner_with(
        [
            ("eth", "0xbusy", BUSY, NOW),
            ("eth", "0xdormant", DORMANT, NOW),
            ("eth", "0xquiet", QUIET, NOW),
        ],
        max_tracked=2,
    )
    assert set(planner.pools) == {"eth:0xbusy", "eth:0xquiet"}


def test_demand_counts_batches_per_network_and_discovery():
    pools = [("eth", f"0x{i}", BUSY, NOW) for i in range(60)] + [("base", "0xb", DORMANT, NOW)]
    planner = planner_with(pools, networks=("eth", "base"), discovery_interval=600)
    # eth: 60 checks/min in batches of 30 = 2 calls; base: one pool every 30 min
    # still needs a call per 30 min = 1/30; discovery: 2 networks / 10 min = 0.2.
    assert planner.demand_per_minute() == pytest.approx(2 + 1 / 30 + 0.2, abs=0.01)
