"""Run the installed KokoW Taskboard over real loopback HTTP, no dependencies."""
from contextlib import contextmanager
import http.client
import json
import os
from pathlib import Path
import socket
import subprocess
import time

ROOT = Path(__file__).resolve().parent
BINARY = ROOT / "zig-out/bin" / ("taskboard.exe" if os.name == "nt" else "taskboard")


def request(port, method, path, value=None, *, raw=None, headers=None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
    try:
        data = raw if raw is not None else json.dumps(value).encode() if value is not None else None
        if value is not None:
            headers = {"content-type": "application/json", **(headers or {})}
        conn.request(method, path, data, headers or {})
        res = conn.getresponse()
        return res.status, {k.lower(): v for k, v in res.getheaders()}, res.read()
    finally:
        conn.close()


@contextmanager
def server():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    process = subprocess.Popen([str(BINARY), str(port)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        deadline = time.monotonic() + 15
        while True:
            if process.poll() is not None:
                raise RuntimeError("Taskboard exited before readiness")
            try:
                if request(port, "GET", "/health")[0] == 200:
                    break
            except OSError:
                pass
            if time.monotonic() >= deadline:
                raise RuntimeError("Taskboard did not start")
            time.sleep(0.1)
        yield port
    finally:
        if process.poll() is None:
            process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def run():
    with server() as port:
        def req(method, path, value=None, **kwargs):
            return request(port, method, path, value, **kwargs)

        checks = 0

        def check(condition, name):
            nonlocal checks
            assert condition, name
            checks += 1
            print(f"PASS {name}")

        status, headers, body = req("GET", "/")
        check(status == 200 and b"Taskboard" in body and "content-security-policy" in headers, "HTML and security headers")
        status, headers, body = req("GET", "/style.css")
        check(status == 200 and headers["content-type"].startswith("text/css") and b".board" in body, "CSS asset")
        status, headers, body = req("GET", "/app.js")
        check(status == 200 and headers["content-type"].startswith("text/javascript") and b"/api/tasks" in body, "JavaScript asset")
        check(json.loads(req("GET", "/health")[2]) == {"status": "ok", "framework": "KokoW"}, "framework health")
        check(json.loads(req("GET", "/api/tasks")[2]) == [], "initial empty state")
        status, _, body = req("POST", "/api/tasks", {"title": "  Test KokoW  "})
        first = json.loads(body)
        check(status == 201 and first == {"id": 1, "title": "Test KokoW", "done": False}, "create task")
        status, _, body = req("POST", "/api/tasks", {"title": "Tối ưu Zig"})
        second = json.loads(body)
        check(status == 201 and second["title"] == "Tối ưu Zig" and second["id"] != first["id"], "UTF-8 task")
        check(len(json.loads(req("GET", "/api/tasks")[2])) == 2, "list tasks")
        check(json.loads(req("PATCH", "/api/tasks/1", {"done": True})[2])["done"] is True, "complete task")
        check(json.loads(req("PATCH", "/api/tasks/1", {"done": False})[2])["done"] is False, "reopen task")
        check(req("POST", "/api/tasks", {"title": " "})[0] == 400, "reject blank title")
        check(req("POST", "/api/tasks", {"title": "x" * 201})[0] == 400, "reject oversized title")
        check(req("POST", "/api/tasks", raw=b"{", headers={"content-type": "application/json"})[0] == 400, "reject malformed JSON")
        check(req("POST", "/api/tasks", raw=b"{}")[0] == 415, "reject wrong media type")
        check(req("POST", "/api/tasks", raw=b"x" * 4097, headers={"content-type": "application/json"})[0] == 413, "reject oversized HTTP body")
        check(req("PATCH", "/api/tasks/999", {"done": True})[0] == 404, "missing task")
        check(req("PATCH", "/api/tasks/not-id", {"done": True})[0] == 400, "invalid ID")
        status, _, body = req("DELETE", "/api/tasks/1")
        check(status == 204 and body == b"", "delete task")
        check(json.loads(req("GET", "/api/tasks")[2]) == [second], "state retained across separate requests")
        check(req("PUT", "/api/tasks")[0] == 405, "framework method matching")
        check(req("GET", "/missing")[0] == 404, "framework unknown path")
        print(f"Taskboard HTTP smoke: {checks}/21 passed")
    with server() as port:
        assert json.loads(request(port, "GET", "/api/tasks")[2]) == []
        print("PASS: documented in-memory reset after restart")


if __name__ == "__main__":
    run()
