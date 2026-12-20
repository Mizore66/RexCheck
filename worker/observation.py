"""Observation queue helpers.

A successful provider response is stamped with the worker's UTC fetch time.
GeckoTerminal does not provide a separate observation timestamp. pool_created_at
stays a pool fact and is never used as observed_at.

Deduplication is per event (network, address, observed_at), not per unchanged
volume or reserve. The Redis marker is written only after the queue push
succeeds, and it expires after REPLAY_TTL_SECONDS. A later poll has a new
observed_at, so unchanged reserves can refresh freshness.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any, Awaitable, Callable

import aiohttp

REDIS_QUEUE_KEY = "rexcheck:raw_pools"
MULTI_POOL_LIMIT = 30  # keyless /pools/multi accepts up to 30 addresses
REPLAY_TTL_SECONDS = 600
MAX_RETRY_AFTER_SECONDS = 30
DEFAULT_ATTEMPTS = 2


def format_utc(value: datetime) -> str:
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def event_id(network: str, address: str, observed_at: str) -> str:
    raw = f"{network}\n{address}\n{observed_at}".encode()
    return hashlib.sha256(raw).hexdigest()


def replay_key(identifier: str) -> str:
    return f"rexcheck:observation_replay:{identifier}"


def _symbol_from_provider(relationships: dict, included: list | None, role: str) -> str | None:
    """Copy a token symbol from the provider document. Never derive one from the pool name."""
    rel = (relationships or {}).get(role) or {}
    data = rel.get("data") or {}
    if not isinstance(data, dict):
        return None
    embedded = (data.get("attributes") or {}).get("symbol") if isinstance(data.get("attributes"), dict) else None
    if isinstance(embedded, str) and embedded.strip():
        return embedded.strip()
    token_id = data.get("id")
    if not token_id or not included:
        return None
    for item in included:
        if not isinstance(item, dict) or item.get("id") != token_id:
            continue
        attributes = item.get("attributes") or {}
        symbol = attributes.get("symbol") if isinstance(attributes, dict) else None
        if isinstance(symbol, str) and symbol.strip():
            return symbol.strip()
    return None


def build_payload(
    pool_data: dict,
    network: str,
    observed_at: str,
    included: list | None = None,
    poll: dict | None = None,
) -> dict | None:
    attrs = pool_data.get("attributes") or {}
    if not isinstance(attrs, dict):
        return None
    address = attrs.get("address") or ""
    if not address or not network or not observed_at:
        return None

    relationships = pool_data.get("relationships") or {}
    base_token_id = relationships.get("base_token", {}).get("data", {}).get("id", "")
    quote_token_id = relationships.get("quote_token", {}).get("data", {}).get("id", "")
    base_token_address = base_token_id.split("_", 1)[-1] if "_" in base_token_id else base_token_id
    quote_token_address = quote_token_id.split("_", 1)[-1] if "_" in quote_token_id else quote_token_id

    payload = {
        "network_id": network,
        "pool_name": attrs.get("name") or "Unknown Pool",
        "pool_address": address,
        "base_token_address": base_token_address,
        "quote_token_address": quote_token_address,
        "volume_usd": attrs.get("volume_usd", {}),
        "reserve_in_usd": None if attrs.get("reserve_in_usd") is None else str(attrs.get("reserve_in_usd")),
        "pool_created_at": attrs.get("pool_created_at") or "",
        "attributes": attrs,
        "relationships": relationships,
        "observed_at": observed_at,
        "observation_clock": "worker_fetch",
    }
    base_symbol = _symbol_from_provider(relationships, included, "base_token")
    quote_symbol = _symbol_from_provider(relationships, included, "quote_token")
    if base_symbol:
        payload["base_token_symbol"] = base_symbol
    if quote_symbol:
        payload["quote_token_symbol"] = quote_symbol
    if poll:
        # How often the scheduler checks this pool. Rails uses it to say how
        # long this reading stays current, and shows it to people.
        payload["poll_interval_seconds"] = int(poll["interval"])
        payload["poll_tier"] = str(poll["tier"])
    payload["event_id"] = event_id(network, address, observed_at)
    return payload


def enqueue_observation(redis_client, payload: dict, ttl: int = REPLAY_TTL_SECONDS) -> str:
    """Push first. The replay marker is set only after the push succeeds."""
    identifier = payload["event_id"]
    key = replay_key(identifier)
    if redis_client.get(key):
        return "replay"
    redis_client.rpush(REDIS_QUEUE_KEY, json.dumps(payload, separators=(",", ":")))
    redis_client.setex(key, ttl, "1")
    return "queued"


@dataclass
class FetchPage:
    pools: list[dict[str, Any]]
    observed_at: str | None = None
    error: str | None = None
    included: list | None = None
    retry_after: float | None = None


def _retry_after(resp) -> float | None:
    try:
        return max(0.0, float(resp.headers.get("Retry-After", "")))
    except (TypeError, ValueError):
        return None


async def fetch_pools_multi(
    session: aiohttp.ClientSession,
    network: str,
    addresses: list[str],
    *,
    api_base: str,
    clock: Callable[[], datetime] | None = None,
) -> FetchPage:
    """Up to 30 pools of one network in one call. A single attempt: the
    scheduler owns retries and backoff, so a 429 is returned, not slept on."""
    clock = clock or (lambda: datetime.now(timezone.utc))
    if not addresses:
        return FetchPage(pools=[], error="no_addresses")
    if len(addresses) > MULTI_POOL_LIMIT:
        raise ValueError(f"at most {MULTI_POOL_LIMIT} addresses per call")
    url = f"{api_base}/networks/{network}/pools/multi/{','.join(addresses)}"
    params = {"include": "base_token,quote_token"}
    headers = {"Accept": "application/json;version=20230302", "User-Agent": "rexcheck-worker/1.0"}
    try:
        async with session.get(url, params=params, headers=headers, timeout=15) as resp:
            if resp.status == 429:
                return FetchPage(pools=[], error="http_429", retry_after=_retry_after(resp))
            if resp.status != 200:
                return FetchPage(pools=[], error=f"http_{resp.status}")
            data = await resp.json()
            pools = data.get("data", [])
            if not isinstance(pools, list):
                return FetchPage(pools=[], error="bad_payload")
            return FetchPage(pools=pools, observed_at=format_utc(clock()), included=data.get("included") or [])
    except TimeoutError:
        return FetchPage(pools=[], error="timeout")
    except aiohttp.ClientError:
        return FetchPage(pools=[], error="http_error")
    except ValueError:
        return FetchPage(pools=[], error="bad_payload")


async def fetch_new_pools(
    session: aiohttp.ClientSession,
    network: str,
    page: int = 1,
    *,
    api_base: str,
    clock: Callable[[], datetime] | None = None,
    sleeper: Callable[[float], Awaitable[None]] | None = None,
    max_attempts: int = DEFAULT_ATTEMPTS,
    max_retry_after: int = MAX_RETRY_AFTER_SECONDS,
) -> FetchPage:
    clock = clock or (lambda: datetime.now(timezone.utc))
    sleeper = sleeper or __import__("asyncio").sleep
    url = f"{api_base}/networks/{network}/new_pools"
    params = {"page": page, "include": "base_token,quote_token"}
    headers = {"Accept": "application/json;version=20230302", "User-Agent": "rexcheck-worker/1.0"}

    for attempt in range(1, max_attempts + 1):
        try:
            async with session.get(url, params=params, headers=headers, timeout=15) as resp:
                if resp.status == 429:
                    try:
                        retry_after = int(resp.headers.get("Retry-After", "1"))
                    except ValueError:
                        retry_after = 1
                    retry_after = max(0, min(retry_after, max_retry_after))
                    if attempt < max_attempts:
                        await sleeper(retry_after)
                        continue
                    return FetchPage(pools=[], error="http_429", retry_after=_retry_after(resp))

                if resp.status != 200:
                    return FetchPage(pools=[], error=f"http_{resp.status}")

                data = await resp.json()
                pools = data.get("data", [])
                if not isinstance(pools, list):
                    return FetchPage(pools=[], error="bad_payload")
                return FetchPage(pools=pools, observed_at=format_utc(clock()), included=data.get("included") or [])
        except TimeoutError:
            return FetchPage(pools=[], error="timeout")
        except aiohttp.ClientError:
            return FetchPage(pools=[], error="http_error")

    return FetchPage(pools=[], error="http_429")
