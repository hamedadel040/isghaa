# SPDX-License-Identifier: AGPL-3.0-or-later
"""Local monitoring dashboard + access control for metrics.

Privacy contract: everything here is aggregate-only. The payload is
built exclusively from ``MetricsRegistry.snapshot()`` (fixed-vocabulary
counters), readiness state, and queue depth — no identities, device
ids, job ids, file names, audio, transcripts, paths, or secrets can
reach it, because none of those ever enter the registry.

Access contract (shared by ``GET /metrics``, ``GET /admin/monitor``
and ``GET /admin/monitor.json``):

* ``ISGHAA_METRICS_TOKEN`` set  -> that token is required, as
  ``Authorization: Bearer <token>``, ``X-Metrics-Token: <token>``, or
  HTTP Basic with the token as password (so a browser can open the
  dashboard with its native prompt; Prometheus supports both bearer
  and basic auth for scraping).
* No token configured -> loopback peers only. The dashboard is a
  *local* tool by default; exposing it needs an explicit token.
  The peer address comes from the ASGI scope (the TCP peer, or the
  resolved client IP behind an explicitly trusted proxy) — never
  from a client-supplied header, so it cannot be spoofed directly.
  Operators fronting the app with a same-host reverse proxy must
  either set the token, configure ``ISGHAA_TRUSTED_PROXY_IPS`` (so
  the real client IP is resolved), or not forward ``/admin`` and
  ``/metrics`` at the proxy. Behind a trusted proxy the gate
  fails closed when no valid forwarding chain resolves the real
  client (absent/malformed/oversized header): the proxy peer
  itself is loopback and must never stand in for the client.
"""
from __future__ import annotations

import base64
import binascii
import ipaddress
import secrets


def is_loopback_peer(peer: str | None) -> bool:
    if not peer:
        return False
    if peer == "testclient":
        # Starlette's in-process TestClient transport label. A real
        # server (uvicorn) always puts the TCP peer IP in the scope,
        # so this value cannot arrive over the network.
        return True
    try:
        address = ipaddress.ip_address(peer)
    except ValueError:
        return False
    # A dual-stack stack may report an IPv4 loopback peer in
    # IPv4-mapped form (::ffff:127.0.0.1), whose is_loopback is
    # False; it is the same local peer. (main.py's client_ip
    # already normalises this, but the gate must not depend on
    # every caller remembering to.)
    if isinstance(address, ipaddress.IPv6Address) \
            and address.ipv4_mapped is not None:
        address = address.ipv4_mapped
    return address.is_loopback


def _presented_token(authorization: str | None,
                     x_metrics_token: str | None) -> str | None:
    if x_metrics_token:
        return x_metrics_token.strip() or None
    if not authorization:
        return None
    scheme, _, rest = authorization.partition(" ")
    scheme = scheme.lower()
    rest = rest.strip()
    if scheme == "bearer" and rest:
        return rest
    if scheme == "basic" and rest:
        try:
            decoded = base64.b64decode(rest, validate=True).decode(
                "utf-8", "replace")
        except (binascii.Error, ValueError):
            return None
        # Username is ignored; the token is the password. Split on
        # the first colon only so tokens may contain colons.
        _, sep, password = decoded.partition(":")
        return password if sep and password else None
    return None


def metrics_access_allowed(
    *,
    configured_token: str | None,
    authorization: str | None,
    x_metrics_token: str | None,
    peer: str | None,
) -> bool:
    if configured_token:
        presented = _presented_token(authorization, x_metrics_token)
        return presented is not None and secrets.compare_digest(
            presented.encode(), configured_token.encode())
    return is_loopback_peer(peer)


def build_monitor_payload(
    *,
    snapshot: dict,
    readiness: dict,
    queue_depth: int | None,
    running_jobs: int | None,
    store_ok: bool,
    store_backend: str,
    model_backend: str,
    is_fake_model: bool,
    max_concurrency: int,
    queue_max_size: int,
    daily_quota_minutes: float,
    alerts: dict | None = None,
) -> dict:
    """Aggregate JSON for the dashboard (and any local tooling)."""
    jobs = snapshot["jobs"]
    finished = sum(jobs.values())
    duration = snapshot["analysis_duration_seconds"]
    return {
        "status": "ok" if store_ok else "store_unavailable",
        "uptime_seconds": snapshot["uptime_seconds"],
        "model": {
            "backend": model_backend,
            "is_fake": is_fake_model,
            "ready": readiness["model_ready"],
            "warmup_state": readiness["warmup_state"],
            "warmup_duration_seconds":
                readiness["warmup_duration_seconds"],
            "warmups": snapshot["warmups"],
        },
        "store": {"backend": store_backend, "ok": store_ok},
        "queue": {
            "depth": queue_depth,
            "running": running_jobs,
            "max_concurrency": max_concurrency,
            "max_size": queue_max_size,
        },
        "requests": snapshot["requests"],
        "jobs": {
            **jobs,
            "finished": finished,
            "success_rate": (
                round(jobs.get("succeeded", 0) / finished, 4)
                if finished else None
            ),
        },
        "errors": snapshot["errors"],
        "http_requests": snapshot["http_requests"],
        "quota": {
            **snapshot["quota"],
            "daily_limit_minutes": daily_quota_minutes,
        },
        # Local alert state (app/alerts.py): fixed codes + numbers
        # only, evaluated on this poll over a rolling window.
        # None only for callers that do not evaluate alerts.
        "alerts": alerts,
        "analysis_duration_seconds": {
            "count": duration["count"],
            "mean": (round(duration["mean"], 3)
                     if duration["mean"] is not None else None),
            "max": round(duration["max"], 3),
            "sum": round(duration["sum"], 3),
        },
    }


# Self-contained page: no external assets, no CDN, no fonts. All
# dynamic values are inserted with textContent (never innerHTML),
# and the payload is aggregate numbers only, so there is no markup
# injection surface even if a future field carried a string.
MONITOR_HTML = """<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>إصغاء — لوحة مراقبة محلية</title>
<style>
 body{font-family:system-ui,sans-serif;margin:1.5rem;background:#0f1419;color:#e6edf3}
 h1{font-size:1.3rem} .sub{color:#8b98a5;font-size:.9rem}
 .grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:.8rem;margin:1rem 0}
 .card{background:#1a222c;border:1px solid #2d3a47;border-radius:.6rem;padding:.9rem}
 .card .k{color:#8b98a5;font-size:.85rem}.card .v{font-size:1.6rem;font-weight:700}
 table{border-collapse:collapse;width:100%;margin:.5rem 0 1.2rem}
 td,th{border-bottom:1px solid #2d3a47;padding:.35rem .6rem;text-align:right}
 .bad{color:#f47067}.good{color:#57ab5a} button{cursor:pointer}
</style>
</head>
<body>
<h1>إصغاء — لوحة مراقبة محلية</h1>
<p class="sub">مقاييس مجمّعة فقط: لا بيانات مستخدمين ولا صوت ولا معرّفات.
تحديث تلقائي كل ٥ ثوانٍ. <span id="updated"></span>
<button id="refresh" type="button">تحديث الآن</button></p>
<div class="grid" id="cards"></div>
<h2>التنبيهات المحلية</h2><table id="alerts"></table>
<h2>الأخطاء حسب النوع</h2><table id="errors"></table>
<h2>طلبات HTTP حسب المسار</h2><table id="http"></table>
<script>
"use strict";
const fmt = v => v === null || v === undefined ? "—" :
  (typeof v === "number" ? v.toLocaleString("ar-EG") : String(v));
function el(tag, text, cls){ const e=document.createElement(tag);
  e.textContent=text; if(cls) e.className=cls; return e; }
function card(parent, label, value, cls){ const c=el("div","","card");
  c.append(el("div",label,"k"), el("div",fmt(value),"v "+(cls||"")));
  parent.append(c); }
function table(id, rows){ const t=document.getElementById(id);
  t.replaceChildren(...rows.map(r=>{ const tr=document.createElement("tr");
    r.forEach(c=>tr.append(el("td",fmt(c)))); return tr; })); }
async function load(){
  try{
    const r = await fetch("monitor.json", {credentials:"same-origin"});
    if(!r.ok) throw new Error(r.status);
    const d = await r.json();
    const cards = document.getElementById("cards");
    cards.replaceChildren();
    card(cards,"النموذج جاهز", d.model.ready ? "نعم" : "لا",
         d.model.ready ? "good" : "bad");
    card(cards,"حالة التسخين", d.model.warmup_state);
    card(cards,"عمق الطابور", d.queue.depth);
    card(cards,"تحليلات جارية", d.queue.running);
    card(cards,"طلبات مقبولة", d.requests.accepted);
    card(cards,"طابور ممتلئ", d.requests.queue_full);
    card(cards,"مهام ناجحة", d.jobs.succeeded, "good");
    card(cards,"مهام فاشلة", d.jobs.failed, d.jobs.failed ? "bad" : "");
    card(cards,"مهلة منتهية", d.jobs.timeout);
    card(cards,"نسبة النجاح", d.jobs.success_rate === null ? null :
         Math.round(d.jobs.success_rate*100) + "٪");
    card(cards,"متوسط زمن التحليل (ث)", d.analysis_duration_seconds.mean);
    card(cards,"أقصى زمن تحليل (ث)", d.analysis_duration_seconds.max);
    card(cards,"حجوزات الحصة", (d.quota.reservations.within_quota||0) +
         (d.quota.reservations.over_quota||0));
    card(cards,"فوق الحصة (أولوية أقل)", d.quota.reservations.over_quota);
    card(cards,"دقائق محجوزة صافية", d.quota.net_reserved_minutes);
    card(cards,"دقائق مستردة", d.quota.refunded_minutes);
    card(cards,"زمن التشغيل (ث)", Math.round(d.uptime_seconds));
    const alerts = d.alerts || {overall:"—", active:[]};
    card(cards,"حالة التنبيهات", alerts.overall,
         alerts.overall === "critical" || alerts.overall === "warning"
           ? "bad" : alerts.overall === "ok" ? "good" : "");
    card(cards,"الموديل وهمي؟", d.model.is_fake ? "نعم — ليست سعة إنتاج" : "لا",
         d.model.is_fake ? "bad" : "good");
    table("alerts", (alerts.checks || []).map(c =>
      [c.code, c.status, c.value, c.threshold]));
    table("errors", Object.entries(d.errors).filter(([,n])=>n>0)
      .sort((a,b)=>b[1]-a[1]));
    table("http", d.http_requests.map(h =>
      [h.route, h.method, h.status_class, h.count]));
    document.getElementById("updated").textContent =
      "آخر تحديث: " + new Date().toLocaleTimeString("ar-EG");
  }catch(e){
    document.getElementById("updated").textContent =
      "تعذّر جلب البيانات (" + e.message + ")";
  }
}
document.getElementById("refresh").addEventListener("click", load);
load(); setInterval(load, 5000);
</script>
</body>
</html>
"""

MONITOR_CSP = (
    "default-src 'none'; script-src 'unsafe-inline'; "
    "style-src 'unsafe-inline'; connect-src 'self'; "
    "base-uri 'none'; frame-ancestors 'none'; form-action 'none'"
)
