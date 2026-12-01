# OmaEarth

![OmaEarth, a themed 3D globe with live layers](preview.png)

A 3D globe and live atlas for the Omarchy shell, drawn in your active theme
colours. Spin it, tilt it, dive from orbit down to about 1.2 km above the
ground, search 180,000+ places offline, and switch on live layers for
earthquakes, flights, spacecraft, wildfires, storms and more.

Omarchy 4.x (Quattro). Bar widget plus a fullscreen overlay.

## Install

```bash
omarchy plugin add https://github.com/L0nE-F0x/omarchy-omaearth.git --enable
```

The repo is about 55 MB because the offline map rasters and place index ship
with it. OmaEarth does not write your config. To open it with a key, add a
bind yourself in `~/.config/hypr/bindings.lua` (Super+Alt+E is what the author
uses):

```lua
o.bind("SUPER + ALT + E", "OmaEarth", "omarchy-shell shell toggle lonefox.omaearth")
```

You can also click the bar button, or run
`omarchy-shell shell toggle lonefox.omaearth`.

## Remove

```bash
omarchy plugin remove lonefox.omaearth --yes
```

Then delete the `o.bind` line if you added one. Optional clean-up of what the
plugin created at runtime:

```bash
rm -rf ~/.cache/omarchy-omaearth ~/.local/state/omarchy-omaearth
```

Snapshots you took with `Ctrl+P` stay in `~/Pictures/omaearth-*.png`.

## What it does

- **6 basemaps** (`1`..`6`): Theme HD, Satellite, Topographic, Street, Ocean
  Floor and an 8K offline vector map.
- **Atlas layers** (`Ctrl+Q`): tectonic plate boundaries, submarine cables, UTC
  time zones, airports and ports, borders, labels, relief, grid, sun
  day/night, clouds, Milky Way.
- **Live feeds** (`Ctrl+J`): 7-day and 24-hour earthquakes, NASA EONET natural
  events (wildfires, volcanoes, storms, floods), GDACS alerts, NOAA aurora,
  GDELT conflict events, live flights over the viewport, and spacecraft
  (ISS with ground track, Tiangong, Hubble).
- **Place cards** (right-click, or "What's Here"): reverse-geocoded name,
  elevation, weather, air quality, marine swell and sea temperature, and a
  Wikipedia summary.
- **Measure** distances and areas with `Shift`+click, find the antipode,
  bookmark places, set a home, and fly to any search result.
- **Time Machine** (`Ctrl+T`) for the sun and day/night line.

Press `?` or `F1` in the globe for every shortcut.

## Controls

| Action | Shortcut / gesture |
|---|---|
| Open / close | your bind, bar button, or `Esc` |
| Basemaps | `1`..`6` (search empty), `Alt+1`..`6` |
| Spin / pan | left drag, arrow keys |
| Orbit and tilt | right drag, `Alt`+left drag, drag the compass |
| Reset north-up | `N` or click the compass |
| Zoom | scroll, pinch, `PgUp`/`PgDn`, double-click |
| Search | just type; `Ctrl+Enter` searches online |
| Bookmark / home / antipode | `Ctrl+S` / `Ctrl+H` (`Ctrl+D` sets home) / `Ctrl+A` |
| Explore wonders | `Ctrl+E` |
| Layers | `Ctrl+B` borders, `Ctrl+N` labels, `Ctrl+R` relief, `Ctrl+G` grid, `Ctrl+L` sun, `Ctrl+U` clouds, `Ctrl+Q` atlas, `Ctrl+Y` galaxy, `Ctrl+I` idle spin |
| Live feeds / time | `Ctrl+J` / `Ctrl+T` |
| Measure | `Shift`+click |
| Copy coords / snapshot | `Ctrl+C` / `Ctrl+P` |
| Open in Earth / Maps / Wikipedia | `Ctrl+O` / `Ctrl+M` / `Ctrl+W` |

Shell commands for scripting:

```bash
omarchy-shell shell call lonefox.omaearth fly "Lisbon"
omarchy-shell shell call lonefox.omaearth coords "-8.65,115.21,450,48,20"
omarchy-shell shell call lonefox.omaearth home
```

## Dependencies

| Need | Used for |
|---|---|
| Omarchy 4.x shell (Quickshell, Qt Quick shader effects) | the plugin runtime |
| `python3` (standard library only) | `feeds.py` live feeds and `tile_server.py` tile cache |
| `curl` | online place search |
| `wl-clipboard` (`wl-copy`) | copying coordinates (optional) |
| `timedatectl` | local time on the info card |
| a network connection | basemap tiles and live data (the offline vector map and search work without) |

No API keys, no sudo, no install hooks. OmaEarth never executes downloaded
code.

## Privacy and network use

Everything online happens only while the globe is open and only for the
feature you are using, straight from your machine to the services in
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md): Esri and OpenStreetMap
tiles, Nominatim, Wikipedia, Open-Meteo, USGS, NASA EONET, GDACS, NOAA,
CelesTrak, adsb.lol / OpenSky and GDELT. Tiles and thumbnails go through a
small proxy bound to `127.0.0.1` on a random port, started with the globe and
stopped with it. Files it writes: tile, thumbnail, weather, enrichment, and
live-feed cache in `~/.cache/omarchy-omaearth/` (capped at 256 MiB; oldest
entries are evicted first, leftover temp files and feed JSON older than 48
hours are removed on startup), state (home, bookmarks, recents) in
`~/.local/state/omarchy-omaearth/`, and snapshots in `~/Pictures/`. It reads
`~/.config/omarchy/shell.json` to show your world-clock cities and never
modifies it.

## Files

```
manifest.json     plugin metadata (overlay + bar-widget)
BarWidget.qml     bar button
OmaEarth.qml      overlay shell
EarthView.qml     the globe UI, search, cards, layers
GlobeView.qml     GPU globe and tile pyramid
feeds.py          live feeds, weather, Wikipedia enrichment (stdlib only)
tile_server.py    localhost tile and thumbnail cache proxy
cache_control.py  shared 256 MiB cache budget, LRU eviction, startup cleanup
shaders/          globe and star field GLSL, compiled .qsb, build and checksums
data/             offline rasters, place index, overlays
```

## Shaders

The globe and star field run from `shaders/globe.frag.qsb` and
`shaders/stars.frag.qsb`, compiled from the adjacent `.frag` sources with
Qt Shader Baker 6.12.0. The pin, exact command, SHA-256 digests, and CI
rebuild are in [`shaders/PROVENANCE.md`](shaders/PROVENANCE.md).
`shaders/verify-shaders.sh --rebuild` rebuilds from the reviewed GLSL with
the pinned tool and fails if the version or digests do not match. The same
check runs in GitHub Actions.

## Credits and license

Code: MIT, see `LICENSE`. Map data and online services belong to their
owners and have their own terms: see
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md). Basemaps: © Esri and its
data providers, © OpenStreetMap contributors. Places: GeoNames (CC BY 4.0).
Natural Earth is public domain.
