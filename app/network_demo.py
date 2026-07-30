#!/usr/bin/env python
# AI-Author: Codex (OpenAI model not exposed by runtime)

import json
import os
import socket
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


ROLE = os.getenv("ROLE", "backend")
SERVICE_NAME = os.getenv("SERVICE_NAME", f"coo-network-{ROLE}")
NEXT_URL = os.getenv("NEXT_URL", "").rstrip("/")
PORT = int(os.getenv("PORT", "8080"))
NAMESPACE = "coo-observe-lab"


def event(scenario, target, outcome, **details):
    record = {
        "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "service": SERVICE_NAME,
        "scenario": scenario,
        "target": target,
        "outcome": outcome,
    }
    record.update(details)
    print(json.dumps(record, separators=(",", ":")), flush=True)


def request_url(scenario, url, timeout=2):
    started = time.monotonic()
    try:
        request = urllib.request.Request(url, headers={"User-Agent": "coo-netobserv-demo/1.0"})
        with urllib.request.urlopen(request, timeout=timeout) as response:
            response.read(131072)
            event(scenario, url, "success", status=response.status, duration_ms=round((time.monotonic() - started) * 1000, 2))
            return response.status
    except Exception as exc:
        event(scenario, url, "expected-failure", error_type=type(exc).__name__, duration_ms=round((time.monotonic() - started) * 1000, 2))
        return 0


def resolve_name(name, expected=True):
    started = time.monotonic()
    try:
        addresses = sorted({item[4][0] for item in socket.getaddrinfo(name, None)})
        event("dns-success" if expected else "dns-unexpected-success", name, "success", addresses=addresses, duration_ms=round((time.monotonic() - started) * 1000, 2))
    except socket.gaierror as exc:
        event("dns-nxdomain" if not expected else "dns-failure", name, "expected-failure" if not expected else "failure", error_type=type(exc).__name__, duration_ms=round((time.monotonic() - started) * 1000, 2))


class Handler(BaseHTTPRequestHandler):
    server_version = "coo-network-demo/1.0"

    def log_message(self, *_args):
        return

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path in ("/healthz", "/readyz"):
            body = json.dumps({"status": "ok", "service": SERVICE_NAME}).encode()
        elif path == "/bulk":
            body = (SERVICE_NAME + ":" + "x" * 65536).encode()
        elif ROLE == "frontend" and path == "/checkout":
            downstream_status = request_url("service-fanout", NEXT_URL + "/bulk") if NEXT_URL else 0
            body = json.dumps({"service": SERVICE_NAME, "downstream_status": downstream_status}).encode()
        else:
            body = json.dumps({"service": SERVICE_NAME, "path": path}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def run_generator():
    frontend = os.getenv("FRONTEND_URL", "http://coo-network-frontend:8080").rstrip("/")
    denied = os.getenv("DENIED_URL", "http://coo-network-denied:8080").rstrip("/")
    udn = os.getenv("UDN_URL", "http://192.0.2.10:8080").rstrip("/")
    external = os.getenv("EXTERNAL_URL", "https://www.redhat.com/")
    round_number = 0
    while True:
        round_number += 1
        resolve_name(f"coo-network-backend.{NAMESPACE}.svc.cluster.local")
        resolve_name(f"missing-netobserv-demo.{NAMESPACE}.svc.cluster.local", expected=False)
        request_url("service-chain", frontend + "/checkout", timeout=3)
        request_url("network-policy-drop", denied + "/blocked", timeout=0.8)
        request_url("udn-secondary-network", udn + "/bulk", timeout=2)
        if round_number % 5 == 0:
            request_url("external-tls-egress", external, timeout=5)
        time.sleep(3)


if __name__ == "__main__":
    if ROLE == "generator":
        run_generator()
    else:
        ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
