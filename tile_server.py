#!/usr/bin/env python3
"""Ephemeral localhost tile & Wikimedia thumbnail proxy with disk cache for OmaEarth 3.0."""
from __future__ import annotations

import hashlib
import http.server
import os
import pathlib
import signal
import socketserver
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

import cache_control

CACHE_ROOT = cache_control.CACHE_ROOT
TILE_CACHE = CACHE_ROOT / "tiles"
THUMB_CACHE = CACHE_ROOT / "thumbs"
USER_AGENT = "OmaEarth/3.0 (Omarchy desktop 3D globe; https://omarchy.org)"

TILE_URLS = {
    "dark_base": "https://services.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Dark_Gray_Base/MapServer/tile/{z}/{y}/{x}",
    "sat": "https://services.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}",
    "topo": "https://services.arcgisonline.com/ArcGIS/rest/services/World_Topo_Map/MapServer/tile/{z}/{y}/{x}",
    "osm": "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
    "ocean": "https://services.arcgisonline.com/ArcGIS/rest/services/Ocean/World_Ocean_Base/MapServer/tile/{z}/{y}/{x}",
}

MAX_THUMB_BYTES = 4 * 1024 * 1024
MAX_TILE_BYTES = 4 * 1024 * 1024
NEGATIVE_TTL_S = 300.0

GLOBAL_SEM = threading.Semaphore(10)
OSM_SEM = threading.Semaphore(2)
INFLIGHT_LOCK = threading.Lock()
INFLIGHT: dict[str, tuple[threading.Event, list[bytes | None]]] = {}
NEGATIVE_CACHE: dict[str, float] = {}


def detect_mime(data: bytes) -> str | None:
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return "image/png"
    if data.startswith(b"\xff\xd8\xff"):
        return "image/jpeg"
    if len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    if data.startswith((b"GIF87a", b"GIF89a")):
        return "image/gif"
    return None


def fetch_remote(url: str, max_bytes: int, is_osm: bool = False) -> bytes | None:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    sem = OSM_SEM if is_osm else GLOBAL_SEM
    with sem:
        try:
            with urllib.request.urlopen(req, timeout=12) as resp:
                if getattr(resp, "status", 200) != 200:
                    return None
                chunks = []
                total = 0
                while True:
                    chunk = resp.read(32768)
                    if not chunk:
                        break
                    total += len(chunk)
                    if total > max_bytes:
                        return None
                    chunks.append(chunk)
                data = b"".join(chunks)
        except (urllib.error.URLError, TimeoutError, OSError):
            return None
    if detect_mime(data) is None:
        return None
    return data


def cached_fetch(key: str, cache_path: pathlib.Path, url: str, max_bytes: int, is_osm: bool = False) -> bytes | None:
    try:
        if cache_path.is_file() and cache_path.stat().st_size > 16:
            data = cache_path.read_bytes()
            if detect_mime(data):
                cache_control.touch_hit(cache_path)
                return data
    except OSError:
        pass

    now = time.monotonic()
    with INFLIGHT_LOCK:
        neg_until = NEGATIVE_CACHE.get(key)
        if neg_until is not None and neg_until > now:
            return None
        existing = INFLIGHT.get(key)
        if existing is not None:
            evt, box = existing
            owner = False
        else:
            evt = threading.Event()
            box = [None]
            INFLIGHT[key] = (evt, box)
            owner = True

    if not owner:
        evt.wait(timeout=15)
        return box[0]

    data: bytes | None = None
    try:
        data = fetch_remote(url, max_bytes, is_osm=is_osm)
        if data is not None:
            cache_path.parent.mkdir(parents=True, exist_ok=True)
            tmp = cache_path.with_name(f".{cache_path.name}.{os.getpid()}.{threading.get_ident()}.tmp")
            try:
                cache_control.prepare_write(len(data), replace=cache_path)
                try:
                    tmp.write_bytes(data)
                    tmp.replace(cache_path)
                finally:
                    cache_control.release_write(len(data))
            except OSError:
                tmp.unlink(missing_ok=True)
        else:
            with INFLIGHT_LOCK:
                if len(NEGATIVE_CACHE) > 2048:
                    NEGATIVE_CACHE.clear()
                NEGATIVE_CACHE[key] = time.monotonic() + NEGATIVE_TTL_S
        box[0] = data
    finally:
        with INFLIGHT_LOCK:
            INFLIGHT.pop(key, None)
        evt.set()
    return data


def allowed_thumb_url(raw_url: str) -> str | None:
    if not raw_url or len(raw_url) > 1024:
        return None
    try:
        parsed = urllib.parse.urlparse(raw_url)
    except ValueError:
        return None
    if parsed.scheme != "https":
        return None
    if parsed.username or parsed.password:
        return None
    host = (parsed.hostname or "").lower()
    if host != "upload.wikimedia.org":
        return None
    if parsed.port not in (None, 443):
        return None
    return raw_url


class ProxyHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format: str, *args) -> None:  # noqa: A003
        return

    def _send(self, status: int, mime: str, body: bytes, cache_hdr: str = "no-store") -> None:
        try:
            self.send_response(status)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", cache_hdr)
            self.end_headers()
            if body:
                self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass

    def do_GET(self) -> None:  # noqa: N802
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path == "/health":
            self._send(200, "text/plain", b"ok\n")
            return

        if path.startswith("/tile/"):
            parts = path.split("/")
            # /tile/<style>/<z>/<x>/<y> (optional .png/.jpg suffix ignored)
            if len(parts) != 6:
                self._send(400, "text/plain", b"bad tile path\n")
                return
            _, _, style, z_s, x_s, y_s = parts
            y_s = y_s.split(".", 1)[0]
            if style not in TILE_URLS:
                self._send(404, "text/plain", b"unknown style\n")
                return
            try:
                z = int(z_s)
                x = int(x_s)
                y = int(y_s)
            except ValueError:
                self._send(400, "text/plain", b"invalid coords\n")
                return
            if not (0 <= z <= 18):
                self._send(400, "text/plain", b"zoom out of range\n")
                return
            limit = 1 << z
            if not (0 <= x < limit and 0 <= y < limit):
                self._send(400, "text/plain", b"coord out of range\n")
                return

            url = TILE_URLS[style].format(z=z, x=x, y=y)
            cpath = TILE_CACHE / style / str(z) / str(x) / f"{y}.img"
            data = cached_fetch(f"tile:{style}:{z}:{x}:{y}", cpath, url, MAX_TILE_BYTES, is_osm=(style == "osm"))
            if data is None:
                self._send(404, "text/plain", b"not found\n")
                return
            mime = detect_mime(data) or "application/octet-stream"
            self._send(200, mime, data, cache_hdr="public, max-age=86400")
            return

        if path == "/thumb":
            qs = urllib.parse.parse_qs(parsed.query)
            raw_u = qs.get("u", [""])[0]
            url = allowed_thumb_url(raw_u)
            if url is None:
                self._send(403, "text/plain", b"forbidden origin\n")
                return
            digest = hashlib.sha256(url.encode("utf-8")).hexdigest()
            cpath = THUMB_CACHE / f"{digest}.img"
            data = cached_fetch(f"thumb:{digest}", cpath, url, MAX_THUMB_BYTES, is_osm=False)
            if data is None:
                self._send(404, "text/plain", b"not found\n")
                return
            mime = detect_mime(data) or "image/jpeg"
            self._send(200, mime, data, cache_hdr="public, max-age=86400")
            return

        self._send(404, "text/plain", b"not found\n")


class ReusableThreadingServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def start_ppid_watchdog(server: http.server.HTTPServer, parent_pid: int) -> None:
    def _watch() -> None:
        while True:
            time.sleep(0.5)
            if os.getppid() != parent_pid:
                try:
                    server.shutdown()
                except Exception:
                    pass
                os._exit(0)

    t = threading.Thread(target=_watch, daemon=True)
    t.start()


def main() -> int:
    TILE_CACHE.mkdir(parents=True, exist_ok=True)
    THUMB_CACHE.mkdir(parents=True, exist_ok=True)
    cache_control.maintain(startup=True)

    server = ReusableThreadingServer(("127.0.0.1", 0), ProxyHandler)
    port = server.server_address[1]

    def _stop(_sig, _frame) -> None:
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    start_ppid_watchdog(server, os.getppid())

    print(f"PORT={port}", flush=True)
    try:
        server.serve_forever(poll_interval=0.25)
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
