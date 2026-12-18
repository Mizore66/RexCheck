import json
import os
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

import aiohttp
import pytest
from aioresponses import aioresponses

WORKER_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(WORKER_DIR))

from observation import (  # noqa: E402
    REDIS_QUEUE_KEY,
    REPLAY_TTL_SECONDS,
    build_payload,
    enqueue_observation,
    fetch_new_pools,
)


ROOT = WORKER_DIR.parent
REDIS_URL = os.getenv("REDIS_TEST_URL", "redis://localhost:6379/15")


class MemoryRedis:
    def __init__(self, fail_push=False):
        self.store = {}
        self.queue = []
        self.fail_push = fail_push
        self.ttls = {}

    def get(self, key):
        return self.store.get(key)

    def rpush(self, _key, value):
        if self.fail_push:
            raise ConnectionError("queue down")
        self.queue.append(value)
        return len(self.queue)

    def setex(self, key, ttl, value):
        self.store[key] = value
        self.ttls[key] = ttl


def sample_pool(address="SoLAcaseSensitive111", reserve="10", volume="5"):
    return {
        "attributes": {
            "address": address,
            "name": "SOL/USDC",
            "reserve_in_usd": reserve,
            "volume_usd": {"h24": volume},
            "pool_created_at": "2020-01-01T00:00:00Z",
        },
        "relationships": {
            "network": {"data": {"id": "solana"}},
            "base_token": {"data": {"id": "solana_So111"}},
            "quote_token": {"data": {"id": "solana_EPjF"}},
        },
    }


def test_unchanged_values_with_a_new_observation_time_are_queued():
    redis = MemoryRedis()
    first = build_payload(sample_pool(), "solana", "2026-06-01T12:00:00Z")
    second = build_payload(sample_pool(), "solana", "2026-06-01T12:02:10Z")
    assert enqueue_observation(redis, first) == "queued"
    assert enqueue_observation(redis, second) == "queued"
    assert len(redis.queue) == 2
    assert redis.ttls
    assert set(redis.ttls.values()) == {REPLAY_TTL_SECONDS}


def test_identical_event_replay_does_not_queue_five_times():
    redis = MemoryRedis()
    payload = build_payload(sample_pool(), "solana", "2026-06-01T12:00:00Z")
    outcomes = [enqueue_observation(redis, payload) for _ in range(5)]
    assert outcomes[0] == "queued"
    assert outcomes[1:] == ["replay"] * 4
    assert len(redis.queue) == 1


def test_failed_queue_write_does_not_set_the_replay_marker():
    redis = MemoryRedis(fail_push=True)
    payload = build_payload(sample_pool(), "solana", "2026-06-01T12:00:00Z")
    with pytest.raises(ConnectionError):
        enqueue_observation(redis, payload)
    assert redis.store == {}
    redis.fail_push = False
    assert enqueue_observation(redis, payload) == "queued"


def test_provider_symbols_are_copied_and_names_are_not_invented_as_symbols():
    import json
    from pathlib import Path

    fixture = json.loads(Path(__file__).resolve().parents[2].joinpath("test/fixtures/main_fixtures.json").read_text())
    sample = sample_pool()
    bare = build_payload(sample, "solana", "2026-06-01T12:00:00Z")
    assert "base_token_symbol" not in bare
    assert "quote_token_symbol" not in bare

    included = fixture["provider_sample"]["included"]
    sample["relationships"]["base_token"]["data"]["id"] = included[0]["id"]
    sample["relationships"]["quote_token"]["data"]["id"] = included[1]["id"]
    payload = build_payload(sample, "solana", fixture["times"]["fresh_observed_at"], included=included)
    assert payload["base_token_symbol"] == "FIX"
    assert payload["quote_token_symbol"] == "USDC"
    assert payload["pool_name"] == "SOL/USDC"


def test_malformed_pool_does_not_block_the_next_payload():
    redis = MemoryRedis()
    bad = {"attributes": {"reserve_in_usd": "1"}}
    good = sample_pool()
    assert build_payload(bad, "eth", "2026-06-01T12:00:00Z") is None
    payload = build_payload(good, "solana", "2026-06-01T12:00:00Z")
    assert enqueue_observation(redis, payload) == "queued"
    stored = json.loads(redis.queue[0])
    assert stored["observation_clock"] == "worker_fetch"
    assert stored["observed_at"] == "2026-06-01T12:00:00Z"
    assert stored["pool_address"] == "SoLAcaseSensitive111"
    assert stored["attributes"]["volume_usd"]["h24"] == "5"


async def instant_sleep(_seconds):
    return None


@pytest.mark.asyncio
async def test_timeout_and_5xx_do_not_stamp_freshness():
    clock = lambda: datetime(2026, 6, 1, 12, 0, tzinfo=timezone.utc)
    async with aiohttp.ClientSession() as session:
        with aioresponses() as mocked:
            mocked.get(re.compile(r"https://gecko\.test/networks/eth/new_pools"), exception=TimeoutError())
            page = await fetch_new_pools(session, "eth", 1, api_base="https://gecko.test", clock=clock, sleeper=instant_sleep)
            assert page.observed_at is None
            assert page.error == "timeout"

        with aioresponses() as mocked:
            mocked.get(re.compile(r"https://gecko\.test/networks/eth/new_pools"), status=500)
            page = await fetch_new_pools(session, "eth", 1, api_base="https://gecko.test", clock=clock, sleeper=instant_sleep)
            assert page.observed_at is None
            assert page.error == "http_500"


@pytest.mark.asyncio
async def test_429_then_success_stamps_the_successful_fetch_only():
    clock = lambda: datetime(2026, 6, 1, 12, 2, 10, tzinfo=timezone.utc)
    pattern = re.compile(r"https://gecko\.test/networks/eth/new_pools")
    async with aiohttp.ClientSession() as session:
        with aioresponses() as mocked:
            mocked.get(pattern, status=429, headers={"Retry-After": "0"})
            mocked.get(pattern, status=200, payload={"data": [sample_pool("0xabc123456789")]})
            page = await fetch_new_pools(session, "eth", 1, api_base="https://gecko.test", clock=clock, sleeper=instant_sleep)
    assert page.error is None
    assert page.observed_at == "2026-06-01T12:02:10Z"
    assert page.pools[0]["attributes"]["address"] == "0xabc123456789"


def test_real_redis_handoff_to_rails_consumer():
    redis_lib = pytest.importorskip("redis")
    client = redis_lib.Redis.from_url(REDIS_URL, decode_responses=True)
    try:
        client.ping()
    except Exception as exc:
        if os.getenv("REQUIRE_REDIS") == "1":
            pytest.fail(f"Redis is required but unavailable: {exc}")
        pytest.skip(f"Redis unavailable: {exc}")

    client.delete(REDIS_QUEUE_KEY)
    payload = build_payload(sample_pool("HandoffPool111111111111111111111111"), "solana", "2026-06-01T12:00:00Z")
    assert enqueue_observation(client, payload) == "queued"

    env = os.environ.copy()
    env.update({
        "RAILS_ENV": "test",
        "REDIS_URL": REDIS_URL,
        "REXCHECK_FRESHNESS_TTL_SECONDS": "180",
        "DEXGUARD_USE_HEURISTIC_SCORE": "true",
        "SECRET_KEY_BASE": "test_secret_key_base_not_for_production",
        "DATABASE_HOST": os.getenv("DATABASE_HOST", "localhost"),
        "DATABASE_USERNAME": os.getenv("DATABASE_USERNAME", "postgres"),
        "DATABASE_PASSWORD": os.getenv("DATABASE_PASSWORD", "postgres"),
    })
    completed = subprocess.run(
        ["bundle", "exec", "rails", "runner", "script/consume_one_observation.rb"],
        cwd=ROOT,
        env=env,
        text=True,
        capture_output=True,
        check=False,
    )
    assert completed.returncode == 0, completed.stderr
    assert "HandoffPool111111111111111111111111" in completed.stdout
    assert "worker_fetch" in completed.stdout
