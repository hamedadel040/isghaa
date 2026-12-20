# SPDX-License-Identifier: AGPL-3.0-or-later
"""Rebuild a :class:`~app.jobs.Job` from its durable record.

``Job.to_record()`` is the only shape a Redis/Postgres store ever
holds; it deliberately contains no audio path or bytes. A job read
back from a durable store is therefore a *record view* (status,
result, ownership) — it can never be executed, because the audio
lives in a temp file local to the instance that accepted the upload
and is deleted after analysis. Executable jobs are the live objects
in the submitting instance's queue registry.

Corrupt/legacy handling (layer 5): a record that does not validate
raises :class:`ValueError` and stores treat it as "not found" rather
than crashing the request with a 500. Old records missing additive
fields (``position``, coverage counts, ``quota_day``...) migrate
with safe defaults; unknown extra fields are ignored so a newer
writer does not break an older reader. List/string sizes are bounded
so a crafted record cannot exhaust memory on read.
"""
from __future__ import annotations

import math
from datetime import datetime, timezone
from pathlib import Path

from .jobs import Job
from .quran import normalize_riwaya, validate_range
from .model_port import (
    AnalysisRequest,
    AnalysisResult,
    RecitationError,
    WordPosition,
    clean_tajweed_codes,
)

# Sentinel for record views: never a real file, never unlinked by the
# store/queue recovery paths (they only touch live local jobs).
NO_AUDIO_PATH = Path("/nonexistent/isghaa-record-view-no-audio")

_MAX_ERRORS = 10000
_MAX_WARNINGS = 100
_MAX_STRING = 10000
_STATUSES = {"queued", "running", "succeeded", "failed"}
_PRIORITIES = {"normal", "low"}


def _fail(field: str) -> ValueError:
    # Field name only: record contents (identity, messages) never
    # leak into logs via exception text.
    return ValueError(f"corrupt job record: {field}")


def _bounded_str(value: object, field: str, *, allow_empty: bool = False) -> str:
    if (
        not isinstance(value, str)
        or len(value) > _MAX_STRING
        or (not allow_empty and not value)
    ):
        raise _fail(field)
    return value


def _bounded_int(value: object, field: str, lo: int, hi: int) -> int:
    if isinstance(value, bool) or not isinstance(value, int):
        raise _fail(field)
    if value < lo or value > hi:
        raise _fail(field)
    return value


def _strict_bool(value: object, field: str) -> bool:
    # bool("false") is True: a corrupt string must not silently
    # flip is_fake/over_quota/audio_deleted semantics.
    if not isinstance(value, bool):
        raise _fail(field)
    return value


def _optional_count(value: object, field: str) -> int | None:
    if value is None:
        return None
    return _bounded_int(value, field, 0, 10_000_000)


def _parse_dt(raw: object, field: str) -> datetime | None:
    if raw is None:
        return None
    if not isinstance(raw, str) or len(raw) > 64:
        raise _fail(field)
    try:
        parsed = datetime.fromisoformat(raw)
    except ValueError:
        raise _fail(field) from None
    # Legacy/corrupt naive timestamps: assume UTC (the only zone
    # the writer ever used) instead of crashing later comparisons
    # against aware now() with a TypeError.
    return parsed if parsed.tzinfo is not None else parsed.replace(
        tzinfo=timezone.utc
    )


def _error_from_record(raw: object) -> RecitationError:
    """Rebuild one error; old records have no ``position`` key and
    new ones store it as a plain dict (contract v2). Unknown extra
    fields from a newer writer are ignored."""
    if not isinstance(raw, dict):
        raise _fail("result.errors[]")
    position_raw = raw.get("position")
    position = None
    if isinstance(position_raw, dict):
        try:
            position = WordPosition(
                surah=_bounded_int(position_raw.get("surah"), "position.surah", 1, 114),
                ayah=_bounded_int(position_raw.get("ayah"), "position.ayah", 1, 286),
                word_index=(
                    None
                    if position_raw.get("word_index") is None
                    else _bounded_int(
                        position_raw.get("word_index"), "position.word_index", 0, 100000
                    )
                ),
                word_index_in_range=(
                    None
                    if position_raw.get("word_index_in_range") is None
                    else _bounded_int(
                        position_raw.get("word_index_in_range"),
                        "position.word_index_in_range",
                        0,
                        1000000,
                    )
                ),
            )
        except ValueError:
            position = None
    confidence = raw.get("alignment_confidence")
    if confidence is not None and (
        isinstance(confidence, bool)
        or not isinstance(confidence, (int, float))
        or not math.isfinite(confidence)
        or confidence < 0
        or confidence > 1
    ):
        confidence = None
    word_index = raw.get("word_index")
    return RecitationError(
        ayah=_bounded_int(raw.get("ayah"), "error.ayah", 1, 286),
        type=_bounded_str(raw.get("type"), "error.type"),
        severity=_bounded_str(raw.get("severity"), "error.severity"),
        message_ar=_bounded_str(raw.get("message_ar"), "error.message_ar", allow_empty=True),
        message_en=_bounded_str(raw.get("message_en"), "error.message_en", allow_empty=True),
        word_index=(
            None
            if word_index is None
            else _bounded_int(word_index, "error.word_index", 0, 100000)
        ),
        is_fake=_strict_bool(raw.get("is_fake", False), "error.is_fake"),
        position=position,
        alignment_confidence=confidence,
        alignment_uncertain=_strict_bool(
            raw.get("alignment_uncertain", False), "error.alignment_uncertain"
        ),
        alignment_method=(
            raw.get("alignment_method")
            if isinstance(raw.get("alignment_method"), str)
            and len(raw["alignment_method"]) <= 128
            else None
        ),
        # Additive: old records lack it (empty), corrupt entries drop.
        tajweed_codes=clean_tajweed_codes(raw.get("tajweed_codes")),
    )


def record_to_job(record: object) -> Job:
    """Inverse of ``Job.to_record()`` (audio path is a sentinel).

    Raises :class:`ValueError` on any corrupt field; callers in the
    durable stores convert that to "not found".
    """
    if not isinstance(record, dict):
        raise _fail("record")
    request = record.get("request")
    if not isinstance(request, dict):
        raise _fail("request")
    duration = request.get("duration_seconds")
    if (
        isinstance(duration, bool)
        or not isinstance(duration, (int, float))
        or not math.isfinite(duration)
        or duration < 0
        or duration > 86400
    ):
        raise _fail("request.duration_seconds")
    status = record.get("status")
    if status not in _STATUSES:
        raise _fail("status")
    priority = record.get("priority", "normal")
    if priority not in _PRIORITIES:
        raise _fail("priority")
    created_at = _parse_dt(record.get("created_at"), "created_at")
    if created_at is None:
        raise _fail("created_at")

    result_raw = record.get("result")
    result = None
    if result_raw is not None:
        if not isinstance(result_raw, dict):
            raise _fail("result")
        warnings_raw = result_raw.get("warnings", [])
        errors_raw = result_raw.get("errors", [])
        if not isinstance(warnings_raw, list) or len(warnings_raw) > _MAX_WARNINGS:
            raise _fail("result.warnings")
        if not isinstance(errors_raw, list) or len(errors_raw) > _MAX_ERRORS:
            raise _fail("result.errors")
        result = AnalysisResult(
            model_name=_bounded_str(result_raw.get("model_name"), "result.model_name"),
            is_fake=_strict_bool(result_raw.get("is_fake", False), "result.is_fake"),
            warnings=[
                _bounded_str(w, "result.warnings[]", allow_empty=True)
                for w in warnings_raw
            ],
            errors=[_error_from_record(error) for error in errors_raw],
            # Coverage counts (contract v3, additive): old records
            # lack them and migrate as None (unknown, never invented).
            reference_word_count=_optional_count(
                result_raw.get("reference_word_count"), "result.reference_word_count"
            ),
            reference_phoneme_count=_optional_count(
                result_raw.get("reference_phoneme_count"),
                "result.reference_phoneme_count",
            ),
            predicted_phoneme_count=_optional_count(
                result_raw.get("predicted_phoneme_count"),
                "result.predicted_phoneme_count",
            ),
        )

    error = record.get("error")
    quota_day = record.get("quota_day")
    surah = _bounded_int(request.get("surah"), "request.surah", 1, 114)
    ayah_start = _bounded_int(request.get("ayah_start"), "request.ayah_start", 1, 286)
    ayah_end = _bounded_int(request.get("ayah_end"), "request.ayah_end", 1, 286)
    if validate_range(surah, ayah_start, ayah_end) is not None:
        raise _fail("request.ayah_range")
    riwaya = _bounded_str(request.get("riwaya"), "request.riwaya")
    if normalize_riwaya(riwaya) is None:
        # AI jobs are Hafs-only; any other stored riwaya is corrupt
        # or from an incompatible writer, never replayed as-is.
        raise _fail("request.riwaya")
    return Job(
        request=AnalysisRequest(
            surah=surah,
            ayah_start=ayah_start,
            ayah_end=ayah_end,
            riwaya="hafs",
            duration_seconds=float(duration),
        ),
        audio_path=NO_AUDIO_PATH,
        identity=_bounded_str(record.get("identity"), "identity"),
        priority=priority,
        over_quota=_strict_bool(record.get("over_quota", False), "over_quota"),
        id=_bounded_str(record.get("id"), "id"),
        status=status,
        created_at=created_at,
        started_at=_parse_dt(record.get("started_at"), "started_at"),
        finished_at=_parse_dt(record.get("finished_at"), "finished_at"),
        result=result,
        error=(
            _bounded_str(error, "error", allow_empty=True)
            if error is not None
            else None
        ),
        audio_deleted=_strict_bool(
            record.get("audio_deleted", False), "audio_deleted"
        ),
        quota_day=(
            quota_day
            if isinstance(quota_day, str) and len(quota_day) <= 32
            else None
        ),
    )
