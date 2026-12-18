"""Loopback integration test for the actual installed demo executable."""
import http.client
import json
import os
from pathlib import Path
import socket
import subprocess
import time

root = Path(__file__).resolve().parents[1]
binary = root / "zig-out" / "bin" / ("kokow-demo.exe" if os.name == "nt" else "kokow-demo")
# Ask the OS for an unused port. An unrelated process could bind between
# release and launch; the resulting early exit is a test failure.
with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]

process = subprocess.Popen([str(binary), str(port)], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
checks = 0

def request(method, path, body=None, headers=None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=2)
    try:
        conn.request(method, path, body=body, headers=headers or {})
        res = conn.getresponse()
        return res.status, dict(res.getheaders()), res.read()
    finally:
        conn.close()

try:
    deadline = time.monotonic() + 15
    while True:
        if process.poll() is not None:
            raise RuntimeError("demo exited before readiness")
        try:
            status, _, data = request("GET", "/health")
            if status == 200 and json.loads(data) == {"status": "ok"}:
                checks += 1
                break
        except (OSError, http.client.HTTPException):
            pass
        if time.monotonic() >= deadline:
            raise RuntimeError("demo did not become ready")
        time.sleep(0.1)

    status, _, data = request("GET", "/hello/Zig")
    assert status == 200 and json.loads(data) == {"hello": "Zig"}
    checks += 1
    status, _, data = request("POST", "/echo", b'{"message":"hello"}', {"Content-Type": "application/json"})
    assert status == 200 and json.loads(data) == {"message": "hello"}
    checks += 1
    status, _, _ = request("POST", "/echo", b"{}")
    assert status == 400
    checks += 1
    status, _, data = request("HEAD", "/health")
    assert status == 200 and data == b""
    checks += 1
    status, headers, _ = request("POST", "/health")
    allow = next(value for name, value in headers.items() if name.lower() == "allow")
    assert status == 405 and {"GET", "HEAD"}.issubset({m.strip() for m in allow.split(",")})
    checks += 1
    status, _, _ = request("GET", "/absent")
    assert status == 404
    checks += 1
    print(f"Loopback HTTP smoke: {checks}/7 checks passed")
finally:
    if process.poll() is None:
        process.terminate()
    try:
        stdout, stderr = process.communicate(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        stdout, stderr = process.communicate()
    if stderr:
        print(stderr.decode(errors="replace"))
