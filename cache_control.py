"""Shared disk-cache budget, LRU eviction, and startup cleanup for OmaEarth.

Tile, thumbnail, weather/enrichment, and live-feed files all live under
~/.cache/omarchy-omaearth (or $XDG_CACHE_HOME/omarchy-omaearth). Individual
responses are already size-capped by the callers; this module enforces a
single aggregate budget and removes leftover temp files and stale feed JSON.
"""
from __future__ import annotations

import os
import threading
import time
from pathlib import Path

CACHE_ROOT = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "omarchy-omaearth"
BUDGET_BYTES = 256 * 1024 * 1024
LOW_WATER_BYTES = (BUDGET_BYTES * 4) // 5  # evict down to 80% once over budget
TMP_MAX_AGE_S = 10 * 60
FEED_MAX_AGE_S = 48 * 60 * 60
# Skip files written this recently so an in-flight replace is not evicted.
HOT_WRITE_S = 5

_LOCK = threading.Lock()
_last_enforce = 0.0
_ENFORCE_INTERVAL_S = 30.0


def cache_root(root: Path | None = None) -> Path:
    return root if root is not None else CACHE_ROOT


def _is_under(path: Path, root: Path) -> bool:
    try:
        path.resolve().relative_to(root.resolve())
        return True
    except (OSError, ValueError):
        return False


def _iter_files(root: Path):
    if not root.is_dir():
        return
    for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
        # Do not descend into symlinked directories.
        dirnames[:] = [
            name
            for name in dirnames
            if not Path(dirpath, name).is_symlink()
        ]
        for name in filenames:
            path = Path(dirpath) / name
            if path.is_symlink() or not path.is_file():
                continue
            if not _is_under(path, root):
                continue
            yield path


def _is_tmp(path: Path) -> bool:
    name = path.name
    return name.endswith(".tmp") or ".tmp." in name


def cleanup_temps(root: Path | None = None, now: float | None = None) -> int:
    """Remove leftover .tmp files older than TMP_MAX_AGE_S. Returns bytes freed."""
    root = cache_root(root)
    now = time.time() if now is None else now
    freed = 0
    for path in list(_iter_files(root)):
        if not _is_tmp(path):
            continue
        try:
            st = path.stat()
            if now - st.st_mtime < TMP_MAX_AGE_S:
                continue
            size = st.st_size
            path.unlink()
            freed += size
        except OSError:
            continue
    return freed


def expire_stale_feeds(root: Path | None = None, now: float | None = None) -> int:
    """Delete feed/weather/enrichment JSON older than FEED_MAX_AGE_S."""
    root = cache_root(root)
    now = time.time() if now is None else now
    freed = 0
    for path in list(_iter_files(root)):
        if path.suffix != ".json" or _is_tmp(path):
            continue
        try:
            st = path.stat()
            if now - st.st_mtime < FEED_MAX_AGE_S:
                continue
            size = st.st_size
            path.unlink()
            freed += size
        except OSError:
            continue
    return freed


def _usage(root: Path) -> tuple[int, list[tuple[float, str, int, Path]]]:
    entries: list[tuple[float, str, int, Path]] = []
    total = 0
    for path in _iter_files(root):
        if _is_tmp(path):
            continue
        try:
            st = path.stat()
        except OSError:
            continue
        total += st.st_size
        entries.append((st.st_mtime, str(path), st.st_size, path))
    entries.sort()  # oldest mtime first, then path for a stable order
    return total, entries


def enforce_budget(root: Path | None = None, now: float | None = None) -> int:
    """If the cache is over BUDGET_BYTES, evict oldest files down to LOW_WATER_BYTES."""
    root = cache_root(root)
    now = time.time() if now is None else now
    total, entries = _usage(root)
    if total <= BUDGET_BYTES:
        return 0
    target = LOW_WATER_BYTES
    freed = 0
    for mtime, _key, size, path in entries:
        if total - freed <= target:
            break
        if now - mtime < HOT_WRITE_S:
            continue
        try:
            path.unlink()
            freed += size
        except OSError:
            continue
    return freed


def touch_hit(path: Path) -> None:
    """Record a cache hit so LRU eviction uses last-use time, not just write time."""
    try:
        os.utime(path, None)
    except OSError:
        pass


def maintain(root: Path | None = None, *, startup: bool = False) -> None:
    """Run temp cleanup, feed expiry, and budget enforcement.

    On startup, always run. After a write, run at most once per
    _ENFORCE_INTERVAL_S so a tile burst does not walk the tree on every file.
    """
    global _last_enforce
    now = time.time()
    with _LOCK:
        if not startup and (now - _last_enforce) < _ENFORCE_INTERVAL_S:
            return
        root = cache_root(root)
        cleanup_temps(root, now=now)
        expire_stale_feeds(root, now=now)
        enforce_budget(root, now=now)
        _last_enforce = now
