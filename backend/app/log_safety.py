# SPDX-License-Identifier: AGPL-3.0-or-later
"""Log sanitisation: no audio, transcript text, secrets, or tokens.

Every ``isghaa.*`` logger (and uvicorn's) gets one filter that
rewrites each record *before* any handler formats it:

* the message is rendered once, then redacted and flattened to a
  single line (log-forging via embedded newlines is impossible);
* non-primitive log arguments (bytes, paths, arbitrary objects whose
  ``repr`` could embed audio/transcript/credentials) never reach the
  formatter — bytes become ``<bytes:N>``, other objects
  ``<TypeName>``;
* credential-shaped text is redacted wherever it appears: bearer /
  basic credentials, device tokens, URL userinfo (Redis/Postgres
  DSNs), ``key=value`` secret assignments, JWT-shaped strings, and
  long opaque tokens;
* labelled sensitive payloads (``predicted_phonemes=...``,
  ``transcript: ...``, ``audio_bytes=...``, data URIs) have their
  values dropped;
* job ids in request paths and query strings are redacted, so an
  access log cannot correlate a network address with a specific
  recitation job;
* exception tracebacks keep file/line/function frames (operational
  value) but the exception *message* is replaced by its type only:
  library errors routinely embed DSNs, file paths, ffmpeg output,
  or model text, and none of that belongs in a log line.

This is defence in depth, not a licence to log sensitive values:
call sites still log fixed messages with job ids / counts only.
"""
from __future__ import annotations

import logging
import re
import traceback

_REDACTED = "<redacted>"
_MAX_MESSAGE_CHARS = 4096
_MAX_TRACEBACK_CHARS = 8192

# Order matters: structured credentials first, generic long tokens
# last (so a 32-hex job id in an app log line survives, while longer
# opaque secrets do not).
_PATTERNS: tuple[tuple[re.Pattern[str], str], ...] = (
    # Authorization: Bearer/Basic <value> (also bare "Bearer <value>")
    (re.compile(r"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]+"),
     r"\1 " + _REDACTED),
    # Device tokens: v1.<device_id>.<issued>.<expires>.<signature>
    (re.compile(r"\bv1\.[A-Za-z0-9_-]+\.\d+\.\d+\.[A-Za-z0-9_-]+"),
     _REDACTED),
    # JWT-shaped strings
    (re.compile(r"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"
                r"\.[A-Za-z0-9_-]{8,}\b"), _REDACTED),
    # URL userinfo: scheme://user:password@host (DSNs, redis URLs)
    (re.compile(r"(?i)\b([a-z][a-z0-9+.-]*://)[^/@\s:]*(?::[^/@\s]*)?@"),
     r"\1" + _REDACTED + "@"),
    # Cookie headers: the whole value is credential material,
    # however short (the long-token patterns below would miss a
    # short session id). Attributes after ';' go with it.
    (re.compile(r"(?i)\b(cookie|set-cookie)(\s*:\s*)"
                r"[^\s;]+(?:;\s*[^\s;]+)*"),
     r"\1\2" + _REDACTED),
    # Labelled sensitive payloads: drop the value, keep the label.
    # Covers phoneme/transcript text and any audio representation.
    # The optional quotes around the label cover JSON / dict-repr
    # shapes ({"transcript": "..."}), which a bare label pattern
    # missed because of the quote before the colon.
    (re.compile(
        r"(?i)[\"']?\b(predicted_phonemes|reference_phonemes|phonemes|"
        r"transcript|recitation_text|audio_bytes|audio_data|"
        r"audio_base64|base64_audio)\b[\"']?\s*[:=]\s*"
        r"(?:'[^']*'|\"[^\"]*\"|\S+)"),
     r"\1=" + _REDACTED),
    # data:audio/...;base64,....
    (re.compile(r"(?i)\bdata:[^;\s]+;base64,[A-Za-z0-9+/=]+"),
     "data:" + _REDACTED),
    # key=value / key: value secret assignments (quoted or bare).
    # Optional quotes around the key cover JSON / dict-repr shapes
    # ({"password": "short"}, {'api_key': 'short'}): without them
    # the quote before the colon defeated the pattern and short
    # secrets leaked verbatim (only >=48-char tokens were caught,
    # by the generic patterns below).
    (re.compile(
        r"(?i)[\"']?\b(authorization|x-api-key|api[_-]?key|"
        r"access[_-]?token|refresh[_-]?token|device[_-]?token|"
        r"metrics[_-]?token|idempotency[_-]?key|session[_-]?id|"
        r"token|secret|password|passwd|dsn|"
        r"redis_url|postgres_dsn)\b[\"']?(\s*[:=]\s*)"
        r"(?:'[^']*'|\"[^\"]*\"|[^\s,;}\]]+)"),
     r"\1\2" + _REDACTED),
    # Job ids inside request paths (access logs) + any query string.
    (re.compile(r"(/v1/jobs/)[0-9a-f]{32}\b"), r"\1" + _REDACTED),
    (re.compile(r"(/[^\s?\"']*)\?[^\s\"']*"), r"\1?" + _REDACTED),
    # Long opaque tokens (hex or base64-ish, >= 40 chars). Job ids
    # (32 hex) and counts stay readable; API keys / signatures do not.
    (re.compile(r"\b[0-9a-fA-F]{40,}\b"), _REDACTED),
    (re.compile(r"\b[A-Za-z0-9_-]{48,}\b"), _REDACTED),
)

_CONTROL_RE = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]")


def sanitize_log_text(text: str, *, max_chars: int = _MAX_MESSAGE_CHARS) -> str:
    """Redact credential/sensitive shapes from one log string."""
    for pattern, replacement in _PATTERNS:
        text = pattern.sub(replacement, text)
    if len(text) > max_chars:
        text = text[:max_chars] + "...<truncated>"
    return text


def _safe_arg(value: object) -> object:
    if value is None or isinstance(value, (bool, int, float)):
        return value
    if isinstance(value, str):
        return sanitize_log_text(value)
    if isinstance(value, (bytes, bytearray, memoryview)):
        return f"<bytes:{len(value)}>"
    # Paths, jobs, settings, model outputs, exceptions passed as
    # args: their repr/str is exactly where audio paths, transcript
    # text, or credentials would hide. Type name only.
    return f"<{type(value).__name__}>"


def _safe_args(args: object) -> object:
    if isinstance(args, dict):
        return {key: _safe_arg(value) for key, value in args.items()}
    if isinstance(args, tuple):
        return tuple(_safe_arg(value) for value in args)
    return _safe_arg(args)


def _sanitized_traceback(exc_info) -> str:
    exc_type, _exc, tb = exc_info
    frames = traceback.extract_tb(tb)
    lines = ["Traceback (most recent call last):"]
    for frame in frames:
        lines.append(
            f'  File "{frame.filename}", line {frame.lineno}, '
            f"in {frame.name}"
        )
        if frame.line:
            lines.append("    " + sanitize_log_text(frame.line.strip()))
    type_name = getattr(exc_type, "__name__", "Exception")
    # Message deliberately dropped (see module docstring).
    lines.append(f"{type_name}: <message redacted>")
    return sanitize_log_text(
        "\n".join(lines), max_chars=_MAX_TRACEBACK_CHARS
    )


class LogSafetyFilter(logging.Filter):
    """Rewrite a record in place so no handler can emit raw secrets."""

    def filter(self, record: logging.LogRecord) -> bool:
        if record.name == "uvicorn.access" and isinstance(
            record.args, tuple
        ):
            # uvicorn's AccessFormatter unpacks record.args
            # (client, method, path, http_version, status) to
            # colour the status; flattening msg/args here breaks
            # it into a logging error. Sanitise each arg in place
            # (the path arg carries job ids / query strings) and
            # keep the shape.
            record.args = tuple(
                _safe_arg(value) for value in record.args)
            return True
        try:
            record.args = _safe_args(record.args)
            message = record.getMessage()
        except Exception:
            # A broken format string must not crash logging, and the
            # raw msg/args must not fall through to the handler.
            message = "<unformattable log record redacted>"
        message = sanitize_log_text(message)
        # One physical line per record: embedded CR/LF in any value
        # is escaped, never a forged second log line.
        message = (
            _CONTROL_RE.sub("", message)
            .replace("\r", "\\r")
            .replace("\n", "\\n")
        )
        record.msg = message
        record.args = ()
        if record.exc_info and record.exc_info[0] is not None:
            record.exc_text = _sanitized_traceback(record.exc_info)
            record.exc_info = None
        elif record.exc_text:
            record.exc_text = sanitize_log_text(
                record.exc_text, max_chars=_MAX_TRACEBACK_CHARS
            )
        if getattr(record, "stack_info", None):
            record.stack_info = sanitize_log_text(
                record.stack_info, max_chars=_MAX_TRACEBACK_CHARS
            )
        return True


# Logger filters do not inherit to children in stdlib logging, so
# every logger this codebase (or uvicorn) emits through is named.
_LOGGER_NAMES = (
    "isghaa",
    "isghaa.api",
    "isghaa.jobs",
    "isghaa.muaalem",
    "isghaa.redis_store",
    "isghaa.postgres_store",
    "isghaa.store_backends",
    "isghaa.device_revocation",
    "uvicorn",
    "uvicorn.access",
    "uvicorn.error",
)

_installed = False


def install_log_safety() -> None:
    """Attach the filter to every known logger (idempotent)."""
    global _installed
    if _installed:
        return
    _installed = True
    safety = LogSafetyFilter()
    for name in _LOGGER_NAMES:
        logger = logging.getLogger(name)
        if not any(isinstance(f, LogSafetyFilter) for f in logger.filters):
            logger.addFilter(safety)
