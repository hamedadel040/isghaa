# SPDX-License-Identifier: AGPL-3.0-or-later
"""Select quota/job-store/queue implementations from settings.

Default (``ISGHAA_STORE_BACKEND`` unset or ``memory``) is exactly the
original single-process in-memory behaviour — no extra dependency is
imported. ``redis`` / ``postgres`` opt into the durable adapters in
app/redis_store.py / app/postgres_store.py behind the same
app/ports.py contracts; their client packages live in the optional
requirements-store.txt and are imported lazily here, only when the
backend is selected. Selecting a backend without its URL/DSN or
package fails fast at startup — never a silent fallback to memory,
which would quietly split quota/queue state across instances.
"""
from __future__ import annotations

import logging
import threading
from dataclasses import dataclass
from typing import Callable

from .config import Settings
from .idempotency import InMemoryIdempotencyStore
from .jobs import InMemoryJobStore, JobQueue
from .quota import DailyQuota

log = logging.getLogger("isghaa.store_backends")


@dataclass
class StoreBackend:
    name: str  # memory | redis | postgres
    quota: object  # QuotaPort
    job_store: object  # JobStorePort
    idempotency: object  # IdempotencyPort
    # (handler, on_dropped=None, store=None) -> JobQueuePort, sized
    # from settings; store overrides the backend's job store (an
    # injected JobStorePort must be the one the queue writes to).
    # on_dropped(job) is called for crash-recovered jobs so the caller
    # refunds quota; stop()-dropped jobs are returned instead.
    make_queue: Callable
    close: Callable[[], None]


def _queue_kwargs(settings: Settings) -> dict:
    return {
        "max_concurrency": settings.max_concurrency,
        "max_size": settings.queue_max_size,
        "max_waiting_per_identity":
            settings.queue_max_waiting_per_identity,
        "low_priority_max_wait_seconds":
            settings.low_priority_max_wait_seconds,
        "queue_max_wait_seconds": settings.queue_max_wait_seconds,
    }


def build_store_backend(
    settings: Settings,
    *,
    redis_client=None,
    postgres_connection=None,
) -> StoreBackend:
    """Build the configured backend. Client/connection injection is
    for contract tests (fakes, no server); production passes neither
    and the real client is created from the environment settings."""
    backend = settings.store_backend
    if backend == "memory":
        quota = DailyQuota(settings.daily_quota_minutes)
        _store = InMemoryJobStore()

        def make_queue(handler, on_dropped=None, store=None):
            return JobQueue(handler=handler, store=store or _store,
                            on_dropped=on_dropped,
                            **_queue_kwargs(settings))

        return StoreBackend(
            "memory", quota, _store,
            InMemoryIdempotencyStore(
                settings.idempotency_retention_seconds),
            make_queue, close=lambda: None)

    if backend == "redis":
        from .redis_store import (
            RedisIdempotencyStore,
            RedisJobQueue,
            RedisJobStore,
            RedisQuota,
        )

        own_client = redis_client is None
        if own_client:
            try:
                import redis
            except ImportError as exc:
                raise RuntimeError(
                    "ISGHAA_STORE_BACKEND=redis needs the optional "
                    "redis package: pip install -r requirements-store.txt"
                ) from exc
            redis_client = redis.Redis.from_url(
                settings.redis_url,
                decode_responses=True,
                socket_connect_timeout=5,
                socket_timeout=10,
                # A timed-out write must surface, not silently
                # retry and risk double-applying.
                retry_on_timeout=False,
                health_check_interval=30,
            )
        try:
            redis_client.ping()
        except Exception as exc:
            # Never echo the URL: it may carry a password.
            raise RuntimeError(
                "ISGHAA_STORE_BACKEND=redis but Redis is unreachable "
                "(check ISGHAA_REDIS_URL and that the server is up)"
            ) from exc
        quota = RedisQuota(redis_client, settings.daily_quota_minutes,
                           prefix=settings.redis_key_prefix)
        _store = RedisJobStore(redis_client,
                               prefix=settings.redis_key_prefix)

        def make_queue(handler, on_dropped=None, store=None):
            return RedisJobQueue(
                redis_client, store or _store, handler=handler,
                prefix=settings.redis_key_prefix,
                on_dropped=on_dropped, **_queue_kwargs(settings))

        def close():
            if own_client:
                redis_client.close()

        return StoreBackend(
            "redis", quota, _store,
            RedisIdempotencyStore(
                redis_client, settings.idempotency_retention_seconds,
                prefix=settings.redis_key_prefix),
            make_queue, close)

    if backend == "postgres":
        from .postgres_store import (
            PostgresIdempotencyStore,
            PostgresJobQueue,
            PostgresJobStore,
            PostgresQuota,
            ensure_schema,
        )

        own_connection = postgres_connection is None
        if own_connection:
            try:
                import psycopg
            except ImportError as exc:
                raise RuntimeError(
                    "ISGHAA_STORE_BACKEND=postgres needs the optional "
                    "psycopg package: pip install -r "
                    "requirements-store.txt"
                ) from exc
            try:
                postgres_connection = psycopg.connect(
                    settings.postgres_dsn,
                    autocommit=True,
                    connect_timeout=5,
                    # Explicit server-side ceilings: one hung
                    # statement/lock wait must not pin the single
                    # shared connection (and its lock) forever.
                    options=(
                        "-c statement_timeout=10000 "
                        "-c lock_timeout=5000 "
                        "-c idle_in_transaction_session_timeout=30000"
                    ),
                )
            except Exception as exc:
                # Never echo the DSN: it may carry a password.
                raise RuntimeError(
                    "ISGHAA_STORE_BACKEND=postgres but Postgres is "
                    "unreachable (check ISGHAA_POSTGRES_DSN and that "
                    "the server is up)"
                ) from exc
        ensure_schema(postgres_connection)
        # One connection shared by all three adapters, serialised by
        # one lock (see app/postgres_store.py limits).
        lock = threading.Lock()
        quota = PostgresQuota(postgres_connection,
                              settings.daily_quota_minutes, lock=lock)
        _store = PostgresJobStore(postgres_connection, lock=lock)

        def make_queue(handler, on_dropped=None, store=None):
            return PostgresJobQueue(
                postgres_connection, store or _store, handler=handler,
                lock=lock,
                on_dropped=on_dropped, **_queue_kwargs(settings))

        def close():
            if own_connection:
                postgres_connection.close()

        return StoreBackend(
            "postgres", quota, _store,
            PostgresIdempotencyStore(
                postgres_connection,
                settings.idempotency_retention_seconds, lock=lock),
            make_queue, close)

    raise ValueError(
        f"Unknown ISGHAA_STORE_BACKEND={backend!r} "
        "(expected 'memory', 'redis' or 'postgres')"
    )
