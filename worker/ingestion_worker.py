"""
rexcheck Ingestion Worker
=========================
Polls GeckoTerminal and pushes observations to the Redis queue
`rexcheck:raw_pools`, where Rails scores them.

Polling is scheduled, not a fixed loop (see scheduler.py and poller.py):
busy pools are checked every minute and quiet ones every 10 to 30 minutes,
within one shared budget of calls per minute, with backoff on 429s and errors.
Each observation carries the interval it is checked at, so Rails can say how
long the reading stays current.

Usage:
    python ingestion_worker.py

Environment Variables:
    REDIS_URL                   Redis connection URL (default: redis://localhost:6379/0)
    NETWORKS                    Comma-separated networks to discover new pools on
                                (default: eth,solana,base,arbitrum,polygon_pos,bsc,avalanche,optimism)
    GECKO_API_BASE_URL          GeckoTerminal API base URL
                                (default: https://api.geckoterminal.com/api/v2)
    GECKO_CALLS_PER_MINUTE      Call budget (default: 5, the keyless limit CoinGecko
                                documents as "~5 calls/min, dynamic")
    DISCOVERY_INTERVAL_SECONDS  How often each network's new-pools page is read (default: 600)
    MAX_TRACKED_POOLS           Pools the scheduler keeps checking (default: 3000)
    POLL_INTERVAL               No longer used; the scheduler sets each pool's interval.
"""

import asyncio
import json
import logging
import os
import signal
import sys
import time

import aiohttp
import redis
from dotenv import load_dotenv
from observation import REDIS_QUEUE_KEY
from poller import Poller
from scheduler import Planner, RateBudget

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

load_dotenv()

REDIS_URL = os.getenv("REDIS_URL", "redis://localhost:6379/0")
NETWORKS = [
    network.strip()
    for network in os.getenv("NETWORKS", "eth,solana,base,arbitrum,polygon_pos,bsc,avalanche,optimism").split(",")
    if network.strip()
]
GECKO_API_BASE_URL = os.getenv(
    "GECKO_API_BASE_URL",
    "https://api.geckoterminal.com/api/v2"
)
GECKO_CALLS_PER_MINUTE = float(os.getenv("GECKO_CALLS_PER_MINUTE", "5"))
DISCOVERY_INTERVAL_SECONDS = int(os.getenv("DISCOVERY_INTERVAL_SECONDS", "600"))
MAX_TRACKED_POOLS = int(os.getenv("MAX_TRACKED_POOLS", "3000"))

# ---------------------------------------------------------------------------
# Structured JSON Logging (Datadog-compatible)
# ---------------------------------------------------------------------------


class JSONFormatter(logging.Formatter):
    """Structured JSON log formatter for Datadog Log Management."""

    def format(self, record):
        log_entry = {
            "timestamp": self.formatTime(record, self.datefmt),
            "level": record.levelname,
            "logger": record.name,
            "message": record.getMessage(),
            "service": "rexcheck-worker",
        }
        # Add extra fields if present (pool_address, network_id, etc.)
        for key in ("pool_address", "network_id", "cycle", "duration"):
            if hasattr(record, key):
                log_entry[key] = getattr(record, key)
        if record.exc_info:
            log_entry["exception"] = self.formatException(record.exc_info)
        return json.dumps(log_entry)


# Use JSON format when DD_LOGS_INJECTION is set, otherwise human-readable
if os.getenv("DD_LOGS_INJECTION", "").lower() in ("true", "1"):
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JSONFormatter(datefmt="%Y-%m-%dT%H:%M:%S%z"))
    logging.root.handlers = [handler]
    logging.root.setLevel(logging.INFO)
else:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(name)s — %(message)s",
        datefmt="%Y-%m-%d %H:%M:%S",
        stream=sys.stdout,
    )
logger = logging.getLogger("rexcheck.worker")

# ---------------------------------------------------------------------------
# Observability (Datadog Metrics)
# ---------------------------------------------------------------------------

try:
    from observability import (
        emit_duplicate_dropped,
        emit_ingested_pool,
        emit_poll_cycle_duration,
        emit_queue_depth,
    )
except ImportError:
    # Fallback no-ops if observability module isn't available
    def emit_duplicate_dropped(*a, **kw): pass
    def emit_ingested_pool(*a, **kw): pass
    def emit_poll_cycle_duration(*a, **kw): pass
    def emit_queue_depth(*a, **kw): pass

# ---------------------------------------------------------------------------
# Graceful Shutdown
# ---------------------------------------------------------------------------

shutdown_event = asyncio.Event()


def install_signal_handlers():
    def _signal_handler(sig, frame):
        logger.info(f"Received signal {sig}. Initiating graceful shutdown…")
        shutdown_event.set()

    signal.signal(signal.SIGINT, _signal_handler)
    signal.signal(signal.SIGTERM, _signal_handler)

# ---------------------------------------------------------------------------
# Redis Connection
# ---------------------------------------------------------------------------


def get_redis_client() -> redis.Redis:
    """Create and return a Redis client."""
    return redis.from_url(REDIS_URL, decode_responses=True)


# ---------------------------------------------------------------------------
# Worker Main Loop
# ---------------------------------------------------------------------------


def build_poller(session: aiohttp.ClientSession, redis_client: redis.Redis) -> Poller:
    planner = Planner(
        networks=NETWORKS,
        discovery_interval=DISCOVERY_INTERVAL_SECONDS,
        max_tracked=MAX_TRACKED_POOLS,
    )
    budget = RateBudget(per_minute=GECKO_CALLS_PER_MINUTE)
    return Poller(
        planner=planner,
        budget=budget,
        redis=redis_client,
        session=session,
        api_base=GECKO_API_BASE_URL,
        on_queued=lambda network, address: emit_ingested_pool(network=network, pool_address=address),
    )


async def report(poller: Poller, redis_client: redis.Redis) -> None:
    """One log line and a few metrics a minute."""
    while not shutdown_event.is_set():
        try:
            await asyncio.wait_for(shutdown_event.wait(), timeout=60)
            return
        except asyncio.TimeoutError:
            pass
        status = poller.status(time.time())
        tiers = ", ".join(f"{t['label'].lower()} {t['count']}" for t in status["tiers"])
        queue_size = redis_client.llen(REDIS_QUEUE_KEY)
        emit_queue_depth(queue_size)
        logger.info(
            f"Scheduler: {status['calls_last_minute']}/{status['budget_per_minute']:g} calls last minute | "
            f"needs {status['demand_per_minute']}/min | tracked {status['tracked']} ({tiers}) | "
            f"queue {queue_size}"
            + (f" | paused until {status['paused_until']}" if status["paused_until"] else "")
        )


async def main():
    """Main worker loop."""
    logger.info("=" * 60)
    logger.info("rexcheck Ingestion Worker starting up")
    logger.info(f"  Redis URL:      {REDIS_URL}")
    logger.info(f"  Call budget:    {GECKO_CALLS_PER_MINUTE:g} per minute")
    logger.info(f"  Networks:       {', '.join(NETWORKS)}")
    logger.info(f"  Discovery:      every {DISCOVERY_INTERVAL_SECONDS}s per network")
    logger.info(f"  API Base:       {GECKO_API_BASE_URL}")
    if os.getenv("POLL_INTERVAL"):
        logger.info("  POLL_INTERVAL is set but no longer used: the scheduler sets each pool's interval.")
    logger.info("=" * 60)

    redis_client = get_redis_client()

    # Verify Redis connectivity
    try:
        redis_client.ping()
        logger.info("✓ Redis connection established")
    except redis.ConnectionError as e:
        logger.critical(f"✗ Cannot connect to Redis: {e}")
        sys.exit(1)

    connector = aiohttp.TCPConnector(limit=4, limit_per_host=2)

    async with aiohttp.ClientSession(connector=connector) as session:
        poller = build_poller(session, redis_client)
        await asyncio.gather(poller.run(shutdown_event), report(poller, redis_client))

    logger.info("Worker shut down gracefully. Goodbye!")


if __name__ == "__main__":
    install_signal_handlers()
    asyncio.run(main())
