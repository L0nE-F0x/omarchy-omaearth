"""Shared disk-cache budget, LRU eviction, and startup cleanup for OmaEarth.

Tile, thumbnail, weather/enrichment, and live-feed files all live under
~/.cache/omarchy-omaearth (or $XDG_CACHE_HOME/omarchy-omaearth). Individual
responses are already size-capped by the callers; this module enforces a
single aggregate budget by reserving space before each file is committed,
and removes leftover temp files and stale feed JSON on startup.
"""
from __future__ import annotations

import os
import threading
import time
from pathlib import Path

CACHE_ROOT = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "omarchy-omaearth"
BUDGET_BYTES = 256 * 1024 * 1024
LOW_WATER_BYTES = (BUDGET_BYTES * 4) // 5  # evict down to 80% once a write would exceed the cap
TMP_MAX_AGE_S = 10 * 60
FEED_MAX_AGE_S = 48 * 60 * 60
# If a pass cannot get under budget (for example only in-flight .tmp files remain),
# retry after this delay so those files can be evicted once they age out or finish.
RETRY_DELAY_S = 6.0

_LOCK = threading.Lock()
_reserved = 0
_retry_timer: threading.Timer | None = None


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


def _as_path(path: Path | str | None) -> Path | None:
    if path is None:
        return None
    return path if isinstance(path, Path) else Path(path)


def _same_path(a: Path | str | None, b: Path | str | None) -> bool:
    a, b = _as_path(a), _as_path(b)
    if a is None or b is None:
        return False
    try:
        return a.resolve() == b.resolve()
    except OSError:
        return False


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


def _existing_size(path: Path | None) -> int:
    if path is None:
        return 0
    try:
        if path.is_file() and not path.is_symlink():
            return path.stat().st_size
    except OSError:
        return 0
    return 0


def _evict(root: Path, *, projected: int, target: int, protect: Path | None) -> int:
    """Delete oldest completed files until projected - freed <= target. Returns bytes freed."""
    _total, entries = _usage(root)
    freed = 0
    for _mtime, _key, size, path in entries:
        if projected - freed <= target:
            break
        if _same_path(path, protect):
            continue
        try:
            path.unlink()
            freed += size
        except OSError:
            continue
    return freed


def enforce_budget(root: Path | None = None, now: float | None = None, protect: Path | None = None) -> int:
    """If the cache is over BUDGET_BYTES, evict oldest completed files down to LOW_WATER_BYTES."""
    root = cache_root(root)
    total, _entries = _usage(root)
    if total <= BUDGET_BYTES:
        return 0
    return _evict(root, projected=total, target=LOW_WATER_BYTES, protect=protect)


def _schedule_retry_locked(root: Path) -> None:
    global _retry_timer
    if _retry_timer is not None:
        return

    def _run() -> None:
        global _retry_timer
        with _LOCK:
            _retry_timer = None
            now = time.time()
            cleanup_temps(root, now=now)
            enforce_budget(root, now=now)
            total, _entries = _usage(root)
            if total > BUDGET_BYTES:
                _schedule_retry_locked(root)

    timer = threading.Timer(RETRY_DELAY_S, _run)
    timer.daemon = True
    _retry_timer = timer
    timer.start()


def prepare_write(incoming_bytes: int, root: Path | None = None, replace: Path | None = None) -> None:
    """Reserve space for incoming_bytes before the caller commits a cache file.

    Evicts oldest completed files if the write would exceed BUDGET_BYTES.
    `replace` is an existing file that will be overwritten; its size is credited.
    Must be paired with release_write() after the write finishes or fails.
    """
    global _reserved
    if incoming_bytes < 0:
        incoming_bytes = 0
    root = cache_root(root)
    with _LOCK:
        now = time.time()
        cleanup_temps(root, now=now)
        total, _entries = _usage(root)
        replace = _as_path(replace)
        credit = _existing_size(replace)
        projected = total - credit + incoming_bytes + _reserved
        if projected > BUDGET_BYTES:
            freed = _evict(
                root,
                projected=projected,
                target=LOW_WATER_BYTES,
                protect=replace,
            )
            projected -= freed
        _reserved += incoming_bytes
        if projected > BUDGET_BYTES:
            _schedule_retry_locked(root)


def release_write(incoming_bytes: int) -> None:
    """Release a reservation taken by prepare_write."""
    global _reserved
    if incoming_bytes < 0:
        incoming_bytes = 0
    with _LOCK:
        _reserved = max(0, _reserved - incoming_bytes)


def touch_hit(path: Path) -> None:
    """Record a cache hit so LRU eviction uses last-use time, not just write time."""
    try:
        os.utime(path, None)
    except OSError:
        pass


def maintain(root: Path | None = None, *, startup: bool = False) -> None:
    """Startup (or explicit) cleanup: stale temps, expired feed JSON, then budget."""
    root = cache_root(root)
    now = time.time()
    with _LOCK:
        cleanup_temps(root, now=now)
        expire_stale_feeds(root, now=now)
        enforce_budget(root, now=now)
        total, _entries = _usage(root)
        if total > BUDGET_BYTES:
            _schedule_retry_locked(root)
