"""The scheduler's run loop, with an in-memory Redis and fake fetchers.

Also covers fetch_pools_multi against a mocked GeckoTerminal.
"""

import json
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

import aiohttp
import pytest
from aioresponses import aioresponses

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from observation import REDIS_QUEUE_KEY, FetchPage, fetch_pools_multi  # noqa: E402
from poller import SCHEDULE_KEY, STATUS_KEY, TRACKED_POOLS_KEY, Poller  # noqa: E402
from scheduler import BUSY, DORMANT, Planner, RateBudget  # noqa: E402

NOW = datetime(2026, 6, 1, 12, 0, tzinfo=timezone.utc).timestamp()
API = "https://api.geckoterminal.com/api/v2"


class FakeRedis:
    def __init__(self):
        self.strings, self.sets, self.hashes, self.lists, self.ttl = {}, {}, {}, {}, {}

    def get(self, key):
        return self.strings.get(key)

    def set(self, key, value, ex=None):
        self.strings[key] = value
        self.ttl[key] = ex

    def setex(self, key, ttl, value):
        self.set(key, value, ex=ttl)

    def rpush(self, key, value):
        self.lists.setdefault(key, []).append(value)
        return len(self.lists[key])

    def smembers(self, key):
        return set(self.sets.get(key, set()))

    def hset(self, key, mapping):
        self.hashes.setdefault(key, {}).update(mapping)

    def hgetall(self, key):
        return dict(self.hashes.get(key, {}))


class Clock:
    def __init__(self, now=NOW):
        self.now = now

    def __call__(self):
        return self.now

    async def sleep(self, seconds):
        self.now += seconds


def pool(address, h1=0, h24=0):
    return {
        "id": f"eth_{address}",
        "type": "pool",
        "attributes": {
            "address": address,
            "name": "TKN / WETH",
            "reserve_in_usd": "120000",
            "pool_created_at": "2026-01-01T00:00:00Z",
            "volume_usd": {"h1": "100", "h24": "2000"},
            "transactions": {"h1": {"buys": h1, "sells": 0}, "h24": {"buys": h24, "sells": 0}},
        },
        "relationships": {},
    }


def make_poller(redis=None, clock=None, multi=None, discovery=None, **budget_kw):
    clock = clock or Clock()
    calls = []

    async def default_multi(session, network, addresses, *, api_base):
        calls.append(("multi", network, list(addresses)))
        return FetchPage(pools=[], observed_at="2026-06-01T12:00:00Z")

    async def default_discovery(session, network, page, *, api_base, max_attempts):
        calls.append(("discovery", network))
        return FetchPage(pools=[], observed_at="2026-06-01T12:00:00Z")

    poller = Poller(
        planner=Planner(networks=["eth"]),
        budget=RateBudget(jitter=lambda: 0.0, **budget_kw),
        redis=redis or FakeRedis(),
        session=None,
        api_base=API,
        clock=clock,
        sleeper=clock.sleep,
        fetch_multi=multi or default_multi,
        fetch_discovery=discovery or default_discovery,
    )
    poller.calls_made = calls
    return poller


async def test_rails_pools_are_picked_up_and_refreshed_in_one_batch():
    redis = FakeRedis()
    redis.sets[TRACKED_POOLS_KEY] = {"eth:0xA", "eth:0xB"}

    async def multi(session, network, addresses, *, api_base):
        assert sorted(addresses) == ["0xA", "0xB"]
        # GeckoTerminal answers in lowercase; Rails' spelling must survive.
        return FetchPage(pools=[pool("0xa", h1=80), pool("0xb", h24=2)], observed_at="2026-06-01T12:00:00Z")

    poller = make_poller(redis=redis, multi=multi)
    poller.planner.discovered("eth", NOW)

    assert await poller.step() == "refreshed:2/2"

    queued = [json.loads(raw) for raw in redis.lists[REDIS_QUEUE_KEY]]
    by_address = {p["pool_address"]: p for p in queued}
    assert set(by_address) == {"0xA", "0xB"}
    assert by_address["0xA"]["poll_tier"] == "busy"
    assert by_address["0xA"]["poll_interval_seconds"] == 60
    assert by_address["0xB"]["poll_tier"] == "quiet"
    assert by_address["0xB"]["poll_interval_seconds"] == 600

    saved = json.loads(redis.hashes[SCHEDULE_KEY]["eth:0xA"])
    assert saved["tier"] == "busy" and saved["next_due"] == NOW + 60


async def test_rails_pools_only_fill_free_room():
    redis = FakeRedis()
    redis.sets[TRACKED_POOLS_KEY] = {f"eth:0x{i}" for i in range(10)}
    poller = make_poller(redis=redis)
    poller.planner.max_tracked = 4
    poller.planner.track("eth", "0xbusy", NOW).tier = BUSY

    assert poller.sync_tracked(NOW) == 3
    assert len(poller.planner.pools) == 4
    assert "eth:0xbusy" in poller.planner.pools


async def test_discovery_readings_count_as_checks():
    async def discovery(session, network, page, *, api_base, max_attempts):
        assert max_attempts == 1  # the scheduler owns retries
        return FetchPage(pools=[pool("0xnew", h1=100)], observed_at="2026-06-01T12:00:00Z")

    poller = make_poller(discovery=discovery)
    assert await poller.step() == "discovered:1"
    tracked = poller.planner.pools["eth:0xnew"]
    assert tracked.tier is BUSY and tracked.next_due == NOW + 60
    # Not asked for again straight away.
    assert poller.planner.next_task(NOW + 1) is None


async def test_429_pauses_every_call_and_keeps_the_pools_due():
    clock = Clock()

    async def multi(session, network, addresses, *, api_base):
        return FetchPage(pools=[], error="http_429", retry_after=45)

    poller = make_poller(clock=clock, multi=multi)
    poller.planner.discovered("eth", NOW)
    poller.planner.track("eth", "0xa", NOW)

    assert await poller.step() == "refresh_failed:http_429"
    assert poller.budget.paused_until == NOW + 45  # Retry-After beats the 30s base
    assert poller.planner.pools["eth:0xa"].next_due == NOW + 45

    # While paused the loop makes no call, even for a pool that falls due.
    poller.planner.discovery_due["eth"] = NOW
    assert await poller.step() == "waiting"
    assert poller.calls == 1

    poller.publish(clock.now)
    status = json.loads(poller.redis.strings[STATUS_KEY])
    assert status["paused_until"] == "2026-06-01T12:00:45Z"


async def test_errors_back_off_and_a_success_resets():
    results = [FetchPage(pools=[], error="http_502"), FetchPage(pools=[pool("0xa")], observed_at="2026-06-01T12:01:00Z")]

    async def multi(session, network, addresses, *, api_base):
        return results.pop(0)

    clock = Clock()
    poller = make_poller(clock=clock, multi=multi)
    poller.planner.discovered("eth", NOW + 3600)
    poller.planner.track("eth", "0xa", NOW)

    assert await poller.step() == "refresh_failed:http_502"
    assert poller.budget.consecutive_errors == 1
    for _ in range(20):
        result = await poller.step()
        if result.startswith("refreshed"):
            break
    assert result == "refreshed:1/1"
    assert poller.budget.consecutive_errors == 0


async def test_pools_gecko_no_longer_returns_go_dormant():
    async def multi(session, network, addresses, *, api_base):
        return FetchPage(pools=[], observed_at="2026-06-01T12:00:00Z")

    clock = Clock()
    poller = make_poller(clock=clock, multi=multi, per_minute=600, burst=10)
    poller.planner.discovered("eth", NOW + 10**6)
    tracked = poller.planner.track("eth", "0xgone", NOW)
    for _ in range(3):
        clock.now = tracked.next_due
        await poller.step()
    assert tracked.tier is DORMANT


async def test_the_loop_stays_inside_the_budget():
    async def multi(session, network, addresses, *, api_base):
        return FetchPage(pools=[pool(a, h1=100) for a in addresses], observed_at="2026-06-01T12:00:00Z")

    clock = Clock()
    poller = make_poller(clock=clock, multi=multi, per_minute=5, burst=2)
    # 300 busy pools want 300 checks a minute: 10 calls, twice the budget.
    for i in range(300):
        poller.planner.track("eth", f"0x{i:03x}", NOW)
    poller.planner.discovered("eth", NOW + 10**6)

    while clock.now < NOW + 600:
        await poller.step()
    assert poller.calls <= 5 * 10 + 2
    assert poller.status(clock.now)["demand_per_minute"] > 5


async def test_status_is_published_with_a_ttl_as_the_heartbeat():
    poller = make_poller()
    poller.planner.track("eth", "0xa", NOW)
    poller.publish(NOW)
    status = json.loads(poller.redis.strings[STATUS_KEY])
    assert poller.redis.ttl[STATUS_KEY] == 180
    assert status["budget_per_minute"] == 5
    assert status["tracked"] == 1
    assert [t["name"] for t in status["tiers"]] == ["busy", "active", "quiet", "dormant"]
    assert status["tiers"][0]["rule"] == "60+ trades or $50,000+ volume in the last hour, or under 60 minutes old"


async def test_saved_schedule_is_loaded_at_startup():
    redis = FakeRedis()
    redis.hashes[SCHEDULE_KEY] = {
        "eth:0xa": json.dumps({"tier": "dormant", "next_due": NOW + 900}),
        "garbage": "{",
    }
    poller = make_poller(redis=redis)
    assert poller.load_state() == 1
    assert poller.planner.pools["eth:0xa"].tier is DORMANT


# ---------------------------------------------------------------------------
# fetch_pools_multi
# ---------------------------------------------------------------------------

MULTI = re.compile(r"^https://api\.geckoterminal\.com/api/v2/networks/eth/pools/multi/.*$")


async def test_multi_fetch_asks_for_every_address_in_one_call():
    with aioresponses() as mocked:
        mocked.get(MULTI, payload={"data": [pool("0xa")], "included": []})
        async with aiohttp.ClientSession() as session:
            page = await fetch_pools_multi(
                session, "eth", ["0xa", "0xb"], api_base=API,
                clock=lambda: datetime(2026, 6, 1, 12, tzinfo=timezone.utc),
            )
        (url, _), = [(k[1], v) for k, v in mocked.requests.items()]
        assert "/pools/multi/0xa,0xb" in str(url)
    assert page.error is None
    assert page.observed_at == "2026-06-01T12:00:00Z"
    assert [p["attributes"]["address"] for p in page.pools] == ["0xa"]


async def test_multi_fetch_returns_429_with_retry_after_instead_of_sleeping():
    with aioresponses() as mocked:
        mocked.get(MULTI, status=429, headers={"Retry-After": "20"})
        async with aiohttp.ClientSession() as session:
            page = await fetch_pools_multi(session, "eth", ["0xa"], api_base=API)
    assert page.error == "http_429"
    assert page.retry_after == 20
    assert page.observed_at is None  # a failed call never stamps freshness


async def test_multi_fetch_reports_server_errors():
    with aioresponses() as mocked:
        mocked.get(MULTI, status=503)
        async with aiohttp.ClientSession() as session:
            page = await fetch_pools_multi(session, "eth", ["0xa"], api_base=API)
    assert page.error == "http_503"


async def test_multi_fetch_refuses_more_than_thirty_addresses():
    with pytest.raises(ValueError):
        await fetch_pools_multi(None, "eth", [f"0x{i}" for i in range(31)], api_base=API)
