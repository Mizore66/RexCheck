"""Polling scheduler: which GeckoTerminal call to make next, and when.

Everything here is pure: no network, no Redis, no sleeping. The clock is
passed in as `now` (unix seconds), so every rule is unit tested directly.
The run loop that does the I/O is in poller.py.

Three ideas, each small enough to explain in a sentence:

1. Tiers. A pool's own trading activity picks how often it is checked:
   busy pools every minute, quiet ones every 10 to 30 minutes.
2. A shared budget. Every call (pool refresh or new-pool discovery) spends
   one token from a bucket that refills at the API's rate limit. A 429 or an
   error empties the bucket and pauses it, with growing waits on repeats.
3. Batching. GeckoTerminal returns up to 30 pools of one network in one call,
   so each call refreshes the most overdue pools of one network, topped up
   with pools of that network that are nearly due.
"""

from __future__ import annotations

import random
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Callable, Iterable

# ---------------------------------------------------------------------------
# Tiers
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Tier:
    name: str
    interval: int  # seconds between checks
    label: str     # what a person sees


# GeckoTerminal's pool responses carry `Cache-Control: s-maxage=60`, so asking
# for the same pool more often than once a minute returns the same data.
# That makes 60 seconds the floor for the busiest tier.
BUSY = Tier("busy", 60, "Busy")
ACTIVE = Tier("active", 180, "Active")
QUIET = Tier("quiet", 600, "Quiet")
DORMANT = Tier("dormant", 1800, "Dormant")
TIERS = {tier.name: tier for tier in (BUSY, ACTIVE, QUIET, DORMANT)}


@dataclass(frozen=True)
class TierRules:
    """Thresholds for choosing a tier. All of them are per pool."""

    busy_trades_h1: int = 60          # a trade a minute or more
    busy_volume_h1_usd: float = 50_000
    new_pool_seconds: int = 3600      # pools under an hour old are busy: that is when rugs happen
    active_trades_h1: int = 6         # a trade every ten minutes
    quiet_trades_h24: int = 1         # anything at all in a day


def describe(tier: Tier, rules: TierRules = TierRules()) -> str:
    """The rule for a tier in plain words, for the dashboard."""
    if tier is BUSY:
        return (
            f"{rules.busy_trades_h1}+ trades or ${rules.busy_volume_h1_usd:,.0f}+ volume in the last hour, "
            f"or under {rules.new_pool_seconds // 60} minutes old"
        )
    if tier is ACTIVE:
        return f"{rules.active_trades_h1}+ trades in the last hour"
    if tier is QUIET:
        return "at least one trade in the last day"
    return "no trades in the last day"


def _trades(attrs: dict, window: str) -> int | None:
    bucket = ((attrs.get("transactions") or {}).get(window)) or None
    if not isinstance(bucket, dict):
        return None
    try:
        return int(bucket.get("buys") or 0) + int(bucket.get("sells") or 0)
    except (TypeError, ValueError):
        return None


def _number(value: Any) -> float | None:
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def _age_seconds(attrs: dict, now: float) -> float | None:
    raw = attrs.get("pool_created_at")
    if not raw:
        return None
    try:
        created = datetime.fromisoformat(str(raw).replace("Z", "+00:00"))
    except ValueError:
        return None
    if created.tzinfo is None:
        created = created.replace(tzinfo=timezone.utc)
    return now - created.timestamp()


def classify(attrs: dict, now: float, rules: TierRules = TierRules()) -> Tier:
    """Pick a tier from one GeckoTerminal pool `attributes` object."""
    trades_h1 = _trades(attrs, "h1")
    trades_h24 = _trades(attrs, "h24")
    volume_h1 = _number((attrs.get("volume_usd") or {}).get("h1"))
    age = _age_seconds(attrs, now)

    if age is not None and 0 <= age < rules.new_pool_seconds:
        return BUSY
    if trades_h1 is not None and trades_h1 >= rules.busy_trades_h1:
        return BUSY
    if volume_h1 is not None and volume_h1 >= rules.busy_volume_h1_usd:
        return BUSY
    if trades_h1 is not None and trades_h1 >= rules.active_trades_h1:
        return ACTIVE
    if trades_h24 is None:
        # No activity data at all: check it at the middle rate until we know.
        return ACTIVE
    if trades_h24 >= rules.quiet_trades_h24:
        return QUIET
    return DORMANT


# ---------------------------------------------------------------------------
# Rate budget
# ---------------------------------------------------------------------------


@dataclass
class RateBudget:
    """A token bucket shared by every GeckoTerminal call.

    `per_minute` tokens refill evenly over each minute, up to `burst`. One
    call spends one token. After a 429 the bucket is emptied and paused for
    the longer of the server's Retry-After and an exponential backoff
    (base x 2^(n-1), capped), because the keyless limit is shared and dynamic,
    and it refills only once the pause is over.
    Other errors pause it for a shorter backoff. A success resets both.
    """

    per_minute: float = 5.0
    burst: float = 2.0
    rate_limit_backoff: float = 30.0
    error_backoff: float = 5.0
    max_backoff: float = 600.0
    jitter: Callable[[], float] = field(default=lambda: random.uniform(0.0, 0.2))

    tokens: float = 0.0
    updated_at: float | None = None
    paused_until: float = 0.0
    consecutive_429: int = 0
    consecutive_errors: int = 0
    spent: list[float] = field(default_factory=list)

    def _refill(self, now: float) -> None:
        if self.updated_at is None:
            self.tokens = self.burst
        else:
            # Nothing refills during a pause, so the end of a 429 backoff is
            # not followed by a burst.
            since = max(self.updated_at, min(self.paused_until, now))
            self.tokens = min(self.burst, self.tokens + (now - since) * self.per_minute / 60.0)
        self.updated_at = now

    def wait_time(self, now: float) -> float:
        """Seconds until a call may be made. Zero means now."""
        self._refill(now)
        if now < self.paused_until:
            return self.paused_until - now
        if self.tokens >= 1.0:
            return 0.0
        return (1.0 - self.tokens) * 60.0 / self.per_minute

    def try_spend(self, now: float) -> bool:
        if self.wait_time(now) > 0:
            return False
        self.tokens -= 1.0
        self.spent.append(now)
        self.spent = [t for t in self.spent if t > now - 60.0]
        return True

    def calls_last_minute(self, now: float) -> int:
        return sum(1 for t in self.spent if t > now - 60.0)

    def _pause(self, now: float, seconds: float) -> float:
        seconds = min(self.max_backoff, seconds) * (1.0 + self.jitter())
        self.tokens = 0.0
        self.updated_at = now
        self.paused_until = max(self.paused_until, now + seconds)
        return seconds

    def on_rate_limited(self, now: float, retry_after: float | None = None) -> float:
        self.consecutive_429 += 1
        backoff = self.rate_limit_backoff * 2 ** (self.consecutive_429 - 1)
        return self._pause(now, max(backoff, retry_after or 0.0))

    def on_error(self, now: float) -> float:
        self.consecutive_errors += 1
        return self._pause(now, self.error_backoff * 2 ** (self.consecutive_errors - 1))

    def on_success(self) -> None:
        self.consecutive_429 = 0
        self.consecutive_errors = 0


# ---------------------------------------------------------------------------
# What to poll next
# ---------------------------------------------------------------------------


@dataclass
class TrackedPool:
    network: str
    address: str
    tier: Tier = ACTIVE
    next_due: float = 0.0
    last_polled: float | None = None
    misses: int = 0  # requested but missing from the response, in a row

    @property
    def key(self) -> str:
        return f"{self.network}:{self.address}"

    def overdue_ratio(self, now: float) -> float:
        """How late the check is, in units of the pool's own interval.

        A busy pool one minute late (1.0) outranks a dormant pool five
        minutes late (0.17): lateness matters relative to the promise.
        """
        return (now - self.next_due) / self.tier.interval

    def to_state(self) -> dict:
        return {
            "tier": self.tier.name,
            "interval": self.tier.interval,
            "label": self.tier.label,
            "next_due": round(self.next_due, 3),
            "last_polled": None if self.last_polled is None else round(self.last_polled, 3),
        }


@dataclass(frozen=True)
class PoolBatch:
    network: str
    pools: list[TrackedPool]


@dataclass(frozen=True)
class Discovery:
    network: str


@dataclass
class Planner:
    networks: list[str]
    batch_size: int = 30           # GeckoTerminal's keyless maximum for /pools/multi
    discovery_interval: int = 600  # each network's new-pools page, every 10 minutes
    fill_ahead: float = 0.5        # top up a batch with pools due within half their interval
    max_tracked: int = 3000
    max_misses: int = 3            # then the pool is checked as dormant

    pools: dict[str, TrackedPool] = field(default_factory=dict)
    discovery_due: dict[str, float] = field(default_factory=dict)

    def __post_init__(self) -> None:
        for network in self.networks:
            self.discovery_due.setdefault(network, 0.0)

    # -- registry -----------------------------------------------------------

    def track(self, network: str, address: str, now: float, state: dict | None = None) -> TrackedPool:
        """Add a pool if it is new. Saved state keeps its place after a restart."""
        key = f"{network}:{address}"
        pool = self.pools.get(key)
        if pool:
            return pool
        pool = TrackedPool(network=network, address=address, next_due=now)
        if state:
            pool.tier = TIERS.get(state.get("tier"), ACTIVE)
            pool.next_due = float(state.get("next_due") or now)
            pool.last_polled = state.get("last_polled")
        self.pools[key] = pool
        self._evict(now)
        return pool

    def _evict(self, now: float) -> None:
        """Past the cap, stop tracking the quietest, least recently checked pools."""
        excess = len(self.pools) - self.max_tracked
        if excess <= 0:
            return
        order = sorted(self.pools.values(), key=lambda p: (-p.tier.interval, p.last_polled or 0.0))
        for pool in order[:excess]:
            del self.pools[pool.key]

    def observed(self, network: str, address: str, attrs: dict, now: float) -> TrackedPool:
        """A fresh reading arrived (from a batch or a discovery page): re-tier and reschedule."""
        pool = self.track(network, address, now)
        pool.tier = classify(attrs, now)
        pool.last_polled = now
        pool.next_due = now + pool.tier.interval
        pool.misses = 0
        return pool

    def missing(self, pool: TrackedPool, now: float) -> None:
        """Requested but not returned. GeckoTerminal ignores unknown addresses."""
        pool.misses += 1
        if pool.misses >= self.max_misses:
            pool.tier = DORMANT
        pool.next_due = now + pool.tier.interval

    def retry_soon(self, pools: Iterable[TrackedPool], now: float, delay: float = 30.0) -> None:
        """A call failed. Keep the pools due, but not before the budget pauses."""
        for pool in pools:
            pool.next_due = max(pool.next_due, now + delay)

    # -- choosing the next call ---------------------------------------------

    def next_task(self, now: float) -> PoolBatch | Discovery | None:
        """The single most useful call to make now, or None if nothing is due."""
        best_pool = max(
            (p for p in self.pools.values() if p.next_due <= now),
            key=lambda p: p.overdue_ratio(now),
            default=None,
        )
        best_network = min(
            (n for n, due in self.discovery_due.items() if due <= now),
            key=lambda n: self.discovery_due[n],
            default=None,
        )

        if best_network is not None:
            discovery_ratio = (now - self.discovery_due[best_network]) / self.discovery_interval
            if best_pool is None or discovery_ratio >= best_pool.overdue_ratio(now):
                return Discovery(best_network)
        if best_pool is None:
            return None
        return self._batch_for(best_pool.network, now)

    def _batch_for(self, network: str, now: float) -> PoolBatch:
        same_network = [p for p in self.pools.values() if p.network == network]
        due = sorted((p for p in same_network if p.next_due <= now), key=lambda p: -p.overdue_ratio(now))
        batch = due[: self.batch_size]
        if len(batch) < self.batch_size:
            # The call costs the same with 1 address or 30, so fill it with
            # pools that would be due soon anyway.
            soon = sorted(
                (p for p in same_network if now < p.next_due <= now + p.tier.interval * self.fill_ahead),
                key=lambda p: p.next_due,
            )
            batch += soon[: self.batch_size - len(batch)]
        return PoolBatch(network, batch)

    def discovered(self, network: str, now: float) -> None:
        self.discovery_due[network] = now + self.discovery_interval

    def discovery_failed(self, network: str, now: float, delay: float = 60.0) -> None:
        self.discovery_due[network] = now + delay

    # -- reporting ----------------------------------------------------------

    def tier_counts(self) -> dict[str, int]:
        counts = {name: 0 for name in TIERS}
        for pool in self.pools.values():
            counts[pool.tier.name] += 1
        return counts

    def demand_per_minute(self) -> float:
        """Calls a minute this pool set needs if every pool is checked on time."""
        checks: dict[str, float] = {}
        shortest: dict[str, int] = {}
        for pool in self.pools.values():
            checks[pool.network] = checks.get(pool.network, 0.0) + 60.0 / pool.tier.interval
            shortest[pool.network] = min(shortest.get(pool.network, pool.tier.interval), pool.tier.interval)
        # A network needs one call per batch of checks, and at least one call
        # per its shortest interval, however few pools it has.
        batches = sum(max(n / self.batch_size, 60.0 / shortest[net]) for net, n in checks.items())
        discovery = len(self.networks) * 60.0 / self.discovery_interval
        return round(batches + discovery, 2)
