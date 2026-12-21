"""Redacted Shopee endpoint inventory for an explicitly owned test device.

This addon intentionally does not persist headers, cookies, query values or
request/response bodies. It records only endpoint shape and bounded telemetry.
"""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path
from urllib.parse import urlsplit

from mitmproxy import http


DEFAULT_OUTPUT = Path(".zig-cache/shopee-proxy")
NUMERIC_SEGMENT = re.compile(r"^\d{2,}$")
LONG_TOKEN_SEGMENT = re.compile(r"^[A-Za-z0-9_-]{24,}$")


def is_shopee_host(host: str) -> bool:
    host = host.lower().rstrip(".")
    return host == "shopee.vn" or host.endswith(".shopee.vn")


def path_template(path: str) -> str:
    parts = []
    for segment in path.split("/"):
        if NUMERIC_SEGMENT.fullmatch(segment):
            parts.append(":id")
        elif LONG_TOKEN_SEGMENT.fullmatch(segment):
            parts.append(":opaque")
        else:
            parts.append(segment)
    return "/".join(parts) or "/"


def content_type(headers: http.Headers) -> str | None:
    value = headers.get("content-type")
    return value.split(";", 1)[0].strip().lower() if value else None


class ShopeeCapture:
    def __init__(self) -> None:
        configured = os.environ.get("KOKOW_SHOPEE_CAPTURE_DIR", "")
        self.output = Path(configured) if configured else DEFAULT_OUTPUT
        self.output.mkdir(parents=True, exist_ok=True)
        self.events = self.output / "requests.ndjson"
        self.summary = self.output / "endpoints.json"
        self.inventory: dict[tuple[str, str, str, tuple[str, ...]], dict[str, object]] = {}

    def request(self, flow: http.HTTPFlow) -> None:
        if is_shopee_host(flow.request.host):
            flow.metadata["kokow_started"] = time.perf_counter()

    def response(self, flow: http.HTTPFlow) -> None:
        if not is_shopee_host(flow.request.host):
            return

        request = flow.request
        response = flow.response
        parsed = urlsplit(request.path)
        query_keys = tuple(sorted(set(key for key, _ in request.query.items(multi=True))))
        key = (request.method, request.host.lower(), path_template(parsed.path), query_keys)
        started = flow.metadata.get("kokow_started")
        duration_ms = None
        if isinstance(started, float):
            duration_ms = round((time.perf_counter() - started) * 1000, 2)

        record = {
            "method": request.method,
            "host": request.host.lower(),
            "path": path_template(parsed.path),
            "query_keys": list(query_keys),
            "status": response.status_code,
            "request_content_type": content_type(request.headers),
            "response_content_type": content_type(response.headers),
            "request_bytes": len(request.raw_content or b""),
            "response_bytes": len(response.raw_content or b""),
            "duration_ms": duration_ms,
            "count": 1,
        }
        existing = self.inventory.get(key)
        if existing is not None:
            existing["count"] = int(existing["count"]) + 1
            existing["last_status"] = response.status_code
            existing["last_duration_ms"] = duration_ms
        else:
            self.inventory[key] = record
        with self.events.open("a", encoding="utf-8") as stream:
            stream.write(json.dumps(record, ensure_ascii=False, separators=(",", ":")) + "\n")
        self._write_summary()

    def done(self) -> None:
        self._write_summary()

    def _write_summary(self) -> None:
        rows = sorted(
            self.inventory.values(),
            key=lambda row: (str(row["host"]), str(row["path"]), str(row["method"])),
        )
        temporary = self.summary.with_suffix(".tmp")
        temporary.write_text(json.dumps(rows, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        os.replace(temporary, self.summary)


addons = [ShopeeCapture()]
