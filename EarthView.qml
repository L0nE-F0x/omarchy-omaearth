import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Earth.js" as Earth
import "live"

// Everything inside the OmaEarth 3D globe overlay: shader globe, 3D compass,
// pooled labels, smart search + saved drawer, hyperlinked info card,
// time machine, live layers + highlights, scale bar, and shortcut help.
Item {
  id: root

  property bool active: false
  signal closeRequested()

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/omarchy-omaearth"
  readonly property string statePath: stateDir + "/state.json"

  // ---------------------------------------------------------------- palette
  property color themeBlue: "#4f8fb8"
  readonly property color bg: Commons.Color.background
  readonly property color fg: Commons.Color.foreground
  readonly property color accent: Commons.Color.accent
  readonly property color dim: Qt.rgba(fg.r, fg.g, fg.b, 0.58)
  readonly property color faint: Qt.rgba(fg.r, fg.g, fg.b, 0.34)
  readonly property bool lightTheme: (bg.r + bg.g + bg.b) / 3 > 0.5
  readonly property color cardColor: Commons.Color.menu.background
  readonly property var cardBorder: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2)))
  readonly property string fontFamily: Style.font.family
  readonly property int margin: Style.spacing.panelPadding + Style.spacing.md

  // ---------------------------------------------------------------- state
  property var prefs: ({
    basemap: "dark_base",
    borders: true, grid: true, relief: true, sunlight: false, labels: true,
    infra: true, plates: false, cables: false, timezones: false,
    spin: false, milkyway: true, clouds: false, political: false,
    quakes: false, quakes_week: false, iss: false, flights: false,
    eonet: false, gdacs: false, aurora: false, conflict: false
  })
  readonly property var basemaps: [
    { key: "dark_base", label: "Theme", full: "Theme HD" },
    { key: "sat", label: "Sat", full: "Satellite" },
    { key: "topo", label: "Topo", full: "Topographic" },
    { key: "osm", label: "Street", full: "Street OSM" },
    { key: "ocean", label: "Ocean", full: "Ocean Floor" },
    { key: "vector", label: "Vector", full: "8K Offline Vector" }
  ]
  property var homeView: null            // { lon, lat, name }
  property var elsewhenCities: []        // from ~/.config/omarchy/shell.json
  property var bookmarks: []             // [{ name, sub, lon, lat, alt, kind, country, pitch, heading }]
  property var recents: []               // last 8 selected places
  property var selection: null           // see selectPlace()
  property var results: []
  property int resultIndex: 0
  property bool searchingOnline: false
  property var onlineResults: null
  property string onlineQuery: ""
  property string pointerText: ""
  property string pointerCountry: ""
  property var pointerPos: null
  property string localTime: ""
  property var labelView: null
  property bool labelRequestPending: false
  property string toast: ""
  property var measure: []               // multi-point distance/area tool: [{lon, lat}, ...]
  property bool liveOpen: false
  property bool layersOpen: false
  property bool timeOpen: false
  property bool helpOpen: false
  property bool quickOpen: false
  property int quickIndex: 0
  property int wonderIndex: -1
  property var weather: null
  property string weatherKey: ""
  property var weatherCache: ({})
  property var enrichData: null
  property string enrichKey: ""
  property var enrichCache: ({})
  property int tilePort: 0
  property real lastInput: Date.now()
  property bool spinning: false
  property real timeOffsetMin: 0         // -720..720 min relative to now
  property int dayOffset: 0              // -182..182 days relative to today
  property bool timePlaying: false
  property real liveClockMs: Date.now()
  readonly property real simUtcMs: root.liveClockMs + root.timeOffsetMin * 60000 + root.dayOffset * 86400000
  readonly property string feedsScript: gaz.filePath(Qt.resolvedUrl("feeds.py"))
  readonly property string tileServerScript: gaz.filePath(Qt.resolvedUrl("tile_server.py"))
  readonly property string picturesDir: Quickshell.env("HOME") + "/Pictures"

  readonly property bool hasQuery: searchField.text.length > 0
  readonly property bool showResults: hasQuery && (results.length > 0 || onlineResults !== null || searchingOnline || gaz.ready)
  readonly property var resultRows: {
    var rows = []
    var list = onlineResults !== null ? onlineResults : results
    for (var i = 0; i < list.length; i++) rows.push(list[i])
    if (onlineResults === null && hasQuery) {
      rows.push({ online: true, name: strings.t("search.onlineRow").arg(searchField.text) })
    }
    return rows
  }

  readonly property var quickRows: {
    var rows = []
    if (root.homeView) {
      rows.push({
        group: strings.t("saved.home"),
        name: root.homeView.name || strings.t("saved.home"),
        sub: Earth.coord(root.homeView.lat, root.homeView.lon, 2),
        lon: root.homeView.lon, lat: root.homeView.lat, alt: 16000,
        kind: 3, country: -1
      })
    }
    for (var b = 0; b < root.bookmarks.length; b++) {
      var bm = root.bookmarks[b]
      rows.push(Object.assign({ group: "★ " + strings.t("saved.bookmarks"), bmIndex: b }, bm))
    }
    for (var c = 0; c < root.elsewhenCities.length; c++) {
      var ec = root.elsewhenCities[c]
      rows.push({
        group: strings.t("saved.elsewhen"),
        name: ec.name,
        sub: ec.region || ec.zone || "",
        lon: ec.lon, lat: ec.lat, tz: ec.zone || "", alt: 1800,
        kind: 2, country: -1
      })
    }
    for (var r = 0; r < root.recents.length && r < 6; r++) {
      var rc = root.recents[r]
      rows.push(Object.assign({ group: strings.t("saved.recent") }, rc))
    }
    return rows
  }
  readonly property bool showQuick: !hasQuery && quickOpen && quickRows.length > 0

  // ---------------------------------------------------------------- lifecycle
  function start(payload) {
    Quickshell.execDetached(["mkdir", "-p", root.stateDir])
    root.loadState()
    root.loadShellCities()
    root.lastInput = Date.now()
    root.active = true
    introAnim.restart()
    Qt.callLater(function() {
      searchField.forceActiveFocus()
      if (payload && payload.query) root.runQuery(String(payload.query), !!payload.go)
    })
  }

  function stop() {
    root.active = false
    root.timePlaying = false
    root.layersOpen = false
    if (tileProc.running) tileProc.running = false
    if (weatherProc.running) weatherProc.running = false
    if (enrichProc.running) enrichProc.running = false
    root.saveState()
  }
  Component.onDestruction: {
    if (tileProc.running) tileProc.running = false
  }

  function runQuery(q, go) {
    root.quickOpen = false
    root.pendingGoQuery = go ? String(q) : ""
    searchField.text = q
    searchField.forceActiveFocus()
  }
  property string pendingGoQuery: ""

  // ---------------------------------------------------------------- persistence
  FileView {
    id: stateFile
    path: root.statePath
    blockLoading: true
    printErrors: false
  }

  function loadState() {
    var data = null
    try { data = JSON.parse(stateFile.text() || "null") } catch (e) { data = null }
    if (data && data.prefs) {
      var validMaps = ["dark_base", "sat", "topo", "osm", "ocean", "vector"]
      var p = {}
      for (var k in root.prefs) {
        if (k === "basemap") {
          var bm = String(data.prefs.basemap || "")
          p[k] = validMaps.indexOf(bm) >= 0 ? bm : root.prefs.basemap
        } else {
          p[k] = data.prefs[k] !== undefined ? !!data.prefs[k] : root.prefs[k]
        }
      }
      root.prefs = p
    }
    if (data && data.home) root.homeView = data.home
    if (data && Array.isArray(data.bookmarks)) root.bookmarks = data.bookmarks.slice(0, 40)
    if (data && Array.isArray(data.recents)) root.recents = data.recents.slice(0, 8)
    if (data && data.view && isFinite(data.view.lon)) {
      globe.setView(data.view.lon, data.view.lat, data.view.alt, data.view.heading, data.view.pitch)
      root.restoredView = true
    }
  }
  property bool restoredView: false

  function saveState() {
    var data = {
      version: 2,
      prefs: root.prefs,
      home: root.homeView,
      bookmarks: root.bookmarks,
      recents: root.recents,
      view: {
        lon: globe.centerLon, lat: globe.centerLat, alt: globe.altitude,
        heading: globe.heading, pitch: globe.pitch
      }
    }
    Quickshell.execDetached(["mkdir", "-p", root.stateDir])
    stateFile.setText(JSON.stringify(data, null, 2) + "\n")
  }

  function setPref(key, value) {
    var p = {}
    for (var k in root.prefs) p[k] = root.prefs[k]
    p[key] = value
    root.prefs = p
  }

  // Home + world clock cities from ~/.config/omarchy/shell.json (omarchy.elsewhen)
  // and fallback ~/.config/omarchy/world-clock/config.json.
  FileView {
    id: shellConfigFile
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    blockLoading: true
    printErrors: false
  }

  FileView {
    id: worldClockConfig
    path: Quickshell.env("HOME") + "/.config/omarchy/world-clock/config.json"
    blockLoading: true
    printErrors: false
  }

  function loadShellCities() {
    var out = []
    var elsewhenHere = null
    try {
      var sc = JSON.parse(shellConfigFile.text() || "null")
      var center = sc && sc.bar && sc.bar.layout && sc.bar.layout.center ? sc.bar.layout.center : []
      for (var i = 0; i < center.length; i++) {
        if (center[i].id === "omarchy.elsewhen") {
          var ew = center[i]
          if (ew.here && isFinite(ew.here.lat) && isFinite(ew.here.lon)) {
            elsewhenHere = { lon: Number(ew.here.lon), lat: Number(ew.here.lat), name: String(ew.here.name || "") }
          }
          var cities = ew.cities || []
          for (var j = 0; j < cities.length; j++) {
            var c = cities[j]
            if (isFinite(c.lat) && isFinite(c.lon)) {
              out.push({ name: String(c.name || ""), zone: String(c.zone || ""), region: String(c.region || ""), lat: Number(c.lat), lon: Number(c.lon) })
            }
          }
          break
        }
      }
    } catch (e) {}
    root.elsewhenCities = out
    if (!root.homeView) root.homeView = elsewhenHere || root.worldClockHome()
  }

  function worldClockHome() {
    try {
      var c = JSON.parse(worldClockConfig.text() || "null")
      if (c && isFinite(c.homeLat) && isFinite(c.homeLon))
        return { lon: Number(c.homeLon), lat: Number(c.homeLat), name: String(c.homeLabel || "") }
    } catch (e) {}
    return null
  }

  Process {
    id: tzProc
    command: ["sh", "-c", "timedatectl show -p Timezone --value 2>/dev/null || readlink /etc/localtime | sed 's#.*/zoneinfo/##'"]
    stdout: StdioCollector {
      onStreamFinished: {
        var tz = String(text || "").trim()
        if (tz && gaz.ready) gaz.homeFor(tz)
        else if (tz) root.pendingTz = tz
      }
    }
  }
  property string pendingTz: ""

  function goHome(animate) {
    var h = root.homeView
    var lon = h ? h.lon : 0
    var lat = h ? Earth.clamp(h.lat, -35, 35) : 15
    if (animate) globe.flyTo(lon, lat, 19000, 1400, 0, 0)
    else globe.setView(lon, lat, 19000, 0, 0)
  }

  // ---------------------------------------------------------------- data
  Gazetteer {
    id: gaz
    onReadyChanged: {
      if (!ready) return
      if (root.pendingTz) gaz.homeFor(root.pendingTz)
      root.requestLabels(true)
      if (searchField.text) gaz.search(searchField.text, globe.centerLon, globe.centerLat)
    }
    onResults: function(query, items) {
      if (query !== searchField.text) return
      root.results = items
      root.resultIndex = 0
      if (root.pendingGoQuery && query === root.pendingGoQuery) {
        root.pendingGoQuery = ""
        if (items.length) root.choose(items[0])
      }
    }
    onLabels: function(view, items) {
      root.labelRequestPending = false
      root.labelView = view
      labels.candidates = items
      labels.relayout()
      if (root.labelsStale()) root.requestLabels(false)
    }
    onHome: function(item) {
      if (!item || root.homeView) return
      root.homeView = { lon: item.lon, lat: item.lat, name: item.name }
      if (!root.restoredView) root.goHome(true)
    }
  }

  function labelsStale() {
    var v = root.labelView
    if (!v) return true
    var cap = Earth.viewCap(globe.camera)
    var moved = Earth.angularDistance(v.lon, v.lat, globe.centerLon, globe.centerLat)
    return moved > v.cap - cap || Math.abs(v.zoom - globe.zoom) > 0.12
  }

  function requestLabels(force) {
    if (!gaz.ready) return
    if (root.labelRequestPending && !force) return
    if (!force && !root.labelsStale()) return
    var cap = Earth.viewCap(globe.camera)
    root.labelRequestPending = true
    gaz.requestLabels({
      lon: globe.centerLon, lat: globe.centerLat,
      cap: Math.min(179, cap * 1.35 + Math.min(1.0, cap * 0.5 + 0.08)), zoom: globe.zoom, max: 480,
      infra: !!root.prefs.infra
    })
  }

  // ---------------------------------------------------------------- selection & bookmarks
  function countryPlace(ci) {
    var c = gaz.countries[ci]
    if (!c) return null
    return {
      i: -1, kind: 0, name: c.name, sub: c.subregion, lon: c.lon, lat: c.lat,
      country: ci, tz: c.capTz, pop: c.pop, elev: 0,
      frame: { lon: c.fx, lat: c.fy, radius: c.fr }, radius: c.fr
    }
  }

  function recordRecent(place) {
    if (!place || !place.name || place.ev || place.pinMode) return
    var entry = {
      i: place.i !== undefined ? place.i : -1,
      kind: place.kind !== undefined ? place.kind : 11,
      name: place.name,
      sub: place.sub || "",
      lon: place.lon, lat: place.lat,
      country: place.country !== undefined ? place.country : -1,
      tz: place.tz || "",
      pop: place.pop || 0, elev: place.elev || 0,
      radius: place.radius || 0.6,
      frame: place.frame || null
    }
    var next = [entry]
    for (var k = 0; k < root.recents.length; k++) {
      var prev = root.recents[k]
      if (prev.name === entry.name && Math.abs(prev.lon - entry.lon) < 0.05 && Math.abs(prev.lat - entry.lat) < 0.05) continue
      next.push(prev)
      if (next.length >= 8) break
    }
    root.recents = next
  }

  function isBookmarked(place) {
    var p = place || root.selection
    var lat = p ? p.lat : globe.centerLat
    var lon = p ? p.lon : globe.centerLon
    for (var i = 0; i < root.bookmarks.length; i++) {
      var b = root.bookmarks[i]
      if (Math.abs(b.lat - lat) < 0.05 && Math.abs(b.lon - lon) < 0.05) return i
    }
    return -1
  }

  function toggleBookmark() {
    var s = root.selection
    var idx = root.isBookmarked(s)
    var list = root.bookmarks.slice()
    if (idx >= 0) {
      var removed = list.splice(idx, 1)[0]
      root.bookmarks = list
      root.saveState()
      root.flash("Removed bookmark: " + (removed.name || "location"))
      return
    }
    var entry = s ? {
      name: s.name,
      sub: s.sub || "",
      lon: s.lon, lat: s.lat,
      alt: s.frame ? Earth.altitudeToFrame(s.frame.radius, globe.tanHalfFov, globe.minAltitude, 26000) : globe.altitude,
      kind: s.kind !== undefined ? s.kind : 11,
      country: s.country !== undefined ? s.country : -1,
      tz: s.tz || "",
      pop: s.pop || 0, elev: s.elev || 0,
      pitch: globe.pitch, heading: globe.heading,
      frame: s.frame || null
    } : {
      name: root.pointerCountry || ("View " + Earth.coord(globe.centerLat, globe.centerLon, 1)),
      sub: Earth.altitude(globe.altitude) + (globe.pitch > 1 ? " · " + Math.round(globe.pitch) + "° tilt" : ""),
      lon: globe.centerLon, lat: globe.centerLat,
      alt: globe.altitude,
      kind: 11, country: -1, tz: "",
      pitch: globe.pitch, heading: globe.heading
    }
    list.unshift(entry)
    root.bookmarks = list.slice(0, 40)
    root.saveState()
    root.flash("Bookmarked " + entry.name)
  }

  function selectPlace(place, fly) {
    root.selection = place
    root.localTime = ""
    globe.selectedTid = (place && place.kind === 0 && place.country >= 0) ? (gaz.countries[place.country].tid || 0) : 0
    if (place && place.tz) refreshClock()
    root.weather = null
    root.weatherKey = ""
    root.enrichData = null
    root.enrichKey = ""
    if (place) {
      weatherDelay.restart()
      enrichDelay.restart()
      recordRecent(place)
      prefetchCountryCities(place)
    } else {
      weatherDelay.stop()
      enrichDelay.stop()
    }
    if (place && fly) flyToPlace(place)
    if (place) beatTimer.restart()
  }

  function flyToPlace(place) {
    if (!place) return
    if (place.alt !== undefined && isFinite(place.alt) && place.alt > 0 && !place.frame) {
      globe.flyTo(place.lon, place.lat, place.alt, undefined, place.pitch, place.heading)
      return
    }
    var f = place.frame
    if (f) globe.flyToFrame(f.lon, f.lat, f.radius, undefined, place.pitch, place.heading)
    else globe.flyToFrame(place.lon, place.lat, place.radius > 0 ? place.radius : defaultRadius(place), undefined, place.pitch, place.heading)
  }

  function defaultRadius(place) {
    switch (place.kind) {
    case 2: case 3:
      if (place.pop && place.pop < 25000) return 0.14
      return 0.35 + Math.min(0.65, (place.pop || 0) / 3e7)
    case 8: return 0.35
    case 10: return 0.25
    case 12: case 13: return 0.10
    default: return 0.55
    }
  }

  function choose(row) {
    if (!row) return
    if (row.online) { root.searchOnline(searchField.text); return }
    if (row.coordHit) {
      root.selectPlace(row, true)
      root.clearSearch()
      return
    }
    root.selectPlace(row, true)
    root.clearSearch()
  }

  function chooseQuick(row) {
    if (!row) return
    root.quickOpen = false
    if (row.group === strings.t("saved.home")) {
      root.goHome(true)
      root.selectPlace(null, false)
      return
    }
    root.selectPlace(row, true)
  }

  function clearSearch() {
    searchField.text = ""
    root.results = []
    root.onlineResults = null
    root.searchingOnline = false
    root.quickOpen = false
  }

  function openPinOrFeature(info, lon, lat, pinMode) {
    if (!pinMode) {
      if (info && info.nearestPlace) { root.selectPlace(info.nearestPlace, false); return }
      if (info && info.waterOrRegion) { root.selectPlace(info.waterOrRegion, false); return }
      root.selectPlace(null, false)
      return
    }
    var ci = gaz.countryIndexForTid(gaz.tidAt(lon, lat))
    var country = ci >= 0 ? gaz.countries[ci] : null
    var title = country ? country.name : (info && info.waterOrRegion ? info.waterOrRegion.name : "Ocean / Coordinate")
    var subBits = []
    if (info && info.nearestPlace && info.nearestPlace.name !== title) subBits.push("Near " + info.nearestPlace.name)
    else if (info && info.nearestCity && info.nearestCity.name !== title) subBits.push(info.cityDistKm + " km from " + info.nearestCity.name)
    if (info && info.waterOrRegion && info.waterOrRegion.name !== title) subBits.push(info.waterOrRegion.name)
    root.selectPlace({
      i: -1, kind: 11, pinMode: true,
      name: Earth.coord(lat, lon, 3),
      sub: (title ? title + (subBits.length ? " · " : "") : "") + subBits.join(" · "),
      lon: lon, lat: lat, country: ci,
      tz: country ? country.capTz : (info && info.nearestCity ? info.nearestCity.tz : ""),
      pop: 0, elev: 0, frame: null, radius: 0.45
    }, false)
  }

  // ---------------------------------------------------------------- explore & antipode
  function exploreNext() {
    var list = gaz.wonders || []
    if (!list.length) return
    root.wonderIndex = (root.wonderIndex + 1 + Math.floor(Math.random() * Math.max(1, list.length - 1))) % list.length
    var w = list[root.wonderIndex]
    var place = {
      i: -1, kind: 8, wonder: true, wonderCat: w.cat || "Wonder",
      name: w.name, sub: w.sub, lon: w.lon, lat: w.lat,
      alt: w.alt || 480, pitch: w.pitch || 45, heading: w.heading || 0,
      elev: w.elev || 0, pop: 0, country: w.country !== undefined ? w.country : -1,
      tz: "", frame: null, radius: 0.4
    }
    root.selectPlace(place, true)
    root.flash("Exploring: " + w.name)
  }

  function goAntipode() {
    var p = root.focusPoint()
    var anti = Earth.antipode(p.lon, p.lat)
    globe.flyTo(anti.lon, anti.lat, Math.max(globe.altitude, 3200), 1500, 0, 0)
    gaz.whatsHere(anti.lon, anti.lat, 3.5, true, function(info, lon, lat, pinMode) {
      root.openPinOrFeature(info, lon, lat, pinMode)
    })
    root.flash("Antipode · " + Earth.coord(anti.lat, anti.lon, 2))
  }

  function flyCoordsSpec(spec) {
    var parts = String(spec || "").split(",").map(function(x) { return Number(x.trim()) })
    if (parts.length < 2 || !isFinite(parts[0]) || !isFinite(parts[1])) return "err:lat,lon"
    var lat = Earth.clamp(parts[0], -89, 89)
    var lon = Earth.wrapLon(parts[1])
    var alt = parts.length >= 3 && isFinite(parts[2]) ? parts[2] : 1800
    var pitch = parts.length >= 4 && isFinite(parts[3]) ? parts[3] : 0
    var heading = parts.length >= 5 && isFinite(parts[4]) ? parts[4] : 0
    globe.flyTo(lon, lat, alt, 1200, pitch, heading)
    return "ok"
  }

  function statusJson() {
    var active = []
    for (var k in root.prefs) if (root.prefs[k]) active.push(k)
    return JSON.stringify({
      lon: Number(globe.centerLon.toFixed(4)),
      lat: Number(globe.centerLat.toFixed(4)),
      altKm: Math.round(globe.altitude),
      heading: Math.round(globe.heading),
      pitch: Math.round(globe.pitch),
      selection: root.selection ? root.selection.name : null,
      layers: active
    })
  }

  // ---------------------------------------------------------------- online search
  function searchOnline(q) {
    q = String(q || "").trim()
    if (!q || root.searchingOnline) return
    root.searchingOnline = true
    root.onlineQuery = q
    root.onlineResults = []
    nominatim.command = ["curl", "-sS", "--max-time", "10", "-A", "OmaEarth/3.0 (Omarchy shell plugin; https://github.com/L0nE-F0x/omarchy-omaearth)",
      "-G", "https://nominatim.openstreetmap.org/search",
      "--data-urlencode", "q=" + q, "-d", "format=jsonv2", "-d", "limit=8", "-d", "accept-language=en"]
    nominatim.running = true
  }

  Process {
    id: nominatim
    stdout: StdioCollector {
      onStreamFinished: {
        var items = []
        try {
          var arr = JSON.parse(text)
          for (var i = 0; i < arr.length; i++) {
            var r = arr[i]
            var lat = Number(r.lat), lon = Number(r.lon)
            if (!isFinite(lat) || !isFinite(lon)) continue
            var parts = Earth.sanitizeText(r.display_name, 300).split(", ")
            var name = Earth.sanitizeText(r.name || parts[0], 120)
            var bb = (r.boundingbox || []).map(Number)
            var radius = 0.05
            if (bb.length === 4 && bb.every(isFinite)) radius = Math.max(0.01, Earth.angularDistance(lon, lat, bb[3], bb[1]))
            var type = Earth.sanitizeText(String(r.addresstype || r.type || r.category || "place").replace(/_/g, " "), 40)
            var cat = String(r.category || "")
            var kindBonus = (cat === "place" || cat === "natural" || cat === "boundary" || cat === "tourism" || cat === "waterway") ? 0.25
                          : ((cat === "amenity" || cat === "shop" || cat === "building" || cat === "highway" || cat === "office") ? -0.15 : 0)
            var km = Earth.angularDistance(globe.centerLon, globe.centerLat, lon, lat) * Earth.D * Earth.EARTH_KM
            var score = Number(r.importance || 0) + kindBonus + 0.35 * Math.exp(-km / 1500)
            items.push({
              score: score,
              i: -1, kind: -1, online: false, web: true, name: name,
              sub: (type.charAt(0).toUpperCase() + type.slice(1)) + " · " + parts.slice(1).slice(-3).join(", "),
              lon: lon, lat: lat, radius: radius, frame: null, pop: 0, elev: 0, tz: "", country: -1
            })
          }
        } catch (e) {
          console.warn("OmaEarth: online search failed:", e)
        }
        items.sort(function(a, b) { return b.score - a.score })
        root.searchingOnline = false
        if (root.onlineQuery === searchField.text.trim()) {
          root.onlineResults = items
          root.resultIndex = 0
        }
      }
    }
    onExited: function(code) {
      if (code !== 0) {
        root.searchingOnline = false
        root.flash("Online search failed (offline?)")
      }
    }
  }

  // ---------------------------------------------------------------- clock
  function refreshClock() {
    var tz = root.selection ? root.selection.tz : ""
    if (!tz) { root.localTime = ""; return }
    clockProc.environment = ({ TZ: tz })
    clockProc.running = true
  }
  Process {
    id: clockProc
    command: ["date", "+%H:%M · %a %d %b · UTC%:z"]
    stdout: StdioCollector { onStreamFinished: root.localTime = Earth.sanitizeText(text, 64).replace("UTC+00:00", "UTC") }
  }
  Timer {
    interval: 20000
    repeat: true
    running: root.active && !!root.selection && !!root.selection.tz
    onTriggered: root.refreshClock()
  }
  Timer {
    interval: 15000
    repeat: true
    running: root.active
    onTriggered: root.liveClockMs = Date.now()
  }

  // ---------------------------------------------------------------- actions
  function flash(msg) {
    root.toast = Earth.sanitizeText(msg, 120)
    toastTimer.restart()
  }
  Timer { id: toastTimer; interval: 2000; onTriggered: root.toast = "" }

  function focusPoint() {
    if (root.selection) return { lat: root.selection.lat, lon: root.selection.lon }
    return { lat: globe.centerLat, lon: globe.centerLon }
  }

  function copyCoords() {
    var p = root.focusPoint()
    Quickshell.execDetached(["wl-copy", Earth.decimal(p.lat, p.lon)])
    root.flash("Copied " + Earth.decimal(p.lat, p.lon))
  }

  function openExternal(which) {
    var p = root.focusPoint()
    var alt = root.selection ? Earth.altitudeToFrame(root.selection.frame ? root.selection.frame.radius : (root.selection.radius || defaultRadius(root.selection)), globe.tanHalfFov, 0.5, 30000) : globe.altitude
    var url = ""
    if (which === "maps") url = Earth.googleMapsUrl(p.lat, p.lon, Earth.zoomFor(alt, globe.tanHalfFov) + 1)
    else if (which === "osm") url = Earth.osmUrl(p.lat, p.lon, Earth.zoomFor(alt, globe.tanHalfFov) + 1)
    else if (which === "wiki") {
      var s = root.selection
      if (root.enrichData && root.enrichData.wiki && Earth.isSafeHttpUrl(root.enrichData.wiki.url)) {
        url = root.enrichData.wiki.url
      } else {
        var c = s && s.country >= 0 && s.kind === 0 ? gaz.countries[s.country] : null
        url = Earth.wikipediaUrl(s ? s.name : (root.pointerCountry || "Earth"), c ? c.wd : "")
      }
    } else url = Earth.googleEarthUrl(p.lat, p.lon, alt)
    if (Earth.isSafeHttpUrl(url)) {
      Qt.openUrlExternally(url)
      root.closeRequested()
    }
  }

  function setHomeHere() {
    var p = root.focusPoint()
    root.homeView = { lon: p.lon, lat: p.lat, name: root.selection ? root.selection.name : "" }
    root.saveState()
    root.flash("Home set" + (root.homeView.name ? " to " + root.homeView.name : ""))
  }

  function setBasemap(key) {
    root.setPref("basemap", key)
    root.saveState()
    for (var i = 0; i < root.basemaps.length; i++) {
      if (root.basemaps[i].key === key) { root.flash("Basemap: " + root.basemaps[i].full); break }
    }
  }

  function toggleLayersOpen() {
    root.layersOpen = !root.layersOpen
    if (root.layersOpen) {
      root.liveOpen = false
      root.timeOpen = false
      root.helpOpen = false
    }
  }

  function toggleTimeOpen() {
    root.timeOpen = !root.timeOpen
    if (root.timeOpen) {
      root.liveOpen = false
      root.layersOpen = false
      root.helpOpen = false
      if (!root.prefs.sunlight) root.setPref("sunlight", true)
    } else {
      root.timePlaying = false
    }
  }

  function toggleLiveOpen() {
    root.liveOpen = !root.liveOpen
    if (root.liveOpen) {
      root.timeOpen = false
      root.layersOpen = false
      root.helpOpen = false
    }
  }

  function resetTimeMachine() {
    root.timePlaying = false
    root.timeOffsetMin = 0
    root.dayOffset = 0
  }

  // ---------------------------------------------------------------- keys
  function handleKey(event) {
    root.lastInput = Date.now()
    var ctrl = event.modifiers & Qt.ControlModifier
    var key = event.key
    if (key === Qt.Key_F1 || (!root.hasQuery && key === Qt.Key_Question)) {
      root.helpOpen = !root.helpOpen
      return true
    }
    if (key === Qt.Key_Escape) {
      if (root.helpOpen) root.helpOpen = false
      else if (root.hasQuery) root.clearSearch()
      else if (root.quickOpen) root.quickOpen = false
      else if (root.timeOpen) { root.timeOpen = false; root.timePlaying = false }
      else if (root.liveOpen) root.liveOpen = false
      else if (root.layersOpen) root.layersOpen = false
      else if (root.measure.length) root.measure = []
      else if (root.selection) root.selectPlace(null, false)
      else root.closeRequested()
      return true
    }
    if (key === Qt.Key_Return || key === Qt.Key_Enter) {
      if (ctrl && root.hasQuery) { root.searchOnline(searchField.text); return true }
      if (root.hasQuery) {
        var rows = root.resultRows
        if (rows.length) root.choose(rows[Math.min(root.resultIndex, rows.length - 1)])
        else root.pendingGoQuery = searchField.text
      } else if (root.showQuick) {
        var qrows = root.quickRows
        if (qrows.length) root.chooseQuick(qrows[Math.min(root.quickIndex, qrows.length - 1)])
      } else if (root.selection) {
        root.flyToPlace(root.selection)
      }
      return true
    }
    if (ctrl) {
      switch (key) {
      case Qt.Key_B: root.setPref("borders", !root.prefs.borders); return true
      case Qt.Key_G: root.setPref("grid", !root.prefs.grid); return true
      case Qt.Key_R: root.setPref("relief", !root.prefs.relief); return true
      case Qt.Key_L: root.setPref("sunlight", !root.prefs.sunlight); return true
      case Qt.Key_U: root.setPref("clouds", !root.prefs.clouds); return true
      case Qt.Key_Q: root.setPref("political", !root.prefs.political); return true
      case Qt.Key_N: root.setPref("labels", !root.prefs.labels); return true
      case Qt.Key_Y: root.setPref("milkyway", !root.prefs.milkyway); return true
      case Qt.Key_I: root.setPref("spin", !root.prefs.spin); root.flash(root.prefs.spin ? "Idle spin on" : "Idle spin off"); return true
      case Qt.Key_J: root.toggleLiveOpen(); return true
      case Qt.Key_T: root.toggleTimeOpen(); return true
      case Qt.Key_E: root.exploreNext(); return true
      case Qt.Key_K: root.quickOpen = !root.quickOpen; root.quickIndex = 0; return true
      case Qt.Key_S: root.toggleBookmark(); return true
      case Qt.Key_A: root.goAntipode(); return true
      case Qt.Key_H: root.goHome(true); return true
      case Qt.Key_D: root.setHomeHere(); return true
      case Qt.Key_P: root.screenshot(); return true
      case Qt.Key_O: root.openExternal("earth"); return true
      case Qt.Key_M: root.openExternal("maps"); return true
      case Qt.Key_W: root.openExternal("wiki"); return true
      case Qt.Key_Equal: case Qt.Key_Plus: globe.zoomBy(0.5); return true
      case Qt.Key_Minus: globe.zoomBy(2.0); return true
      case Qt.Key_C:
        if (!searchField.selectedText) { root.copyCoords(); return true }
        return false
      }
      return false
    }
    if (root.showResults && (key === Qt.Key_Down || key === Qt.Key_Up || key === Qt.Key_Tab || key === Qt.Key_Backtab)) {
      var n = root.resultRows.length
      if (n) root.resultIndex = (root.resultIndex + ((key === Qt.Key_Up || key === Qt.Key_Backtab) ? -1 : 1) + n) % n
      return true
    }
    if (root.showQuick && (key === Qt.Key_Down || key === Qt.Key_Up || key === Qt.Key_Tab || key === Qt.Key_Backtab)) {
      var qn = root.quickRows.length
      if (qn) root.quickIndex = (root.quickIndex + ((key === Qt.Key_Up || key === Qt.Key_Backtab) ? -1 : 1) + qn) % qn
      return true
    }
    if (event.modifiers & Qt.AltModifier) {
      if (key >= Qt.Key_1 && key <= Qt.Key_6) {
        root.setBasemap(root.basemaps[key - Qt.Key_1].key)
        return true
      }
    }
    if (!root.hasQuery) {
      if (key >= Qt.Key_1 && key <= Qt.Key_6 && !(event.modifiers & (Qt.ControlModifier | Qt.ShiftModifier))) {
        root.setBasemap(root.basemaps[key - Qt.Key_1].key)
        return true
      }
      switch (key) {
      case Qt.Key_Left: globe.panBy(-1, 0); return true
      case Qt.Key_Right: globe.panBy(1, 0); return true
      case Qt.Key_Up: globe.panBy(0, -1); return true
      case Qt.Key_Down:
        if (!root.quickOpen && root.quickRows.length && (event.modifiers & Qt.ShiftModifier)) {
          root.quickOpen = true; root.quickIndex = 0; return true
        }
        globe.panBy(0, 1); return true
      case Qt.Key_Plus: case Qt.Key_Equal: globe.zoomBy(0.5); return true
      case Qt.Key_Minus: globe.zoomBy(2.0); return true
      case Qt.Key_Home: root.goHome(true); return true
      case Qt.Key_N: globe.resetOrientation(); root.flash("North up"); return true
      }
    }
    if (key === Qt.Key_PageUp) { globe.zoomBy(0.5); return true }
    if (key === Qt.Key_PageDown) { globe.zoomBy(2.0); return true }
    return false
  }

  // ---------------------------------------------------------------- window
  Item {
    id: panel
    anchors.fill: parent

    Item {
      id: stage
      anchors.fill: parent

      GlobeView {
        id: globe
        anchors.fill: parent
        spaceColor: root.bg
        oceanDeep: Earth.mix(root.bg, root.themeBlue, root.lightTheme ? 0.16 : 0.075)
        oceanShallow: Earth.mix(root.bg, root.themeBlue, root.lightTheme ? 0.34 : 0.2)
        landLow: Earth.mix(root.bg, root.fg, root.lightTheme ? 0.06 : 0.085)
        landHigh: Earth.mix(root.bg, root.fg, root.lightTheme ? 0.3 : 0.32)
        iceColor: Earth.mix(root.bg, root.fg, root.lightTheme ? 0.02 : 0.62)
        lineColor: root.fg
        waterLine: Earth.mix(root.bg, root.themeBlue, 0.6)
        accent: root.accent
        glowColor: Earth.mix(Earth.mix(root.fg, root.themeBlue, 0.55), root.accent, 0.22)
        showBorders: root.prefs.borders
        showGrid: root.prefs.grid
        showRelief: root.prefs.relief
        showClouds: !!root.prefs.clouds
        showPolitical: !!root.prefs.political
        basemapStyle: root.prefs.basemap || "dark_base"
        tileServerPort: root.tilePort
        tilesActive: root.active
        auroraPower: feedAurora.on ? Earth.clamp(0.32 + (feedAurora.metaKp / 9.0) * 0.68, 0.3, 1.0) : 0
        cloudDrift: ((root.simUtcMs / 86400000) * 0.04) % 1
        sunlight: root.prefs.sunlight
        milkyway: !!root.prefs.milkyway
        twinkling: root.active && twinkleWindow.running
        utcMs: root.simUtcMs

        onCenterLonChanged: root.cameraChanged()
        onCenterLatChanged: root.cameraChanged()
        onAltitudeChanged: root.cameraChanged()
        onHeadingChanged: root.cameraChanged()
        onPitchChanged: root.cameraChanged()
        onWidthChanged: root.cameraChanged()
        onHeightChanged: root.cameraChanged()

        onPointerAt: function(x, y, geo) {
          root.pointerPos = { x: x, y: y }
          var mh = markers.visible && markers.slots.length ? markers.hitTest(x, y) : -1
          markers.hoveredSlot = mh
          var hit = labels.visible ? labels.hitTest(x, y) : -1
          labels.hoveredIndex = hit
          globe.idleCursor = (hit >= 0 || mh >= 0) ? Qt.PointingHandCursor : Qt.ArrowCursor
          if (!geo) {
            root.pointerText = ""
            root.pointerCountry = ""
            globe.hoverTid = 0
            return
          }
          root.pointerText = Earth.coord(geo.lat, geo.lon, 3)
          var tid = gaz.tidAt(geo.lon, geo.lat)
          globe.hoverTid = tid
          var ci = gaz.countryIndexForTid(tid)
          root.pointerCountry = ci >= 0 ? gaz.countries[ci].name : ""
        }
        onPointerLeft: {
          root.pointerPos = null
          root.pointerText = ""
          root.pointerCountry = ""
          globe.hoverTid = 0
          labels.hoveredIndex = -1
          markers.hoveredSlot = -1
        }
        onUserMoved: root.lastInput = Date.now()
        onTapped: function(x, y, geo) {
          root.lastInput = Date.now()
          root.quickOpen = false
          if ((globe.lastModifiers & Qt.ShiftModifier) && geo) {
            var m = root.measure.slice()
            m.push({ lon: geo.lon, lat: geo.lat })
            root.measure = m
            return
          }
          var mk = markers.visible && markers.slots.length ? markers.hitTest(x, y) : -1
          if (mk >= 0) {
            var sl = markers.slots[mk]
            if (sl.count > 1) {
              globe.flyTo(sl.sumLon / sl.count, sl.sumLat / sl.count, Math.max(globe.minAltitude, globe.altitude * 0.42), 550)
            } else {
              root.selectEvent(sl.item)
            }
            return
          }
          var hit = labels.visible ? labels.hitTest(x, y) : -1
          if (hit >= 0) {
            gaz.place(hit, function(item) { root.selectPlace(item, false) })
            return
          }
          if (!geo) { root.selectPlace(null, false); return }
          var ci = gaz.countryIndexForTid(gaz.tidAt(geo.lon, geo.lat))
          if (ci >= 0) {
            var place = root.countryPlace(ci)
            if (root.selection && root.selection.kind === 0 && root.selection.country === ci) root.selectPlace(null, false)
            else root.selectPlace(place, false)
          } else if (gaz.ready) {
            gaz.whatsHere(geo.lon, geo.lat, globe.zoom, false, function(info, lo, la, pm) {
              root.openPinOrFeature(info, lo, la, pm)
            })
          } else {
            root.selectPlace(null, false)
          }
        }
        onRightTapped: function(x, y, geo) {
          root.lastInput = Date.now()
          root.quickOpen = false
          if (!geo) return
          if (!gaz.ready) {
            root.openPinOrFeature(null, geo.lon, geo.lat, true)
            return
          }
          gaz.whatsHere(geo.lon, geo.lat, globe.zoom, true, function(info, lo, la, pm) {
            root.openPinOrFeature(info, lo, la, pm)
          })
        }
      }

      LabelLayer {
        id: labels
        anchors.fill: parent
        globe: globe
        visible: root.prefs.labels && gaz.ready
        maxLabels: 130
        overPhoto: root.prefs.basemap === "sat" || root.prefs.basemap === "topo" || root.prefs.basemap === "osm"
        haloColor: root.bg
        textColor: root.fg
        accent: root.accent
        waterColor: Earth.mix(root.fg, root.themeBlue, 0.6)
        obstacles: root.chromeRects
        hiddenIndex: root.selection && root.selection.kind !== 0 && root.selection.i >= 0 ? root.selection.i : -1
      }

      LinesLayer {
        id: lines
        anchors.fill: parent
        globe: globe
        accent: root.accent
        haloColor: root.bg
        obstacles: root.chromeRects
        showPlates: !!root.prefs.plates
        showCables: !!root.prefs.cables
        showTimezones: !!root.prefs.timezones
        measure: root.measure
        track: feedIss.on && feedIss.items.length && feedIss.items[0].track ? feedIss.items[0].track : []
        footprint: root.issFootprint
      }

      MarkerLayer {
        id: markers
        anchors.fill: parent
        globe: globe
        haloColor: root.bg
        items: root.liveItems
        selectedId: root.selection && root.selection.ev ? root.selection.ev.id : ""
      }

      // Pin on the selected place.
      Item {
        id: pin
        readonly property var pos: {
          var _c = globe.camera
          return root.selection ? globe.project(root.selection.lon, root.selection.lat) : null
        }
        visible: !!pos && !!root.selection && root.selection.kind !== 0
        x: pos ? pos.x : 0
        y: pos ? pos.y : 0
        function beat() {
          pulseScale.restart()
          pulseOpacity.restart()
        }
        Rectangle {
          id: pulse
          anchors.centerIn: parent
          opacity: 0
          width: 14; height: 14; radius: 7
          color: "transparent"
          border.width: 2
          border.color: root.accent
          SequentialAnimation on scale {
            id: pulseScale
            running: false
            loops: 4
            NumberAnimation { from: 1; to: 2.4; duration: Style.duration(1300); easing.type: Easing.OutCubic }
            PauseAnimation { duration: Style.duration(250) }
          }
          SequentialAnimation on opacity {
            id: pulseOpacity
            running: false
            loops: 4
            NumberAnimation { from: 0.9; to: 0; duration: Style.duration(1300); easing.type: Easing.OutCubic }
            PauseAnimation { duration: Style.duration(250) }
          }
        }
        Rectangle {
          anchors.centerIn: parent
          width: 9; height: 9; radius: 4.5
          color: root.accent
          border.width: 2
          border.color: root.bg
        }
      }
    }

    // ------------------------------------------------------------ search & saved drawer
    BorderSurface {
      id: searchCard
      x: root.margin
      y: root.margin
      width: Math.min(Style.space(430), panel.width * 0.36)
      height: searchCol.implicitHeight + Style.spacing.lg * 2
      color: root.cardColor
      borderSpec: root.cardBorder
      radius: Style.cornerRadius
      padding: Style.spacing.lg

      MouseArea { anchors.fill: parent; onClicked: searchField.forceActiveFocus() }

      Column {
        id: searchCol
        x: Style.spacing.lg
        y: Style.spacing.lg
        width: parent.width - Style.spacing.lg * 2
        spacing: Style.spacing.md

        Item {
          width: parent.width
          height: searchField.implicitHeight
          TextField {
            id: searchField
            anchors.fill: parent
            placeholderText: gaz.ready ? strings.t("search.placeholder").arg(Earth.group(gaz.count)) : strings.t("search.loading")
            focus: true
            leftPadding: Style.spacing.controlPaddingX + Style.font.body * 1.6
            rightPadding: Style.spacing.controlPaddingX + Style.space(58)
            Keys.priority: Keys.BeforeItem
            Keys.onPressed: function(event) {
              if (root.handleKey(event)) event.accepted = true
            }
            onTextChanged: {
              root.onlineResults = null
              root.searchingOnline = false
              root.resultIndex = 0
              if (text.length) root.quickOpen = false
              root.lastInput = Date.now()
              if (text.trim().length) searchDebounce.restart()
              else { searchDebounce.stop(); root.results = [] }
            }
          }
          // Magnifier glyph.
          Item {
            x: Style.spacing.controlPaddingX
            anchors.verticalCenter: parent.verticalCenter
            width: Style.font.body; height: Style.font.body
            opacity: searchField.activeFocus ? 0.9 : 0.5
            Rectangle {
              width: parent.width * 0.72; height: width; radius: width / 2
              color: "transparent"; border.width: 1.5; border.color: root.fg
            }
            Rectangle {
              x: parent.width * 0.6; y: parent.width * 0.68
              width: parent.width * 0.42; height: 1.6
              rotation: 45; transformOrigin: Item.Left
              color: root.fg
            }
          }
          // Quick actions inside search box: Clear OR Saved & World Cities drawer toggle.
          Row {
            anchors.right: parent.right
            anchors.rightMargin: Style.spacing.sm
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.xs
            Button {
              visible: root.hasQuery
              text: "×"
              fontSize: Style.font.body
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.spacing.xxs
              tooltipText: "Clear search (Esc)"
              onClicked: { root.clearSearch(); searchField.forceActiveFocus() }
            }
            Button {
              visible: !root.hasQuery
              text: root.quickOpen ? "▴" : "★"
              selected: root.quickOpen
              fontSize: Style.font.bodySmall
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.spacing.xxs
              tooltipText: "Saved, Home & World Cities (Ctrl+K)"
              onClicked: {
                root.quickOpen = !root.quickOpen
                root.quickIndex = 0
                searchField.forceActiveFocus()
              }
            }
          }
        }

        // Quick drawer (Home, Bookmarks, Elsewhen cities, Recents).
        Column {
          id: quickCol
          width: parent.width
          visible: root.showQuick
          spacing: Style.spacing.xs
          PlainText {
            text: strings.t("saved.title")
            color: root.accent
            font.pixelSize: Style.font.caption
            font.letterSpacing: 1.4
            topPadding: Style.spacing.xs
          }
          Flickable {
            width: parent.width
            height: Math.min(quickListCol.implicitHeight, panel.height * 0.48)
            contentHeight: quickListCol.implicitHeight
            clip: true
            Column {
              id: quickListCol
              width: parent.width
              spacing: 0
              Repeater {
                model: root.quickRows
                delegate: Rectangle {
                  id: qrow
                  required property var modelData
                  required property int index
                  readonly property bool current: index === root.quickIndex
                  width: quickListCol.width
                  height: qrowCol.implicitHeight + Style.spacing.sm * 2
                  color: current ? Style.selectedFill : (qrowMouse.containsMouse ? Style.hoverFill : "transparent")
                  radius: Style.cornerRadius
                  Rectangle { visible: qrow.current; width: 2; height: parent.height; color: root.accent }
                  Column {
                    id: qrowCol
                    x: Style.spacing.md
                    y: Style.spacing.sm
                    width: parent.width - Style.spacing.md * 2 - qTag.width - Style.spacing.sm
                    spacing: 1
                    PlainText {
                      width: parent.width
                      text: qrow.modelData.name || ""
                      elide: Text.ElideRight
                      color: qrow.current ? Commons.Color.menu.selectedText : root.fg
                      font.pixelSize: Style.font.bodySmall
                      font.weight: Font.DemiBold
                    }
                    PlainText {
                      visible: !!qrow.modelData.sub
                      width: parent.width
                      text: qrow.modelData.sub || ""
                      elide: Text.ElideRight
                      color: root.dim
                      font.pixelSize: Style.font.caption
                    }
                  }
                  PlainText {
                    id: qTag
                    anchors.right: parent.right
                    anchors.rightMargin: Style.spacing.md
                    anchors.verticalCenter: parent.verticalCenter
                    text: qrow.modelData.group || ""
                    color: root.faint
                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                  }
                  MouseArea {
                    id: qrowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.chooseQuick(qrow.modelData)
                  }
                }
              }
            }
          }
        }

        // Live search results.
        Column {
          id: resultsCol
          width: parent.width
          visible: root.showResults
          spacing: 0

          PlainText {
            visible: root.searchingOnline
            width: parent.width
            text: strings.t("search.onlineBusy")
            color: root.dim
            font.pixelSize: Style.font.bodySmall
            topPadding: Style.spacing.sm
            bottomPadding: Style.spacing.sm
          }
          PlainText {
            visible: !root.searchingOnline && root.onlineResults !== null && root.onlineResults.length === 0
            width: parent.width
            text: strings.t("search.onlineEmpty")
            color: root.dim
            font.pixelSize: Style.font.bodySmall
            topPadding: Style.spacing.sm
            bottomPadding: Style.spacing.sm
          }

          Repeater {
            model: root.resultRows
            delegate: Rectangle {
              id: row
              required property var modelData
              required property int index
              readonly property bool current: index === root.resultIndex
              width: resultsCol.width
              height: rowCol.implicitHeight + Style.spacing.md * 2
              color: current ? Style.selectedFill : (rowMouse.containsMouse ? Style.hoverFill : "transparent")
              radius: Style.cornerRadius

              Rectangle { visible: row.current; width: 2; height: parent.height; color: root.accent }

              Column {
                id: rowCol
                x: Style.spacing.lg
                y: Style.spacing.md
                width: parent.width - Style.spacing.lg * 2 - kindTag.width - Style.spacing.md
                spacing: Style.spacing.xxs
                PlainText {
                  width: parent.width
                  text: row.modelData.online ? row.modelData.name
                        : ((row.modelData.kind === 0 && row.modelData.country >= 0 ? Earth.flag(gaz.countries[row.modelData.country].iso2) + " " : "") + row.modelData.name)
                  elide: Text.ElideRight
                  color: row.current ? Commons.Color.menu.selectedText : (row.modelData.online ? root.dim : root.fg)
                  font.pixelSize: Style.font.body
                  font.weight: row.modelData.online ? Font.Normal : Font.DemiBold
                  font.italic: !!row.modelData.online
                }
                PlainText {
                  visible: !row.modelData.online && !!row.modelData.sub
                  width: parent.width
                  text: row.modelData.sub || ""
                  elide: Text.ElideRight
                  color: root.dim
                  font.pixelSize: Style.font.caption
                }
              }
              PlainText {
                id: kindTag
                anchors.right: parent.right
                anchors.rightMargin: Style.spacing.lg
                anchors.verticalCenter: parent.verticalCenter
                text: row.modelData.online ? "⏎" : (row.modelData.coordHit ? "PIN" : (row.modelData.web ? "WEB" : root.kindName(row.modelData.kind).toUpperCase()))
                color: root.faint
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1.2
              }
              MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.choose(row.modelData)
              }
            }
          }
        }
      }
    }

    // ------------------------------------------------------------ 3D compass rose
    CompassRose {
      id: compass
      globe: globe
      cardColor: root.cardColor
      cardBorder: root.cardBorder
      fg: root.fg
      accent: root.accent
      x: infoCard.visible ? (infoCard.x - width - Style.spacing.md) : (panel.width - width - root.margin)
      y: root.margin
    }

    // ------------------------------------------------------------ info card
    BorderSurface {
      id: infoCard
      visible: !!root.selection
      width: Math.min(Style.space(395), panel.width * 0.33)
      readonly property real maxH: Math.max(Style.space(220), panel.height - toggleRow.height - basemapRow.height - hintText.height - root.margin * 3 - Style.spacing.xl * 2)
      height: Math.min(infoCol.implicitHeight + Style.spacing.panelPadding * 2, maxH)
      x: panel.width - width - root.margin
      y: root.margin
      color: root.cardColor
      borderSpec: root.cardBorder
      radius: Style.cornerRadius
      opacity: visible ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }

      MouseArea { anchors.fill: parent; onClicked: searchField.forceActiveFocus() }

      Flickable {
        anchors.fill: parent
        anchors.margins: Style.spacing.panelPadding
        contentWidth: width
        contentHeight: infoCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
          id: infoCol
          width: parent.width
          spacing: Style.spacing.md

          readonly property var sel: root.selection
          readonly property var country: sel && sel.country >= 0 ? gaz.countries[sel.country] : null

          Item {
            width: parent.width
            height: Math.max(tagText.implicitHeight, closeCardBtn.implicitHeight)
            PlainText {
              id: tagText
              width: parent.width - closeCardBtn.width - Style.spacing.sm
              anchors.verticalCenter: parent.verticalCenter
              text: root.selectionTag()
              color: root.accent
              font.pixelSize: Style.font.caption
              font.letterSpacing: 1.6
              elide: Text.ElideRight
            }
            Button {
              id: closeCardBtn
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              text: "×"
              fontSize: Style.font.bodySmall
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.spacing.xxs
              tooltipText: "Clear selection (Esc)"
              onClicked: root.selectPlace(null, false)
            }
          }

          PlainText {
            width: parent.width
            text: infoCol.sel ? infoCol.sel.name : ""
            color: root.fg
            font.pixelSize: Style.font.display
            font.weight: Font.DemiBold
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
          }
          PlainText {
            width: parent.width
            visible: text.length > 0
            text: root.selectionSubtitle()
            color: root.dim
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.Wrap
          }

          Rectangle { width: parent.width; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12) }

          Grid {
            width: parent.width
            columns: 2
            columnSpacing: Style.spacing.lg
            rowSpacing: Style.spacing.xs
            Repeater {
              model: root.selectionFacts()
              delegate: PlainText {
                required property var modelData
                required property int index
                width: index % 2 === 0 ? Style.space(94) : infoCol.width - Style.space(94) - Style.spacing.lg
                text: modelData
                color: index % 2 === 0 ? root.faint : root.fg
                font.pixelSize: Style.font.bodySmall
                font.letterSpacing: index % 2 === 0 ? 0.8 : 0
                wrapMode: index % 2 === 0 ? Text.NoWrap : Text.Wrap
              }
            }
          }

          // Weather, AQI, Sunrise/Sunset & 4-day forecast.
          Column {
            visible: !!root.weather
            width: parent.width
            spacing: Style.spacing.sm
            Rectangle { width: parent.width; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.08) }
            Row {
              width: parent.width
              spacing: Style.spacing.md
              WeatherMark {
                anchors.verticalCenter: parent.verticalCenter
                implicitWidth: 18; implicitHeight: 18
                kind: root.weather ? Earth.weatherKind(root.weather.code, !root.weather.isDay) : "sun"
                foreground: root.fg
              }
              PlainText {
                width: parent.width - 18 - Style.spacing.md
                anchors.verticalCenter: parent.verticalCenter
                text: root.weatherLine()
                color: root.fg
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.Wrap
              }
            }
            PlainText {
              visible: text.length > 0
              width: parent.width
              text: root.weatherDetailLine()
              color: root.dim
              font.pixelSize: Style.font.caption
              wrapMode: Text.Wrap
            }
            Row {
              visible: !!(root.weather && root.weather.days && root.weather.days.length > 1)
              width: parent.width
              spacing: Style.spacing.sm
              Repeater {
                model: root.weather && root.weather.days ? root.weather.days : []
                delegate: Rectangle {
                  required property var modelData
                  required property int index
                  width: (infoCol.width - Style.spacing.sm * 3) / 4
                  height: fcCol.implicitHeight + Style.spacing.xs * 2
                  color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.04)
                  radius: Style.cornerRadius
                  Column {
                    id: fcCol
                    anchors.centerIn: parent
                    spacing: 2
                    PlainText {
                      anchors.horizontalCenter: parent.horizontalCenter
                      text: index === 0 ? "Today" : (modelData.date ? modelData.date.slice(5) : "")
                      color: root.dim
                      font.pixelSize: Math.max(9, Style.font.caption - 1)
                    }
                    WeatherMark {
                      anchors.horizontalCenter: parent.horizontalCenter
                      implicitWidth: 13; implicitHeight: 13
                      kind: Earth.weatherKind(modelData.code, false)
                      foreground: root.fg
                    }
                    PlainText {
                      anchors.horizontalCenter: parent.horizontalCenter
                      text: (modelData.max !== null ? Math.round(modelData.max) + "°" : "—") + "/" + (modelData.min !== null ? Math.round(modelData.min) + "°" : "—")
                      color: root.fg
                      font.pixelSize: Math.max(9, Style.font.caption - 1)
                    }
                  }
                }
              }
            }
          }

          // Marine swell & sea surface temperature (when coastal or marine).
          Column {
            visible: !!(root.enrichData && root.enrichData.marine)
            width: parent.width
            spacing: Style.spacing.xs
            Rectangle { width: parent.width; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.08) }
            PlainText {
              width: parent.width
              wrapMode: Text.Wrap
              text: root.marineLine()
              color: Earth.mix(root.fg, root.themeBlue, 0.45)
              font.pixelSize: Style.font.caption
            }
          }

          // Encyclopedia card (Wikipedia summary & proxied thumbnail).
          Column {
            visible: !!(root.enrichData && root.enrichData.wiki)
            width: parent.width
            spacing: Style.spacing.xs
            Rectangle { width: parent.width; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.08) }
            PlainText {
              text: "ENCYCLOPEDIA"
              color: root.faint
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              font.letterSpacing: 1.0
            }
            Row {
              width: parent.width
              spacing: Style.spacing.md
              Rectangle {
                id: wikiThumbBox
                readonly property string thumbSrc: (root.enrichData && root.enrichData.wiki && root.enrichData.wiki.thumb && root.tilePort > 0)
                  ? ("http://127.0.0.1:" + root.tilePort + "/thumb?u=" + encodeURIComponent(root.enrichData.wiki.thumb))
                  : ""
                visible: thumbSrc.length > 0 && wikiThumbImg.status !== Image.Error
                width: visible ? Style.space(76) : 0
                height: Style.space(76)
                radius: Style.cornerRadius
                color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)
                clip: true
                Image {
                  id: wikiThumbImg
                  anchors.fill: parent
                  fillMode: Image.PreserveAspectCrop
                  asynchronous: true
                  cache: true
                  source: wikiThumbBox.thumbSrc
                }
              }
              Column {
                width: parent.width - (wikiThumbBox.visible ? wikiThumbBox.width + Style.spacing.md : 0)
                spacing: Style.spacing.xxs
                PlainText {
                  width: parent.width
                  text: root.enrichData && root.enrichData.wiki ? root.enrichData.wiki.title : ""
                  color: root.fg
                  font.pixelSize: Style.font.bodySmall
                  font.weight: Font.DemiBold
                  elide: Text.ElideRight
                }
                PlainText {
                  visible: text.length > 0
                  width: parent.width
                  text: root.enrichData && root.enrichData.wiki ? root.enrichData.wiki.desc : ""
                  color: root.accent
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
                  elide: Text.ElideRight
                }
                PlainText {
                  width: parent.width
                  text: root.enrichData && root.enrichData.wiki ? root.enrichData.wiki.extract : ""
                  color: root.dim
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.Wrap
                  maximumLineCount: 5
                  elide: Text.ElideRight
                }
              }
            }
          }

          // Nearby geotagged Wikipedia landmarks.
          Column {
            visible: !!(root.enrichData && root.enrichData.nearby && root.enrichData.nearby.length > 0)
            width: parent.width
            spacing: Style.spacing.xs
            PlainText {
              text: "NEARBY"
              color: root.faint
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              font.letterSpacing: 1.0
            }
            Flow {
              width: parent.width
              spacing: Style.spacing.xs
              Repeater {
                model: root.enrichData && root.enrichData.nearby ? root.enrichData.nearby : []
                delegate: Button {
                  required property var modelData
                  readonly property string distLabel: modelData.distM >= 1000
                    ? ((modelData.distM / 1000).toFixed(1) + " km")
                    : (modelData.distM + " m")
                  text: modelData.title + " · " + distLabel
                  bordered: true
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.sm
                  verticalPadding: Style.spacing.xxs
                  onClicked: root.selectPlace({
                    i: -1, kind: 11, name: modelData.title,
                    sub: distLabel + " nearby",
                    lon: modelData.lon, lat: modelData.lat,
                    country: infoCol.sel ? infoCol.sel.country : -1,
                    tz: infoCol.sel ? infoCol.sel.tz : "",
                    pop: 0, elev: 0, frame: null, radius: 0.08
                  }, true)
                }
              }
            }
          }

          // Linked Places (Top Peak, Major Cities, Bordering Neighbors) for countries.
          Column {
            visible: infoCol.sel && infoCol.sel.kind === 0 && !!infoCol.country && (root.countryTopCities().length > 0 || root.countryNeighbors().length > 0 || !!infoCol.country.topPeak)
            width: parent.width
            spacing: Style.spacing.xs
            Rectangle { width: parent.width; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.08) }
            PlainText {
              visible: !!(infoCol.country && infoCol.country.topPeak)
              text: "HIGHEST PEAK"
              color: root.faint
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              font.letterSpacing: 1.0
            }
            Button {
              visible: !!(infoCol.country && infoCol.country.topPeak)
              text: infoCol.country && infoCol.country.topPeak ? ("▲ " + infoCol.country.topPeak[1] + " · " + Earth.group(infoCol.country.topPeak[2]) + " m") : ""
              bordered: true
              fontSize: Style.font.caption
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.spacing.xxs
              onClicked: {
                if (infoCol.country && infoCol.country.topPeak) {
                  gaz.place(infoCol.country.topPeak[0], function(item) { root.selectPlace(item, true) })
                }
              }
            }
            PlainText {
              visible: root.countryTopCities().length > 0
              text: "MAJOR CITIES"
              color: root.faint
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              font.letterSpacing: 1.0
            }
            Flow {
              visible: root.countryTopCities().length > 0
              width: parent.width
              spacing: Style.spacing.xs
              Repeater {
                model: root.countryTopCities()
                delegate: Button {
                  required property int modelData
                  text: "● " + (root.cityChipName(modelData))
                  bordered: true
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.sm
                  verticalPadding: Style.spacing.xxs
                  onClicked: gaz.place(modelData, function(item) { root.selectPlace(item, true) })
                }
              }
            }
            PlainText {
              visible: root.countryNeighbors().length > 0
              text: "BORDERS"
              color: root.faint
              font.pixelSize: Math.max(9, Style.font.caption - 1)
              font.letterSpacing: 1.0
            }
            Flow {
              visible: root.countryNeighbors().length > 0
              width: parent.width
              spacing: Style.spacing.xs
              Repeater {
                model: root.countryNeighbors()
                delegate: Button {
                  required property int modelData
                  readonly property var nc: gaz.countries[modelData]
                  text: nc ? ((Earth.flag(nc.iso2) ? Earth.flag(nc.iso2) + " " : "") + nc.name) : ""
                  bordered: true
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.sm
                  verticalPadding: Style.spacing.xxs
                  onClicked: {
                    var pl = root.countryPlace(modelData)
                    if (pl) root.selectPlace(pl, true)
                  }
                }
              }
            }
          }

          Rectangle { width: parent.width; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12) }

          Flow {
            width: parent.width
            spacing: Style.spacing.xs
            Button { text: "Fly to"; bordered: true; fontSize: Style.font.caption; tooltipText: "Enter"; onClicked: root.flyToPlace(root.selection) }
            Button {
              text: root.isBookmarked(root.selection) >= 0 ? "★ Saved" : "☆ Save"
              selected: root.isBookmarked(root.selection) >= 0
              bordered: true
              fontSize: Style.font.caption
              tooltipText: "Ctrl+S · bookmark"
              onClicked: root.toggleBookmark()
            }
            Button { text: "Antipode"; bordered: true; fontSize: Style.font.caption; tooltipText: "Ctrl+A · opposite side of Earth"; onClicked: root.goAntipode() }
            Button { text: "Copy"; bordered: true; fontSize: Style.font.caption; tooltipText: "Ctrl+C · copy coordinates"; onClicked: root.copyCoords() }
            Button { text: "Earth"; bordered: true; fontSize: Style.font.caption; tooltipText: "Ctrl+O · Google Earth"; onClicked: root.openExternal("earth") }
            Button { text: "Maps"; bordered: true; fontSize: Style.font.caption; tooltipText: "Ctrl+M · Google Maps"; onClicked: root.openExternal("maps") }
            Button { text: "OSM"; bordered: true; fontSize: Style.font.caption; tooltipText: "OpenStreetMap"; onClicked: root.openExternal("osm") }
            Button { text: "Wiki"; bordered: true; fontSize: Style.font.caption; tooltipText: "Ctrl+W · Wikipedia"; onClicked: root.openExternal("wiki") }
            Button {
              visible: !!(root.selection && root.selection.ev && Earth.isSafeHttpUrl(root.selection.ev.url))
              text: "Source"
              bordered: true
              fontSize: Style.font.caption
              tooltipText: root.selection && root.selection.ev ? Earth.sanitizeText(root.selection.ev.source, 60) : ""
              onClicked: {
                if (Earth.isSafeHttpUrl(root.selection.ev.url)) {
                  Qt.openUrlExternally(root.selection.ev.url)
                  root.closeRequested()
                }
              }
            }
          }
        }
      }
    }

    // ------------------------------------------------------------ status line + dynamic scale bar
    Row {
      id: statusRow
      x: root.margin
      y: panel.height - height - root.margin
      spacing: Style.spacing.lg
      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        text: strings.t("app.name")
        color: root.accent
        font.pixelSize: Style.font.caption
        style: Text.Outline
        styleColor: root.bg
        font.letterSpacing: 3
        font.weight: Font.DemiBold
      }
      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        text: "ALT " + Earth.altitude(globe.altitude)
        color: root.dim
        font.pixelSize: Style.font.caption
        style: Text.Outline
        styleColor: root.bg
        font.letterSpacing: 1
      }
      // Dynamic scale bar
      Row {
        id: scaleBarWrap
        readonly property var spec: Earth.scaleBarSpec(globe.camera)
        visible: !!spec
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.spacing.xs
        Item {
          anchors.verticalCenter: parent.verticalCenter
          width: scaleBarWrap.spec ? scaleBarWrap.spec.px : 60
          height: 8
          Rectangle { x: 0; y: 0; width: 1; height: 7; color: root.dim }
          Rectangle { x: parent.width - 1; y: 0; width: 1; height: 7; color: root.dim }
          Rectangle { x: 0; y: 6; width: parent.width; height: 1.5; color: root.dim }
        }
        PlainText {
          anchors.verticalCenter: parent.verticalCenter
          text: scaleBarWrap.spec ? scaleBarWrap.spec.label : ""
          color: root.dim
          font.pixelSize: Style.font.caption
          style: Text.Outline
          styleColor: root.bg
        }
      }
      PlainText {
        visible: globe.pitch > 1 || Math.abs(globe.heading) > 1
        anchors.verticalCenter: parent.verticalCenter
        text: "3D " + Math.round(globe.pitch) + "° · HDG " + Math.round(((globe.heading % 360) + 360) % 360) + "°"
        color: root.accent
        font.pixelSize: Style.font.caption
        style: Text.Outline
        styleColor: root.bg
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: globe.resetOrientation()
        }
      }
      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        text: root.pointerText ? root.pointerText + (root.pointerCountry ? "  ·  " + root.pointerCountry : "")
                               : Earth.coord(globe.centerLat, globe.centerLon, 2)
        color: root.pointerText ? root.fg : root.faint
        font.pixelSize: Style.font.caption
        style: Text.Outline
        styleColor: root.bg
      }
      PlainText {
        anchors.verticalCenter: parent.verticalCenter
        visible: !gaz.ready || !globe.fullyLoaded || !!gaz.error
        text: gaz.error ? gaz.error : "loading…"
        color: gaz.error ? Commons.Color.urgent : root.faint
        font.pixelSize: Style.font.caption
        style: Text.Outline
        styleColor: root.bg
      }
    }

    // ------------------------------------------------------------ bottom toggle bar & basemap strip
    Row {
      id: toggleRow
      x: panel.width - width - root.margin
      y: panel.height - height - root.margin
      spacing: Style.spacing.xs
      Button {
        text: "Layers"
        selected: root.layersOpen
        bordered: true
        fontSize: Style.font.caption
        horizontalPadding: Style.spacing.sm
        tooltipText: "Globe & Atlas vector layers"
        onClicked: { root.toggleLayersOpen(); searchField.forceActiveFocus() }
      }
      Button {
        text: "Sun"
        selected: !!root.prefs.sunlight
        bordered: true
        fontSize: Style.font.caption
        horizontalPadding: Style.spacing.sm
        tooltipText: "Ctrl+L · real day/night"
        onClicked: { root.setPref("sunlight", !root.prefs.sunlight); searchField.forceActiveFocus() }
      }
      Button {
        text: "Clouds"
        selected: !!root.prefs.clouds
        bordered: true
        fontSize: Style.font.caption
        horizontalPadding: Style.spacing.sm
        tooltipText: "Ctrl+U · cloud deck"
        onClicked: { root.setPref("clouds", !root.prefs.clouds); searchField.forceActiveFocus() }
      }
      Button {
        text: "Live" + (root.liveCount ? " · " + root.liveCount : "")
        selected: root.liveOpen
        bordered: true
        fontSize: Style.font.caption
        horizontalPadding: Style.spacing.sm
        tooltipText: "Ctrl+J · live global feeds"
        onClicked: { root.toggleLiveOpen(); searchField.forceActiveFocus() }
      }
      Button {
        text: root.timeOffsetMin !== 0 || root.dayOffset !== 0 ? "Time*" : "Time"
        selected: root.timeOpen
        bordered: true
        fontSize: Style.font.caption
        horizontalPadding: Style.spacing.sm
        tooltipText: "Ctrl+T · solar time machine"
        onClicked: { root.toggleTimeOpen(); searchField.forceActiveFocus() }
      }
      Button {
        text: "Explore"
        bordered: true
        fontSize: Style.font.caption
        horizontalPadding: Style.spacing.sm
        tooltipText: "Ctrl+E · fly to a curated wonder"
        onClicked: { root.exploreNext(); searchField.forceActiveFocus() }
      }
      Button {
        text: "Home"
        bordered: true
        fontSize: Style.font.caption
        horizontalPadding: Style.spacing.sm
        tooltipText: "Ctrl+H · Ctrl+D sets home here"
        onClicked: { root.goHome(true); searchField.forceActiveFocus() }
      }
      Button {
        text: "?"
        selected: root.helpOpen
        bordered: true
        fontSize: Style.font.caption
        horizontalPadding: Style.spacing.sm
        tooltipText: "Shortcuts & controls (? or F1)"
        onClicked: { root.helpOpen = !root.helpOpen; searchField.forceActiveFocus() }
      }
    }

    Row {
      id: basemapRow
      x: panel.width - width - root.margin
      y: toggleRow.y - height - Style.spacing.xs
      spacing: Style.spacing.xs
      Repeater {
        model: root.basemaps
        delegate: Button {
          required property var modelData
          required property int index
          text: modelData.label
          selected: (root.prefs.basemap || "dark_base") === modelData.key
          bordered: true
          fontSize: Style.font.caption
          horizontalPadding: Style.spacing.sm
          verticalPadding: Style.spacing.xxs
          tooltipText: modelData.full + " (Alt+" + (index + 1) + ")"
          onClicked: { root.setBasemap(modelData.key); searchField.forceActiveFocus() }
        }
      }
    }

    PlainText {
      id: hintText
      x: panel.width - width - root.margin
      y: basemapRow.y - height - Style.spacing.sm
      text: strings.t("hint.bar")
      color: root.faint
      style: Text.Outline
      styleColor: root.bg
      font.pixelSize: Style.font.caption
    }

    // ------------------------------------------------------------ atlas layers drawer
    BorderSurface {
      id: layersCard
      visible: root.layersOpen
      width: Math.min(Style.space(370), panel.width * 0.34)
      height: layersCol.implicitHeight + Style.spacing.lg * 2
      x: panel.width - width - root.margin
      y: hintText.y - height - Style.spacing.md
      color: root.cardColor
      borderSpec: root.cardBorder
      radius: Style.cornerRadius
      opacity: visible ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      MouseArea { anchors.fill: parent; onClicked: searchField.forceActiveFocus() }
      Column {
        id: layersCol
        x: Style.spacing.lg
        y: Style.spacing.lg
        width: parent.width - Style.spacing.lg * 2
        spacing: Style.spacing.sm
        PlainText {
          text: strings.t("layers.title")
          color: root.accent
          font.pixelSize: Style.font.caption
          font.letterSpacing: 1.6
        }
        PlainText {
          text: "MAP FEATURES"
          color: root.faint
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          font.letterSpacing: 1.0
        }
        Flow {
          width: parent.width
          spacing: Style.spacing.xs
          Repeater {
            model: [
              { key: "borders", label: "Borders", hint: "Ctrl+B · country & state borders" },
              { key: "labels", label: "Place labels", hint: "Ctrl+N · cities, peaks, islands" },
              { key: "infra", label: "Airports & ports", hint: "Show airports & seaports" },
              { key: "relief", label: "Relief", hint: "Ctrl+R · hillshade relief" },
              { key: "grid", label: "Graticule", hint: "Ctrl+G · lat/lon grid" }
            ]
            delegate: Button {
              required property var modelData
              text: modelData.label
              selected: !!root.prefs[modelData.key]
              bordered: true
              fontSize: Style.font.caption
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.spacing.xxs
              tooltipText: modelData.hint
              onClicked: { root.setPref(modelData.key, !root.prefs[modelData.key]); root.requestLabels(true); searchField.forceActiveFocus() }
            }
          }
        }
        Rectangle { width: parent.width; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.08) }
        PlainText {
          text: "GEOPHYSICS & GLOBAL INFRASTRUCTURE"
          color: root.faint
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          font.letterSpacing: 1.0
        }
        Flow {
          width: parent.width
          spacing: Style.spacing.xs
          Repeater {
            model: [
              { key: "plates", label: "Tectonic plates", hint: "PB2002 plate boundaries" },
              { key: "cables", label: "Submarine cables", hint: "TeleGeography fiber cables" },
              { key: "timezones", label: "UTC zones", hint: "World time zone stripes" },
              { key: "political", label: "Political atlas", hint: "Ctrl+Q · 7-color country map" }
            ]
            delegate: Button {
              required property var modelData
              text: modelData.label
              selected: !!root.prefs[modelData.key]
              bordered: true
              fontSize: Style.font.caption
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.spacing.xxs
              tooltipText: modelData.hint
              onClicked: { root.setPref(modelData.key, !root.prefs[modelData.key]); searchField.forceActiveFocus() }
            }
          }
        }
        Rectangle { width: parent.width; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.08) }
        PlainText {
          text: "SKY & MOTION"
          color: root.faint
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          font.letterSpacing: 1.0
        }
        Flow {
          width: parent.width
          spacing: Style.spacing.xs
          Repeater {
            model: [
              { key: "sunlight", label: "Day/Night", hint: "Ctrl+L · real solar terminator" },
              { key: "clouds", label: "Clouds", hint: "Ctrl+U · global cloud cover" },
              { key: "milkyway", label: "Milky Way", hint: "Ctrl+Y · galactic band" },
              { key: "spin", label: "Idle spin", hint: "Ctrl+I · slow rotation when idle" }
            ]
            delegate: Button {
              required property var modelData
              text: modelData.label
              selected: !!root.prefs[modelData.key]
              bordered: true
              fontSize: Style.font.caption
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.spacing.xxs
              tooltipText: modelData.hint
              onClicked: { root.setPref(modelData.key, !root.prefs[modelData.key]); searchField.forceActiveFocus() }
            }
          }
        }
      }
    }

    // ------------------------------------------------------------ live layers card
    BorderSurface {
      id: liveCard
      visible: root.liveOpen
      width: Math.min(Style.space(390), panel.width * 0.34)
      readonly property real maxH: Math.max(Style.space(220), hintText.y - root.margin * 2 - Style.spacing.md)
      height: Math.min(liveCol.implicitHeight + Style.spacing.lg * 2, maxH)
      x: panel.width - width - root.margin
      y: hintText.y - height - Style.spacing.md
      color: root.cardColor
      borderSpec: root.cardBorder
      radius: Style.cornerRadius
      opacity: visible ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      MouseArea { anchors.fill: parent; onClicked: searchField.forceActiveFocus() }
      Flickable {
        anchors.fill: parent
        anchors.margins: Style.spacing.lg
        contentWidth: width
        contentHeight: liveCol.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
          id: liveCol
          width: parent.width
          spacing: Style.spacing.sm
        Item {
          width: parent.width
          height: Math.max(liveHdr.implicitHeight, refreshLiveBtn.implicitHeight)
          PlainText {
            id: liveHdr
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("live.title")
            color: root.accent
            font.pixelSize: Style.font.caption
            font.letterSpacing: 1.6
          }
          Button {
            id: refreshLiveBtn
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: "↻ " + strings.t("live.refresh")
            bordered: true
            fontSize: Style.font.caption
            horizontalPadding: Style.spacing.sm
            verticalPadding: Style.spacing.xxs
            onClicked: { root.refreshAllFeeds(); searchField.forceActiveFocus() }
          }
        }
        Repeater {
          model: root.feeds
          delegate: Item {
            id: lrow
            required property var modelData
            width: liveCol.width
            height: lbtn.implicitHeight
            PlainText {
              id: lglyph
              anchors.verticalCenter: parent.verticalCenter
              width: Style.font.body * 1.4
              text: markers.styleFor(lrow.modelData.cat).glyph
              color: markers.styleFor(lrow.modelData.cat).color
              font.pixelSize: Style.font.body
              horizontalAlignment: Text.AlignHCenter
            }
            Button {
              id: lbtn
              x: lglyph.width + Style.spacing.sm
              text: lrow.modelData.label
              selected: !!root.prefs[lrow.modelData.key]
              bordered: true
              fontSize: Style.font.caption
              tooltipText: lrow.modelData.hint
              onClicked: { root.setPref(lrow.modelData.key, !root.prefs[lrow.modelData.key]); searchField.forceActiveFocus() }
            }
            PlainText {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              width: parent.width - lbtn.x - lbtn.width - Style.spacing.md
              horizontalAlignment: Text.AlignRight
              elide: Text.ElideRight
              text: root.feedStatus(lrow.modelData.feed)
              color: lrow.modelData.feed.error ? Commons.Color.urgent : root.faint
              font.pixelSize: Style.font.caption
            }
          }
        }

        // Top active highlights across enabled feeds.
        Column {
          visible: root.liveHighlights.length > 0
          width: parent.width
          spacing: Style.spacing.xxs
          Rectangle { width: parent.width; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.1) }
          PlainText {
            text: strings.t("live.highlights")
            color: root.faint
            font.pixelSize: Math.max(9, Style.font.caption - 1)
            font.letterSpacing: 1.2
          }
          Repeater {
            model: root.liveHighlights
            delegate: Rectangle {
              id: hrow
              required property var modelData
              width: liveCol.width
              height: htxt.implicitHeight + Style.spacing.xs * 2
              color: hmouse.containsMouse ? Style.hoverFill : "transparent"
              radius: Style.cornerRadius
              Row {
                anchors.fill: parent
                anchors.leftMargin: Style.spacing.xs
                anchors.rightMargin: Style.spacing.xs
                spacing: Style.spacing.sm
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: markers.styleFor(hrow.modelData.cat).glyph
                  color: markers.styleFor(hrow.modelData.cat).color
                  font.pixelSize: Style.font.caption
                }
                PlainText {
                  id: htxt
                  width: parent.width - 20
                  anchors.verticalCenter: parent.verticalCenter
                  text: hrow.modelData.title + (hrow.modelData.sub ? " · " + hrow.modelData.sub : "")
                  elide: Text.ElideRight
                  color: root.fg
                  font.pixelSize: Style.font.caption
                }
              }
              MouseArea {
                id: hmouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.selectEvent(hrow.modelData)
                  globe.flyTo(hrow.modelData.lon, hrow.modelData.lat, hrow.modelData.cat === "iss" ? 6500 : 1200, 900)
                }
              }
            }
          }
        }

        PlainText {
          width: parent.width
          wrapMode: Text.Wrap
          text: strings.t("live.disclaimer")
          color: root.faint
          font.pixelSize: Style.font.caption
        }
        }
      }
    }

    // ------------------------------------------------------------ time machine card
    BorderSurface {
      id: timeCard
      visible: root.timeOpen
      width: Math.min(Style.space(390), panel.width * 0.34)
      height: timeCol.implicitHeight + Style.spacing.lg * 2
      x: panel.width - width - root.margin
      y: hintText.y - height - Style.spacing.md
      color: root.cardColor
      borderSpec: root.cardBorder
      radius: Style.cornerRadius
      opacity: visible ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      MouseArea { anchors.fill: parent; onClicked: searchField.forceActiveFocus() }

      Column {
        id: timeCol
        x: Style.spacing.lg
        y: Style.spacing.lg
        width: parent.width - Style.spacing.lg * 2
        spacing: Style.spacing.sm

        Item {
          width: parent.width
          height: Math.max(tmHdr.implicitHeight, tmNowBtn.implicitHeight)
          PlainText {
            id: tmHdr
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("time.title") + "  ·  " + Earth.utcStamp(root.simUtcMs)
            color: root.accent
            font.pixelSize: Style.font.caption
            font.letterSpacing: 1.2
          }
          Button {
            id: tmNowBtn
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("time.now")
            bordered: true
            fontSize: Style.font.caption
            horizontalPadding: Style.spacing.sm
            verticalPadding: Style.spacing.xxs
            onClicked: { root.resetTimeMachine(); searchField.forceActiveFocus() }
          }
        }

        Row {
          width: parent.width
          spacing: Style.spacing.md
          PlainText {
            width: Style.space(58)
            anchors.verticalCenter: parent.verticalCenter
            text: "Hour"
            color: root.dim
            font.pixelSize: Style.font.caption
          }
          PanelSlider {
            width: parent.width - Style.space(122)
            anchors.verticalCenter: parent.verticalCenter
            minimum: -720; maximum: 720; step: 15
            value: root.timeOffsetMin
            trackColor: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)
            fillColor: root.accent
            knobColor: root.fg
            tickColor: root.cardColor
            onMoved: function(v) { root.timePlaying = false; root.timeOffsetMin = v }
          }
          PlainText {
            width: Style.space(50)
            horizontalAlignment: Text.AlignRight
            anchors.verticalCenter: parent.verticalCenter
            text: (root.timeOffsetMin >= 0 ? "+" : "") + (root.timeOffsetMin / 60).toFixed(1) + "h"
            color: root.fg
            font.pixelSize: Style.font.caption
          }
        }

        Row {
          width: parent.width
          spacing: Style.spacing.md
          PlainText {
            width: Style.space(58)
            anchors.verticalCenter: parent.verticalCenter
            text: "Season"
            color: root.dim
            font.pixelSize: Style.font.caption
          }
          PanelSlider {
            width: parent.width - Style.space(122)
            anchors.verticalCenter: parent.verticalCenter
            minimum: -182; maximum: 182; step: 1; integer: true
            value: root.dayOffset
            trackColor: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)
            fillColor: root.accent
            knobColor: root.fg
            tickColor: root.cardColor
            onMoved: function(v) { root.dayOffset = Math.round(v) }
          }
          PlainText {
            width: Style.space(50)
            horizontalAlignment: Text.AlignRight
            anchors.verticalCenter: parent.verticalCenter
            text: (root.dayOffset >= 0 ? "+" : "") + root.dayOffset + "d"
            color: root.fg
            font.pixelSize: Style.font.caption
          }
        }

        Flow {
          width: parent.width
          spacing: Style.spacing.xs
          Button {
            text: root.timePlaying ? ("⏸ " + strings.t("time.pause")) : ("▶ " + strings.t("time.play"))
            selected: root.timePlaying
            bordered: true
            fontSize: Style.font.caption
            horizontalPadding: Style.spacing.sm
            onClicked: { root.timePlaying = !root.timePlaying; searchField.forceActiveFocus() }
          }
          Button {
            text: "Mar Equinox"
            bordered: true; fontSize: Style.font.caption; horizontalPadding: Style.spacing.sm
            onClicked: { root.setSeasonDay(2, 20); searchField.forceActiveFocus() }
          }
          Button {
            text: "Jun Solstice"
            bordered: true; fontSize: Style.font.caption; horizontalPadding: Style.spacing.sm
            onClicked: { root.setSeasonDay(5, 21); searchField.forceActiveFocus() }
          }
          Button {
            text: "Dec Solstice"
            bordered: true; fontSize: Style.font.caption; horizontalPadding: Style.spacing.sm
            onClicked: { root.setSeasonDay(11, 21); searchField.forceActiveFocus() }
          }
        }

        PlainText {
          readonly property var sun: Earth.subsolar(root.simUtcMs)
          readonly property var moon: Earth.moonPhase(root.simUtcMs)
          width: parent.width
          wrapMode: Text.Wrap
          text: "Sun at " + Earth.coord(sun.lat, sun.lon, 1) + "  ·  " + moon.glyph + " " + moon.name + " (" + Math.round(moon.illumination * 100) + "%)"
          color: root.dim
          font.pixelSize: Style.font.caption
        }
      }
    }

    // ------------------------------------------------------------ measure bar
    BorderSurface {
      id: measureCard
      visible: root.measure.length > 0
      anchors.horizontalCenter: parent.horizontalCenter
      y: root.margin
      width: measureRow.implicitWidth + Style.spacing.lg * 2
      height: measureRow.implicitHeight + Style.spacing.md * 2
      color: root.cardColor
      borderSpec: root.cardBorder
      radius: Style.cornerRadius
      Row {
        id: measureRow
        anchors.centerIn: parent
        spacing: Style.spacing.md
        PlainText {
          anchors.verticalCenter: parent.verticalCenter
          text: root.measureLead()
          color: root.accent
          font.pixelSize: Style.font.bodySmall
          font.weight: Font.DemiBold
        }
        PlainText {
          visible: text.length > 0
          anchors.verticalCenter: parent.verticalCenter
          text: root.measureRest()
          color: root.fg
          font.pixelSize: Style.font.bodySmall
        }
        Button {
          visible: root.measure.length > 0
          text: "Undo"
          bordered: true
          fontSize: Style.font.caption
          horizontalPadding: Style.spacing.sm
          verticalPadding: Style.spacing.xxs
          onClicked: {
            var m = root.measure.slice(0, -1)
            root.measure = m
          }
        }
        Button {
          text: "Clear"
          bordered: true
          fontSize: Style.font.caption
          horizontalPadding: Style.spacing.sm
          verticalPadding: Style.spacing.xxs
          onClicked: root.measure = []
        }
      }
    }

    // ------------------------------------------------------------ shortcut help modal
    BorderSurface {
      id: helpCard
      visible: root.helpOpen
      anchors.centerIn: parent
      width: Math.min(Style.space(620), panel.width * 0.85)
      height: helpCol.implicitHeight + Style.spacing.panelPadding * 2
      color: root.cardColor
      borderSpec: root.cardBorder
      radius: Style.cornerRadius
      opacity: visible ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }

      Column {
        id: helpCol
        x: Style.spacing.panelPadding
        y: Style.spacing.panelPadding
        width: parent.width - Style.spacing.panelPadding * 2
        spacing: Style.spacing.md

        Item {
          width: parent.width
          height: Math.max(helpTitle.implicitHeight, helpClose.implicitHeight)
          PlainText {
            id: helpTitle
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("help.title")
            color: root.accent
            font.pixelSize: Style.font.subtitle
            font.letterSpacing: 1.6
            font.weight: Font.DemiBold
          }
          Button {
            id: helpClose
            anchors.right: parent.right
            text: "×"
            fontSize: Style.font.body
            horizontalPadding: Style.spacing.sm
            verticalPadding: Style.spacing.xxs
            onClicked: root.helpOpen = false
          }
        }

        Rectangle { width: parent.width; height: 1; color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12) }

        Grid {
          width: parent.width
          columns: 2
          columnSpacing: Style.spacing.xl
          rowSpacing: Style.spacing.xs
          Repeater {
            model: [
              "Left Drag / Scroll", "Spin globe with inertia / Zoom to cursor",
              "Right Drag / Alt+Drag", "3D Orbit heading & horizon tilt",
              "Left Click / Right Click", "Select country or sea / Drop What's Here pin",
              "Double Click", "Dive closer into point (down to 1.2 km)",
              "Shift + Click", "Multi-point great-circle distance & area",
              "1..6 / Alt+1..6", "Basemap (Theme HD / Sat / Topo / Street / Ocean / Vector)",
              "N", "Reset North-Up & flat view (search empty)",
              "Ctrl+K / Ctrl+S", "Saved & World Cities drawer / Bookmark",
              "Ctrl+E / Ctrl+A", "Explore random wonder / Fly to antipode",
              "Ctrl+B / Ctrl+N / Ctrl+R", "Borders / Labels / Terrain relief",
              "Ctrl+G / Ctrl+L / Ctrl+U", "Grid / Day-Night Sunlight / Clouds",
              "Ctrl+Q / Ctrl+Y / Ctrl+I", "Political Atlas / Milky Way / Idle Spin",
              "Ctrl+J / Ctrl+T", "Live Feeds / Solar Time Machine",
              "Ctrl+H / Ctrl+D", "Fly Home / Set Home here",
              "Ctrl+C / Ctrl+P", "Copy coordinates / Save PNG snapshot",
              "Ctrl+O / Ctrl+M / Ctrl+W", "Google Earth / Google Maps / Wikipedia",
              "Esc", "Clear search / card / measure / close"
            ]
            delegate: PlainText {
              required property string modelData
              required property int index
              width: index % 2 === 0 ? Style.space(185) : helpCol.width - Style.space(185) - Style.spacing.xl
              text: modelData
              color: index % 2 === 0 ? root.accent : root.fg
              font.pixelSize: Style.font.caption
              font.weight: index % 2 === 0 ? Font.DemiBold : Font.Normal
              wrapMode: Text.Wrap
            }
          }
        }
      }
    }

    // Toast.
    Rectangle {
      visible: opacity > 0
      opacity: root.toast ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(160) } }
      anchors.horizontalCenter: parent.horizontalCenter
      y: panel.height - height - root.margin - Style.space(40)
      width: toastText.implicitWidth + Style.spacing.xl * 2
      height: toastText.implicitHeight + Style.spacing.md * 2
      color: root.cardColor
      border.width: 1
      border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.2)
      radius: Style.cornerRadius
      PlainText {
        id: toastText
        anchors.centerIn: parent
        text: root.toast
        color: root.fg
        font.pixelSize: Style.font.bodySmall
      }
    }
  }

  // Rectangles the labels must avoid, in stage coordinates.
  readonly property var chromeRects: {
    var r = [{ x: searchCard.x, y: searchCard.y, w: searchCard.width, h: searchCard.height }]
    r.push({ x: compass.x, y: compass.y, w: compass.width, h: compass.height })
    if (infoCard.visible) r.push({ x: infoCard.x, y: infoCard.y, w: infoCard.width, h: infoCard.height })
    if (layersCard.visible) r.push({ x: layersCard.x, y: layersCard.y, w: layersCard.width, h: layersCard.height })
    if (liveCard.visible) r.push({ x: liveCard.x, y: liveCard.y, w: liveCard.width, h: liveCard.height })
    if (timeCard.visible) r.push({ x: timeCard.x, y: timeCard.y, w: timeCard.width, h: timeCard.height })
    if (measureCard.visible) r.push({ x: measureCard.x, y: measureCard.y, w: measureCard.width, h: measureCard.height })
    if (helpCard.visible) r.push({ x: helpCard.x, y: helpCard.y, w: helpCard.width, h: helpCard.height })
    r.push({ x: statusRow.x, y: statusRow.y - 6, w: statusRow.width, h: statusRow.height + 12 })
    var topCtrlY = Math.min(hintText.y, basemapRow.y)
    r.push({ x: Math.min(basemapRow.x, toggleRow.x), y: topCtrlY, w: Math.max(basemapRow.width, toggleRow.width), h: toggleRow.y + toggleRow.height - topCtrlY })
    return r
  }
  onChromeRectsChanged: labels.schedule()

  function setSeasonDay(monthZeroBased, dayOfMonth) {
    var now = new Date(root.liveClockMs)
    var target = new Date(Date.UTC(now.getUTCFullYear(), monthZeroBased, dayOfMonth, now.getUTCHours(), now.getUTCMinutes()))
    var diff = Math.round((target.getTime() - now.getTime()) / 86400000)
    if (diff > 182) diff -= 365
    if (diff < -182) diff += 365
    root.dayOffset = diff
  }

  function cityChipName(placeIdx) {
    var v = root.cityNameCache[placeIdx]
    return (v && v !== "…") ? v : ("#" + placeIdx)
  }
  property var cityNameCache: ({})

  function prefetchCountryCities(place) {
    if (!place || place.kind !== 0 || place.country < 0) return
    var c = gaz.countries[place.country]
    if (!c || !c.topCities || !c.topCities.length) return
    var list = c.topCities.slice(0, 5)
    for (var i = 0; i < list.length; i++) {
      (function(idx) {
        if (root.cityNameCache[idx] === undefined) {
          root.cityNameCache[idx] = "…"
          gaz.place(idx, function(item) {
            if (!item) return
            var cache = Object.assign({}, root.cityNameCache)
            cache[idx] = item.name
            root.cityNameCache = cache
          })
        }
      })(list[i])
    }
  }

  function countryTopCities() {
    var s = root.selection
    if (!s || s.kind !== 0 || s.country < 0) return []
    var c = gaz.countries[s.country]
    return c && c.topCities ? c.topCities.slice(0, 5) : []
  }

  function countryNeighbors() {
    var s = root.selection
    if (!s || s.kind !== 0 || s.country < 0) return []
    var c = gaz.countries[s.country]
    return c && c.nbrs ? c.nbrs.slice(0, 8) : []
  }

  function kindName(k) {
    return ["country", "region", "city", "capital", "ocean", "sea", "lake", "river", "peak", "region", "island", "place", "airport", "port"][k] || "place"
  }

  function selectionTag() {
    var s = root.selection
    if (!s) return ""
    if (s.wonder) return "WONDER · " + String(s.wonderCat || "LANDMARK").toUpperCase()
    if (s.pinMode) return "WHAT'S HERE"
    if (s.web) return "OPENSTREETMAP"
    if (s.ev) return markers.styleFor(s.ev.cat).name.toUpperCase() + " · " + String(s.ev.source).toUpperCase()
    var c = s.country >= 0 ? gaz.countries[s.country] : null
    if (s.kind === 0 && c) return ((c.type === "Sovereign country" || c.type === "Country") ? "COUNTRY" : String(c.type).toUpperCase()) + " · " + String(c.continent).toUpperCase()
    var tag = root.kindName(s.kind).toUpperCase()
    if (s.kind === 1 && s.sub) tag = s.sub.split(" · ")[0].toUpperCase()
    return tag
  }

  function selectionSubtitle() {
    var s = root.selection
    if (!s) return ""
    var c = s.country >= 0 ? gaz.countries[s.country] : null
    if (s.kind === 0 && c) {
      var f = Earth.flag(c.iso2)
      var formal = c.formal && c.formal !== c.name ? c.formal : (c.long !== c.name ? c.long : "")
      return (f ? f + "  " : "") + (formal || c.subregion)
    }
    if (c && (s.kind === 2 || s.kind === 3 || s.kind === 1 || s.kind === 8 || s.wonder)) {
      var flag = Earth.flag(c.iso2)
      return (flag ? flag + "  " : "") + (s.sub || c.name)
    }
    return s.sub || ""
  }

  function distanceFromHomeStr(lon, lat) {
    if (!root.homeView) return ""
    var km = Earth.distanceKm(root.homeView.lon, root.homeView.lat, lon, lat)
    if (km < 5) return "At home"
    var brg = Earth.bearingDeg(root.homeView.lon, root.homeView.lat, lon, lat)
    return Earth.group(km) + " km " + Earth.compass16(brg) + " (" + Math.round(brg) + "°)"
  }

  function selectionFacts() {
    var s = root.selection
    if (!s) return []
    var out = []
    function add(label, value) { if (value) { out.push(label); out.push(value) } }
    if (s.ev) {
      var e = s.ev
      if (e.cat === "quake") {
        add("MAGNITUDE", Number(e.mag).toFixed(1))
        if (e.depth !== undefined && e.depth !== null) add("DEPTH", Number(e.depth).toFixed(0) + " km")
      }
      if (e.cat === "flight") {
        if (e.mag > 0) add("ALTITUDE", Earth.group(Math.round(e.mag)) + " ft")
        if (e.hdg !== undefined) add("HEADING", Math.round(e.hdg) + "° " + Earth.compass16(e.hdg))
      }
      if (e.cat === "iss" || e.cat === "sat") {
        if (e.mag > 0) add("ORBIT ALT", Math.round(e.mag) + " km")
      }
      if (e.level) add("ALERT", e.level)
      add("TIME", e.time ? Earth.relTime(e.time) + " · " + Earth.utcStamp(e.time) : "")
      add("LOCAL TIME", root.localTime)
      add("SOURCE", e.source)
      if (e.cat === "conflict") add("NOTE", "Machine-coded from news reports. Place and counts are approximate.")
      add("COORDINATES", Earth.coord(s.lat, s.lon, 3))
      return out
    }
    var c = s.country >= 0 ? gaz.countries[s.country] : null
    if (s.kind === 0 && c) {
      add("CAPITAL", c.capital)
      add("POPULATION", Earth.compact(c.pop))
      if (c.area) add("AREA", Earth.group(c.area) + " km²")
      if (c.area && c.pop) add("DENSITY", Earth.group(c.pop / c.area) + " /km²")
      add("GDP", Earth.compactUsdMillions(c.gdp))
      add("ECONOMY", c.economy)
      add("CURRENCY", c.currencyName ? c.currencyName + " (" + c.currency + ")" : c.currency)
      add("LANGUAGES", (c.langs || []).join(", "))
      add("CALL / TLD", [c.phone ? "+" + String(c.phone).replace(/^\+/, "") : "", c.tld || ""].filter(Boolean).join(" · "))
      add("FROM HOME", root.distanceFromHomeStr(s.lon, s.lat))
      add("LOCAL TIME", root.localTime)
    } else {
      if (s.pop) add("POPULATION", Earth.compact(s.pop))
      var elevVal = s.elev ? s.elev : (root.enrichData && root.enrichData.elevM !== null && root.enrichData.elevM !== undefined ? Math.round(root.enrichData.elevM) : 0)
      if (elevVal) add("ELEVATION", Earth.group(elevVal) + " m")
      add("FROM HOME", root.distanceFromHomeStr(s.lon, s.lat))
      add("LOCAL TIME", root.localTime)
      if (s.tz) add("TIMEZONE", s.tz.replace(/_/g, " "))
    }
    add("COORDINATES", Earth.coord(s.lat, s.lon, 4))
    return out
  }

  // ---------------------------------------------------------------- camera hooks
  function cameraChanged() {
    if (!root.active) return
    labels.schedule()
    labelRequestTimer.restart()
    if (feedFlights.on) flightsFollowTimer.restart()
  }

  Timer {
    id: flightsFollowTimer
    interval: 550
    onTriggered: if (feedFlights.on) feedFlights.refresh(false)
  }

  Timer {
    id: labelRequestTimer
    interval: 0
    onTriggered: {
      root.requestLabels(false)
      var p = root.pointerPos
      if (p) globe.pointerAt(p.x, p.y, globe.unproject(p.x, p.y))
    }
  }
  Timer { id: beatTimer; interval: 0; onTriggered: pin.beat() }

  NumberAnimation {
    id: introAnim
    target: globe
    property: "intro"
    from: 0
    to: 1
    duration: Style.duration(360)
    easing.type: Easing.OutCubic
  }

  // Theme blue (color4) tints water.
  FileView {
    path: Commons.Color.currentThemePath + "/colors.toml"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      var m = String(text()).match(/^\s*(?:blue|color4)\s*=\s*["']?(#[0-9A-Fa-f]{6})/m)
      if (m) root.themeBlue = m[1]
    }
  }

  Timer {
    id: searchDebounce
    interval: 70
    onTriggered: if (searchField.text.trim().length) gaz.search(searchField.text, globe.centerLon, globe.centerLat)
  }

  // ---------------------------------------------------------------- tile proxy & live layers
  Process {
    id: tileProc
    command: ["python3", root.tileServerScript]
    running: root.active
    stdout: SplitParser {
      onRead: function(line) {
        if (line.indexOf("PORT=") === 0) {
          var p = parseInt(line.slice(5), 10)
          if (p > 0 && p < 65536) root.tilePort = p
        }
      }
    }
    onRunningChanged: if (!running) root.tilePort = 0
  }

  LiveFeed { id: feedQuakes; feedName: "quakes"; script: root.feedsScript; on: root.active && !!root.prefs.quakes; interval: 300000 }
  LiveFeed { id: feedQuakesWeek; feedName: "quakes_week"; script: root.feedsScript; on: root.active && !!root.prefs.quakes_week; interval: 600000 }
  LiveFeed { id: feedIss; feedName: "iss"; script: root.feedsScript; on: root.active && !!root.prefs.iss; interval: 60000 }
  LiveFeed {
    id: feedFlights
    feedName: "flights"
    script: root.feedsScript
    on: root.active && !!root.prefs.flights
    interval: 25000
    extraArgs: [
      globe.centerLat.toFixed(2),
      Earth.wrapLon(globe.centerLon).toFixed(2),
      String(Earth.clamp(Math.round(Earth.viewCap(globe.camera) * 60), 60, 250))
    ]
  }
  LiveFeed { id: feedEonet; feedName: "eonet"; script: root.feedsScript; on: root.active && !!root.prefs.eonet; interval: 600000 }
  LiveFeed { id: feedGdacs; feedName: "gdacs"; script: root.feedsScript; on: root.active && !!root.prefs.gdacs; interval: 600000 }
  LiveFeed { id: feedAurora; feedName: "aurora"; script: root.feedsScript; on: root.active && !!root.prefs.aurora; interval: 600000 }
  LiveFeed { id: feedConflict; feedName: "conflict"; script: root.feedsScript; on: root.active && !!root.prefs.conflict; interval: 900000 }

  readonly property var feeds: [
    { key: "quakes", label: "Quakes 24h", cat: "quake", feed: feedQuakes, hint: "USGS · M2.5+ in the last 24 h" },
    { key: "quakes_week", label: "Quakes 7d", cat: "quake", feed: feedQuakesWeek, hint: "USGS · M4.5+ in the last 7 days" },
    { key: "iss", label: "Spacecraft", cat: "iss", feed: feedIss, hint: "CelesTrak GP · ISS track + Tiangong & Hubble" },
    { key: "flights", label: "Flights", cat: "flight", feed: feedFlights, hint: "adsb.lol / OpenSky · live traffic near camera" },
    { key: "eonet", label: "Natural events", cat: "fire", feed: feedEonet, hint: "NASA EONET open events: wildfires, volcanoes, storms…" },
    { key: "gdacs", label: "Disaster alerts", cat: "cyclone", feed: feedGdacs, hint: "GDACS orange/red alerts, last 14 days" },
    { key: "aurora", label: "Aurora & solar", cat: "aurora", feed: feedAurora, hint: "NOAA SWPC live Kp index & auroral oval" },
    { key: "conflict", label: "Conflict", cat: "conflict", feed: feedConflict, hint: "GDELT, last 2 h of news-coded violence · approximate" }
  ]

  function refreshAllFeeds() {
    var list = [feedQuakes, feedQuakesWeek, feedIss, feedFlights, feedEonet, feedGdacs, feedAurora, feedConflict]
    for (var i = 0; i < list.length; i++) if (list[i].on) list[i].refresh(true)
    root.flash("Refreshing active feeds…")
  }

  // Real-time 1Hz ISS interpolation along orbital track + horizon footprint ring.
  property var issInterpPos: null
  property var issFootprint: []
  Timer {
    interval: 1000
    repeat: true
    running: root.active && feedIss.on && feedIss.items.length > 0
    onTriggered: root.updateIssInterp()
  }
  function updateIssInterp() {
    if (!feedIss.on || !feedIss.items.length) {
      root.issInterpPos = null
      root.issFootprint = []
      return
    }
    var base = feedIss.items[0]
    var tr = base.track || []
    var now = Date.now()
    var lon = base.lon, lat = base.lat
    if (tr.length >= 2) {
      for (var i = 0; i < tr.length - 1; i++) {
        var t0 = tr[i][2], t1 = tr[i + 1][2]
        if (now >= t0 && now <= t1 && t1 > t0) {
          var q = Earth.slerp(tr[i][0], tr[i][1], tr[i + 1][0], tr[i + 1][1], (now - t0) / (t1 - t0))
          lon = q.lon; lat = q.lat
          break
        }
      }
    }
    var altKm = base.mag > 100 ? base.mag : 420
    var horizKm = Math.acos(Earth.EARTH_KM / (Earth.EARTH_KM + altKm)) * Earth.EARTH_KM
    root.issInterpPos = { lon: lon, lat: lat }
    root.issFootprint = Earth.circleRing(lon, lat, horizKm, 60)
    var s = root.selection
    if (s && s.ev && s.ev.cat === "iss") {
      var upd = Object.assign({}, s, { lon: lon, lat: lat })
      root.selection = upd
    }
  }
  Connections {
    target: feedIss
    function onUpdated() { root.updateIssInterp() }
    function onOnChanged() { if (!feedIss.on) { root.issInterpPos = null; root.issFootprint = [] } }
  }

  readonly property var liveItems: {
    var out = []
    var list = [feedQuakes, feedQuakesWeek, feedIss, feedFlights, feedEonet, feedGdacs, feedAurora, feedConflict]
    for (var f = 0; f < list.length; f++) {
      if (!list[f].on) continue
      var its = list[f].items
      for (var i = 0; i < its.length; i++) {
        var it = Object.assign({}, its[i])
        it.layer = list[f].feedName
        if (it.cat === "iss" && root.issInterpPos) {
          it.lon = root.issInterpPos.lon
          it.lat = root.issInterpPos.lat
        }
        out.push(it)
      }
    }
    return out
  }
  readonly property int liveCount: liveItems.length

  readonly property var liveHighlights: {
    var cand = []
    for (var i = 0; i < root.liveItems.length; i++) {
      var it = root.liveItems[i]
      if (it.cat === "iss") cand.push(Object.assign({ rankScore: 999 }, it))
      else if (it.cat === "sat") cand.push(Object.assign({ rankScore: 950 }, it))
      else if (it.cat === "quake") cand.push(Object.assign({ rankScore: (it.mag || 0) * 10 }, it))
      else if (it.layer === "gdacs") cand.push(Object.assign({ rankScore: (it.mag || 1) * 35 }, it))
      else if (it.cat === "aurora") cand.push(Object.assign({ rankScore: (it.mag || 0) * 0.6 }, it))
      else if (it.cat === "flight") cand.push(Object.assign({ rankScore: 30 + (it.mag || 0) * 0.0005 }, it))
      else if (it.cat === "conflict") cand.push(Object.assign({ rankScore: Math.min(80, (it.mag || 0) * 0.4) }, it))
      else cand.push(Object.assign({ rankScore: 25 }, it))
    }
    cand.sort(function(a, b) { return b.rankScore - a.rankScore })
    return cand.slice(0, 5)
  }

  function feedStatus(f) {
    if (!f.on) return ""
    if (f.loading && !f.items.length) return "loading…"
    if (f.error) return f.error + (f.items.length ? " · " + f.items.length : "")
    if (f.feedName === "aurora") {
      return "Kp " + f.metaKp.toFixed(1) + " (" + (f.metaScale || "") + ")"
    }
    var n = f.items.length
    return (f.feedName === "iss" ? "" : n + " · ") + Earth.relTime(f.fetched)
  }

  function selectEvent(it) {
    root.selectPlace({
      i: -1, kind: -2, ev: it, name: it.title, sub: it.sub, lon: it.lon, lat: it.lat,
      country: -1, tz: "", pop: 0, elev: 0, frame: null,
      radius: (it.cat === "iss" || it.cat === "sat") ? 12 : (it.cat === "flight" ? 0.5 : 1.2)
    }, false)
  }

  // ---------------------------------------------------------------- encyclopedia & marine enrich
  Timer {
    id: enrichDelay
    interval: 160
    onTriggered: root.fetchEnrich()
  }

  function fetchEnrich() {
    var s = root.selection
    if (!s || !isFinite(s.lat) || !isFinite(s.lon)) return
    if (s.ev && (s.ev.cat === "iss" || s.ev.cat === "sat" || s.ev.cat === "flight")) return
    var q = (s.pinMode || s.kind === -2) ? "" : String(s.name || "")
    var key = s.lat.toFixed(3) + "," + Earth.wrapLon(s.lon).toFixed(3) + "|" + q
    root.enrichKey = key
    var cached = root.enrichCache[key]
    if (cached && Date.now() - cached.t < 3600000) { root.applyEnrich(cached.e); return }
    if (enrichProc.running) enrichProc.running = false
    enrichProc.key = key
    enrichProc.command = ["python3", root.feedsScript, "enrich", s.lat.toFixed(4), Earth.wrapLon(s.lon).toFixed(4), q, ""]
    enrichProc.running = true
  }

  function applyEnrich(e) {
    root.enrichData = e
    var s = root.selection
    if (s && s.pinMode && e && e.placeName) {
      var upd = Object.assign({}, s)
      upd.name = e.placeName
      if (e.placeSub) upd.sub = e.placeSub
      root.selection = upd
    }
  }

  function marineLine() {
    var m = root.enrichData ? root.enrichData.marine : null
    if (!m) return ""
    var bits = []
    if (m.waveM !== null && m.waveM !== undefined) {
      var dirStr = (m.dir !== null && m.dir !== undefined) ? (" " + Earth.compass16(m.dir)) : ""
      var perStr = (m.periodS !== null && m.periodS !== undefined) ? (" (" + Math.round(m.periodS) + " s" + dirStr + ")") : ""
      bits.push("Swell " + Number(m.waveM).toFixed(1) + " m" + perStr)
    }
    if (m.seaTempC !== null && m.seaTempC !== undefined) {
      bits.push("Sea " + Number(m.seaTempC).toFixed(1) + "°C")
    }
    return bits.join(" · ")
  }

  Process {
    id: enrichProc
    property string key: ""
    stdout: StdioCollector {
      onStreamFinished: {
        var d = null
        try { d = JSON.parse(text) } catch (e) { d = null }
        if (!d || !d.ok || !d.items || !d.items.length) return
        var e = d.items[0]
        var cache = root.enrichCache
        cache[enrichProc.key] = { t: Date.now(), e: e }
        root.enrichCache = cache
        if (enrichProc.key === root.enrichKey) root.applyEnrich(e)
      }
    }
  }

  // ---------------------------------------------------------------- weather
  Timer {
    id: weatherDelay
    interval: 350
    onTriggered: root.fetchWeather()
  }

  function fetchWeather() {
    var s = root.selection
    if (!s || !isFinite(s.lat) || !isFinite(s.lon) || (s.ev && s.ev.cat === "iss")) return
    var key = s.lat.toFixed(2) + "," + Earth.wrapLon(s.lon).toFixed(2)
    root.weatherKey = key
    var c = root.weatherCache[key]
    if (c && Date.now() - c.t < 600000) { root.applyWeather(c.w); return }
    if (weatherProc.running) weatherProc.running = false
    weatherProc.key = key
    weatherProc.command = ["python3", root.feedsScript, "weather", s.lat.toFixed(4), Earth.wrapLon(s.lon).toFixed(4)]
    weatherProc.running = true
  }

  function applyWeather(w) {
    root.weather = w
    var s = root.selection
    if (s && !s.tz && w && w.tz) {
      var c = Object.assign({}, s)
      c.tz = w.tz
      root.selection = c
      root.refreshClock()
    }
  }

  Process {
    id: weatherProc
    property string key: ""
    stdout: StdioCollector {
      onStreamFinished: {
        var d = null
        try { d = JSON.parse(text) } catch (e) { d = null }
        if (!d || !d.ok || !d.items || !d.items.length) return
        var w = d.items[0]
        var cache = root.weatherCache
        cache[weatherProc.key] = { t: Date.now(), w: w }
        root.weatherCache = cache
        if (weatherProc.key === root.weatherKey) root.applyWeather(w)
      }
    }
  }

  function weatherLine() {
    var w = root.weather
    if (!w || w.temp === null || w.temp === undefined) return ""
    var bits = [Math.round(w.temp) + "°C " + Earth.weatherText(w.code)]
    if (w.feels !== null && w.feels !== undefined && Math.abs(w.feels - w.temp) >= 2) bits.push("feels " + Math.round(w.feels) + "°")
    if (w.max !== null && w.min !== null && w.max !== undefined) bits.push("H " + Math.round(w.max) + "° L " + Math.round(w.min) + "°")
    return bits.join(" · ")
  }

  function weatherDetailLine() {
    var w = root.weather
    if (!w) return ""
    var bits = []
    if (w.wind !== null && w.wind !== undefined) {
      var wd = w.windDir !== null && w.windDir !== undefined ? (" " + Earth.compass16(w.windDir)) : ""
      bits.push("Wind " + Math.round(w.wind) + " km/h" + wd)
    }
    if (w.humidity !== null && w.humidity !== undefined) bits.push("Hum " + Math.round(w.humidity) + "%")
    if (w.uv !== null && w.uv !== undefined) bits.push("UV " + Number(w.uv).toFixed(1))
    if (w.aqi !== null && w.aqi !== undefined) bits.push("AQI " + Math.round(w.aqi) + " (" + Earth.aqiLabel(w.aqi) + ")")
    if (w.sunrise && w.sunset) bits.push("☀ " + w.sunrise + " / " + w.sunset)
    return bits.join(" · ")
  }

  // ---------------------------------------------------------------- measure
  function measureTotals() {
    var m = root.measure
    if (m.length < 2) return null
    var km = 0
    for (var i = 0; i < m.length - 1; i++) km += Earth.distanceKm(m[i].lon, m[i].lat, m[i + 1].lon, m[i + 1].lat)
    var area = m.length >= 3 ? Earth.polygonAreaKm2(m) : 0
    return { km: km, area: area, pts: m.length }
  }

  function measureLead() {
    var t = root.measureTotals()
    if (!t) return strings.t("measure.hint")
    return Earth.group(t.km) + " km"
  }

  function measureRest() {
    var t = root.measureTotals()
    if (!t) return ""
    var ft = Earth.flightTime(t.km)
    var bits = [Earth.group(t.km * 0.621371) + " mi"]
    if (ft) bits.push("~" + ft + " flight")
    if (t.area > 0) bits.push("area " + Earth.compact(t.area) + " km²")
    bits.push(strings.tn("measure.points", t.pts).arg(Commons.I18n.formatNumber(t.pts)))
    return "·  " + bits.join("  ·  ")
  }

  // ---------------------------------------------------------------- idle spin & timelapse
  Timer {
    interval: 1000
    repeat: true
    running: root.active && !!root.prefs.spin
    onTriggered: {
      var idle = Date.now() - root.lastInput
      root.spinning = !globe.moving && globe.altitude > 600 && idle > 20000 && idle < 140000
    }
    onRunningChanged: if (!running) root.spinning = false
  }
  onLastInputChanged: { root.spinning = false; twinkleWindow.restart() }
  Timer { id: twinkleWindow; interval: 25000 }
  FrameAnimation {
    running: root.spinning && root.active
    onTriggered: {
      var rate = 3.2 * Earth.clamp(globe.altitude / 12000, 0.08, 1.0)
      globe.centerLon = Earth.wrapLon(globe.centerLon + rate * Math.min(frameTime, 0.05))
    }
  }
  FrameAnimation {
    running: root.timePlaying && root.active
    onTriggered: {
      var dt = Math.min(frameTime, 0.05)
      var next = root.timeOffsetMin + dt * 120
      if (next > 720) next -= 1440
      root.timeOffsetMin = next
    }
  }

  // ---------------------------------------------------------------- snapshot
  function screenshot() {
    var d = new Date()
    function p(n) { return (n < 10 ? "0" : "") + n }
    var name = "omaearth-" + d.getFullYear() + p(d.getMonth() + 1) + p(d.getDate()) + "-" +
               p(d.getHours()) + p(d.getMinutes()) + p(d.getSeconds()) + ".png"
    var path = root.picturesDir + "/" + name
    stage.grabToImage(function(result) {
      var ok = result.saveToFile(path)
      root.flash(ok ? "Saved ~/Pictures/" + name : "Snapshot failed")
    })
  }

  // Dev harness hooks (dev/shell.qml).
  function globeItem() { return globe }
  function devState() {
    return JSON.stringify({
      lon: globe.centerLon, lat: globe.centerLat, alt: globe.altitude, zoom: globe.zoom,
      heading: globe.heading, pitch: globe.pitch,
      basemap: root.prefs.basemap, tilePort: root.tilePort, overlays: !!lines.overlaysLoaded,
      ready: gaz.ready, textures: globe.fullyLoaded, labels: labels.slots.length,
      candidates: labels.candidates.length, selection: root.selection ? root.selection.name : null,
      wiki: root.enrichData && root.enrichData.wiki ? root.enrichData.wiki.title : null,
      results: root.resultRows.map(function(r) { return r.name }), error: gaz.error
    })
  }
  function devKey(name) {
    var map = { esc: Qt.Key_Escape, enter: Qt.Key_Return, up: Qt.Key_Up, down: Qt.Key_Down, left: Qt.Key_Left, right: Qt.Key_Right, pgup: Qt.Key_PageUp, pgdn: Qt.Key_PageDown, f1: Qt.Key_F1 }
    var ctrl = name.indexOf("ctrl+") === 0
    var k = ctrl ? name.slice(5) : name
    var code = map[k] !== undefined ? map[k] : (Qt["Key_" + k.toUpperCase()] || 0)
    return root.handleKey({ key: code, modifiers: ctrl ? Qt.ControlModifier : 0 }) ? "handled" : "ignored"
  }
  function devTilt(pitch, heading) {
    globe.setView(globe.centerLon, globe.centerLat, globe.altitude, heading, pitch)
    return "ok"
  }
  function devExplore() { root.exploreNext(); return "ok" }
  function devTimeToggle() { root.toggleTimeOpen(); return "ok" }
  function devHelpToggle() { root.helpOpen = !root.helpOpen; return "ok" }
  function devMeasure(lon1, lat1, lon2, lat2, lon3, lat3) {
    var m = [{ lon: lon1, lat: lat1 }, { lon: lon2, lat: lat2 }]
    if (lon3 !== undefined && lat3 !== undefined && isFinite(lon3) && isFinite(lat3)) m.push({ lon: lon3, lat: lat3 })
    root.measure = m
    return "ok"
  }

  Component.onCompleted: {
    root.loadShellCities()
    if (!root.restoredView) root.goHome(false)
    if (!root.homeView) tzProc.running = true
    Quickshell.execDetached(["mkdir", "-p", root.picturesDir])
  }
}
