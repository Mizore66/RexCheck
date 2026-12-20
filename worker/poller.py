"""The scheduler's run loop: the only code here that does I/O.

Each turn of the loop asks the Planner for the most useful call, waits for
the RateBudget to allow it, makes it, queues the observations for Rails, and
reschedules. State that people and Rails need is written to Redis:

    rexcheck:tracked_pools      SET   "network:address" of every pool Rails
                                      knows. Rails writes it; we read it every
                                      minute and start tracking new members.
    rexcheck:poll_schedule      HASH  "network:address" -> JSON tier,
                                      interval, next_due, last_polled. Read back
                                      at startup so a restart does not re-poll
                                      everything at once.
    rexcheck:scheduler:status   JSON  budget, calls in the last minute, pause,
                                      pools per tier. Expires after 3 minutes,
                                      so its presence is also the heartbeat
                                      that tells Rails to stop polling itself.
"""

from __future__ import annotations

import asyncio
import json
import logging
import time
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Awaitable, Callable

from observation import build_payload, enqueue_observation, fetch_new_pools, fetch_pools_multi
from scheduler import TIERS, Discovery, Planner, PoolBatch, RateBudget, describe

logger = logging.getLogger("rexcheck.worker.poller")

TRACKED_POOLS_KEY = "rexcheck:tracked_pools"
SCHEDULE_KEY = "rexcheck:poll_schedule"
STATUS_KEY = "rexcheck:scheduler:status"
STATUS_TTL_SECONDS = 180
SYNC_EVERY_SECONDS = 60
PUBLISH_EVERY_SECONDS = 5
IDLE_SLEEP_SECONDS = 5.0


def iso(ts: float | None) -> str | None:
    if ts is None:
        return None
    return datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


@dataclass
class Poller:
    planner: Planner
    budget: RateBudget
    redis: object
    session: object
    api_base: str
    clock: Callable[[], float] = time.time
    sleeper: Callable[[float], Awaitable[None]] = asyncio.sleep
    fetch_multi: Callable = fetch_pools_multi
    fetch_discovery: Callable = fetch_new_pools
    on_queued: Callable[[str, str], None] = lambda network, address: None

    last_sync: float = field(default=float("-inf"))
    last_publish: float = field(default=float("-inf"))
    calls: int = 0
    queued: int = 0

    # -- state in Redis ------------------------------------------------------

    def load_state(self) -> int:
        """Pick up where the last run left off."""
        now = self.clock()
        loaded = 0
        for key, raw in (self.redis.hgetall(SCHEDULE_KEY) or {}).items():
            network, _, address = str(key).partition(":")
            if not network or not address:
                continue
            try:
                state = json.loads(raw)
            except (TypeError, ValueError):
                state = None
            self.planner.track(network, address, now, state=state)
            loaded += 1
        return loaded

    def sync_tracked(self, now: float) -> int:
        """Start tracking pools Rails knows about that we have not seen yet.

        Only into free room: past the cap the planner drops the quietest
        pools, and re-adding them every minute would only churn. Pools found
        by discovery still get in, because they replace the quietest.
        """
        added = 0
        for member in self.redis.smembers(TRACKED_POOLS_KEY) or ():
            if len(self.planner.pools) >= self.planner.max_tracked:
                break
            network, _, address = str(member).partition(":")
            if network and address and f"{network}:{address}" not in self.planner.pools:
                self.planner.track(network, address, now)
                added += 1
        self.last_sync = now
        return added

    def save(self, pools) -> None:
        mapping = {pool.key: json.dumps(pool.to_state()) for pool in pools}
        if mapping:
            self.redis.hset(SCHEDULE_KEY, mapping=mapping)

    def status(self, now: float) -> dict:
        counts = self.planner.tier_counts()
        return {
            "updated_at": iso(now),
            "budget_per_minute": self.budget.per_minute,
            "calls_last_minute": self.budget.calls_last_minute(now),
            "paused_until": iso(self.budget.paused_until) if self.budget.paused_until > now else None,
            "demand_per_minute": self.planner.demand_per_minute(),
            "tracked": len(self.planner.pools),
            "networks": list(self.planner.networks),
            "discovery_interval": self.planner.discovery_interval,
            "tiers": [
                {"name": t.name, "label": t.label, "interval": t.interval, "count": counts[t.name], "rule": describe(t)}
                for t in TIERS.values()
            ],
        }

    def publish(self, now: float) -> None:
        self.redis.set(STATUS_KEY, json.dumps(self.status(now)), ex=STATUS_TTL_SECONDS)
        self.last_publish = now

    # -- the loop ------------------------------------------------------------

    async def step(self) -> str:
        """One turn of the loop. Returns what it did, for logs and tests."""
        now = self.clock()
        if now - self.last_sync >= SYNC_EVERY_SECONDS:
            self.sync_tracked(now)
        if now - self.last_publish >= PUBLISH_EVERY_SECONDS:
            self.publish(now)

        task = self.planner.next_task(now)
        if task is None:
            await self.sleeper(IDLE_SLEEP_SECONDS)
            return "idle"
        wait = self.budget.wait_time(now)
        if wait > 0:
            await self.sleeper(min(wait, IDLE_SLEEP_SECONDS))
            return "waiting"

        self.budget.try_spend(now)
        self.calls += 1
        if isinstance(task, Discovery):
            return await self.discover(task, now)
        return await self.refresh(task, now)

    async def run(self, stop: asyncio.Event) -> None:
        loaded = self.load_state()
        logger.info("Scheduler started with %d saved pools, budget %.1f calls/min", loaded, self.budget.per_minute)
        while not stop.is_set():
            try:
                await self.step()
            except Exception:
                logger.exception("Scheduler step failed")
                await self.sleeper(IDLE_SLEEP_SECONDS)

    # -- calls ---------------------------------------------------------------

    def _failed(self, page, now: float) -> float:
        if page.error == "http_429":
            paused = self.budget.on_rate_limited(now, page.retry_after)
        else:
            paused = self.budget.on_error(now)
        logger.warning("GeckoTerminal %s; pausing all calls for %.0fs", page.error, paused)
        return paused

    def _queue(self, pool_data: dict, network: str, page, now: float):
        attrs = pool_data.get("attributes") or {}
        address = attrs.get("address")
        if not address:
            return None
        tracked = self.planner.observed(network, address, attrs, now)
        payload = build_payload(pool_data, network, page.observed_at, included=page.included, poll=tracked.to_state())
        if payload and enqueue_observation(self.redis, payload) == "queued":
            self.queued += 1
            self.on_queued(network, address)
        return tracked

    async def refresh(self, batch: PoolBatch, now: float) -> str:
        addresses = [pool.address for pool in batch.pools]
        page = await self.fetch_multi(self.session, batch.network, addresses, api_base=self.api_base)
        if page.error:
            paused = self._failed(page, now)
            self.planner.retry_soon(batch.pools, now, delay=max(30.0, paused))
            self.save(batch.pools)
            return f"refresh_failed:{page.error}"

        self.budget.on_success()
        returned = {}
        for pool_data in page.pools:
            address = (pool_data.get("attributes") or {}).get("address")
            if address:
                returned[address] = pool_data
                returned.setdefault(address.lower(), pool_data)
        for pool in batch.pools:
            data = returned.get(pool.address) or returned.get(pool.address.lower())
            if data is None:
                self.planner.missing(pool, now)
            else:
                # Keep Rails' spelling of the address: Solana is case-sensitive.
                data.setdefault("attributes", {})["address"] = pool.address
                self._queue(data, batch.network, page, now)
        self.save(batch.pools)
        return f"refreshed:{len(page.pools)}/{len(batch.pools)}"

    async def discover(self, task: Discovery, now: float) -> str:
        page = await self.fetch_discovery(self.session, task.network, 1, api_base=self.api_base, max_attempts=1)
        if page.error:
            paused = self._failed(page, now)
            self.planner.discovery_failed(task.network, now, delay=max(60.0, paused))
            return f"discovery_failed:{page.error}"

        self.budget.on_success()
        self.planner.discovered(task.network, now)
        # A discovery page is a full reading of every pool on it, so those
        # pools count as checked now and are not asked for again until due.
        touched = [t for t in (self._queue(p, task.network, page, now) for p in page.pools) if t]
        self.save(touched)
        return f"discovered:{len(touched)}"
