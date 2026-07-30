#!/usr/bin/env python
# AI-Author: Codex (OpenAI model not exposed by runtime)

import json
import os
import random
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SERVICE_NAME = os.getenv("SERVICE_NAME", "coo-observe-api")
DOWNSTREAM_URL = os.getenv("DOWNSTREAM_URL", "")
OTLP_ENDPOINT = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "http://coo-observe-collector:4318").rstrip("/")
PORT = int(os.getenv("PORT", "8080"))

LOCK = threading.Lock()
REQUESTS = {}
DURATION_COUNT = {}
DURATION_SUM = {}
BUCKETS = (0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0)
DURATION_BUCKETS = {}


def now_ns():
    return time.time_ns()


def new_id(length):
    return os.urandom(length)


def hex_id(value):
    return value.hex()


def attr(key, value):
    if isinstance(value, bool):
        wrapped = {"boolValue": value}
    elif isinstance(value, int):
        wrapped = {"intValue": str(value)}
    elif isinstance(value, float):
        wrapped = {"doubleValue": value}
    else:
        wrapped = {"stringValue": str(value)}
    return {"key": key, "value": wrapped}


def post_otlp(path, payload):
    data = json.dumps(payload, separators=(",", ":")).encode("utf-8")
    request = urllib.request.Request(
        OTLP_ENDPOINT + path,
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=2) as response:
            response.read()
    except Exception as exc:
        print(json.dumps({
            "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "level": "WARN",
            "service": SERVICE_NAME,
            "event": "otlp_export_failed",
            "path": path,
            "error_type": type(exc).__name__,
        }, separators=(",", ":")), flush=True)


def emit_otlp_trace(trace_id, span_id, parent_span_id, route, method, status, start_ns, end_ns):
    span = {
        "traceId": hex_id(trace_id),
        "spanId": hex_id(span_id),
        "name": f"{method} {route}",
        "kind": 2,
        "startTimeUnixNano": str(start_ns),
        "endTimeUnixNano": str(end_ns),
        "attributes": [
            attr("service.name", SERVICE_NAME),
            attr("http.request.method", method),
            attr("http.route", route),
            attr("http.response.status_code", status),
        ],
        "status": {"code": 2 if status >= 500 else 1},
    }
    if parent_span_id:
        span["parentSpanId"] = hex_id(parent_span_id)
    payload = {
        "resourceSpans": [{
            "resource": {"attributes": [attr("service.name", SERVICE_NAME), attr("deployment.environment", "coo-observe-lab")]},
            "scopeSpans": [{"scope": {"name": "coo-observe-manual", "version": "1.0"}, "spans": [span]}],
        }]
    }
    post_otlp("/v1/traces", payload)


def emit_otlp_log(trace_id, span_id, route, status, duration_ms, level):
    message = {
        "event": "http_request",
        "service": SERVICE_NAME,
        "route": route,
        "status": status,
        "duration_ms": round(duration_ms, 3),
        "trace_id": hex_id(trace_id),
        "span_id": hex_id(span_id),
    }
    payload = {
        "resourceLogs": [{
            "resource": {"attributes": [attr("service.name", SERVICE_NAME), attr("k8s.namespace.name", "coo-observe-lab")]},
            "scopeLogs": [{"scope": {"name": "coo-observe-manual", "version": "1.0"}, "logRecords": [{
                "timeUnixNano": str(now_ns()),
                "severityText": level,
                "severityNumber": 17 if level == "ERROR" else 9,
                "traceId": hex_id(trace_id),
                "spanId": hex_id(span_id),
                "body": {"stringValue": json.dumps(message, separators=(",", ":"))},
                "attributes": [attr("http.route", route), attr("http.response.status_code", status)],
            }]}],
        }]
    }
    post_otlp("/v1/logs", payload)


def record_metrics(route, status, duration):
    status_class = f"{status // 100}xx"
    key = (SERVICE_NAME, route, status_class)
    duration_key = (SERVICE_NAME, route)
    with LOCK:
        REQUESTS[key] = REQUESTS.get(key, 0) + 1
        DURATION_COUNT[duration_key] = DURATION_COUNT.get(duration_key, 0) + 1
        DURATION_SUM[duration_key] = DURATION_SUM.get(duration_key, 0.0) + duration
        bucket_counts = DURATION_BUCKETS.setdefault(duration_key, {bucket: 0 for bucket in BUCKETS})
        for bucket in BUCKETS:
            if duration <= bucket:
                bucket_counts[bucket] += 1


def prometheus_metrics():
    lines = [
        "# HELP coo_observe_http_requests_total Total HTTP requests with bounded labels.",
        "# TYPE coo_observe_http_requests_total counter",
    ]
    with LOCK:
        for (service, route, status_class), value in sorted(REQUESTS.items()):
            lines.append(f'coo_observe_http_requests_total{{service="{service}",route="{route}",status_class="{status_class}"}} {value}')
        lines.extend([
            "# HELP coo_observe_http_request_duration_seconds HTTP request duration.",
            "# TYPE coo_observe_http_request_duration_seconds histogram",
        ])
        for (service, route), count in sorted(DURATION_COUNT.items()):
            bucket_counts = DURATION_BUCKETS[(service, route)]
            for bucket in BUCKETS:
                lines.append(f'coo_observe_http_request_duration_seconds_bucket{{service="{service}",route="{route}",le="{bucket}"}} {bucket_counts[bucket]}')
            lines.append(f'coo_observe_http_request_duration_seconds_bucket{{service="{service}",route="{route}",le="+Inf"}} {count}')
            lines.append(f'coo_observe_http_request_duration_seconds_sum{{service="{service}",route="{route}"}} {DURATION_SUM[(service, route)]:.6f}')
            lines.append(f'coo_observe_http_request_duration_seconds_count{{service="{service}",route="{route}"}} {count}')
    lines.append('coo_observe_build_info{version="1.0",environment="lab"} 1')
    return "\n".join(lines) + "\n"


def parse_traceparent(value):
    try:
        _, trace_hex, parent_hex, flags = value.split("-")
        if len(trace_hex) == 32 and len(parent_hex) == 16:
            return bytes.fromhex(trace_hex), bytes.fromhex(parent_hex), flags
    except (AttributeError, TypeError, ValueError):
        pass
    return new_id(16), None, "01"


class Handler(BaseHTTPRequestHandler):
    server_version = "coo-observe/1.0"

    def log_message(self, *_args):
        return

    def send_json(self, status, payload):
        encoded = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)

    def do_GET(self):
        route = self.path.split("?", 1)[0]
        if route == "/metrics":
            encoded = prometheus_metrics().encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; version=0.0.4")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)
            return
        if route in ("/healthz", "/readyz"):
            self.send_json(200, {"status": "ok", "service": SERVICE_NAME})
            return

        trace_id, parent_span_id, flags = parse_traceparent(self.headers.get("traceparent"))
        span_id = new_id(8)
        start_ns = now_ns()
        status = 200
        level = "INFO"
        payload = {"service": SERVICE_NAME, "route": route, "trace_id": hex_id(trace_id)}

        if route == "/api/slow":
            time.sleep(1.2)
            payload["scenario"] = "slow"
        elif route == "/api/error":
            status = 500
            level = "ERROR"
            payload.update({"scenario": "error", "error": "intentional observability lab failure"})
        elif route == "/api/fanout" and DOWNSTREAM_URL:
            child_headers = {"traceparent": f"00-{hex_id(trace_id)}-{hex_id(span_id)}-{flags}"}
            try:
                request = urllib.request.Request(DOWNSTREAM_URL + "/api/ok", headers=child_headers)
                with urllib.request.urlopen(request, timeout=3) as response:
                    payload["downstream_status"] = response.status
            except urllib.error.URLError as exc:
                status = 502
                level = "ERROR"
                payload["downstream_error"] = type(exc).__name__
        elif route == "/api/ok":
            payload["scenario"] = "success"
        else:
            status = 404
            level = "WARN"
            payload["error"] = "not found"

        end_ns = now_ns()
        duration = (end_ns - start_ns) / 1_000_000_000
        duration_ms = duration * 1000
        record_metrics(route, status, duration)
        log_record = {
            "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "level": level,
            "service": SERVICE_NAME,
            "event": "http_request",
            "method": "GET",
            "route": route,
            "status": status,
            "duration_ms": round(duration_ms, 3),
            "trace_id": hex_id(trace_id),
            "span_id": hex_id(span_id),
        }
        print(json.dumps(log_record, separators=(",", ":")), flush=True)
        threading.Thread(target=emit_otlp_trace, args=(trace_id, span_id, parent_span_id, route, "GET", status, start_ns, end_ns), daemon=True).start()
        threading.Thread(target=emit_otlp_log, args=(trace_id, span_id, route, status, duration_ms, level), daemon=True).start()
        self.send_json(status, payload)


def run_generator():
    target = os.getenv("TARGET_URL", "http://coo-observe-api:8080")
    counter = 0
    while True:
        counter += 1
        paths = ["/api/ok", "/api/fanout"]
        if counter % 5 == 0:
            paths.append("/api/slow")
        if counter % 10 == 0:
            paths.append("/api/error")
        for path in paths:
            try:
                urllib.request.urlopen(target + path, timeout=4).read()
            except Exception:
                pass
        time.sleep(5)


if __name__ == "__main__":
    if os.getenv("MODE") == "generator":
        run_generator()
    else:
        ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
