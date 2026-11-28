import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "../Earth.js" as Earth

// Vector & great-circle overlays on the globe: tectonic plates, submarine fiber
// cables, UTC time zones, live orbital ground track/footprint, and measurement arcs.
// Lazy-loads data/overlays.json on first use and hemisphere-culls runs cleanly.
Canvas {
  id: root
  required property var globe
  property var measure: []          // [{lon, lat}], 0..N points
  property var track: []            // [[lon, lat, ms], ...]
  property var footprint: []        // [{lon, lat}, ...]
  property bool showPlates: false
  property bool showCables: false
  property bool showTimezones: false
  property var obstacles: []        // [{x, y, w, h}] in this item's coordinates
  property color accent: Commons.Color.accent
  property color haloColor: Commons.Color.background
  property color trackColor: "#7ee0ff"
  property color plateColor: "#ff6b4a"
  property color cableColor: "#38d8ff"
  property color tzColor: "#b89bff"
  renderStrategy: Canvas.Cooperative

  visible: showPlates || showCables || showTimezones ||
           (measure && measure.length > 0) || (track && track.length > 1) || (footprint && footprint.length > 1)

  property var overlaysData: null
  property bool overlaysLoaded: false

  FileView {
    id: overlayFile
    path: {
      var s = String(Qt.resolvedUrl("../data/overlays.json"))
      return s.indexOf("file://") === 0 ? decodeURIComponent(s.slice(7)) : s
    }
    blockLoading: false
    printErrors: false
    onLoaded: root.parseOverlays(text())
  }

  function prepRuns(runs) {
    var out = []
    for (var i = 0; i < runs.length; i++) {
      var r = runs[i]
      if (!r || r.length < 2) continue
      var mid = r[Math.floor(r.length / 2)]
      var cu = Earth.unit(mid[0], mid[1])
      var maxDeg = 0
      for (var k = 0; k < r.length; k += Math.max(1, Math.floor(r.length / 4))) {
        maxDeg = Math.max(maxDeg, Earth.angularDistance(mid[0], mid[1], r[k][0], r[k][1]))
      }
      maxDeg = Math.max(maxDeg, Earth.angularDistance(mid[0], mid[1], r[r.length - 1][0], r[r.length - 1][1]))
      out.push({ pts: r, cu: cu, radRad: Math.min(Math.PI, maxDeg * Earth.D + 0.08) })
    }
    return out
  }

  function parseOverlays(raw) {
    if (!raw || root.overlaysLoaded) return
    var d = null
    try { d = JSON.parse(raw) } catch (e) { d = null }
    if (!d) return
    var plateRuns = []
    var plates = d.plates || []
    for (var i = 0; i < plates.length; i++) {
      var p = plates[i]
      if (p.l) for (var j = 0; j < p.l.length; j++) plateRuns.push(p.l[j])
    }
    var cableGroups = []
    var cables = d.cables || []
    for (var c = 0; c < cables.length; c++) {
      var cb = cables[c]
      if (!cb.l || !cb.l.length) continue
      cableGroups.push({
        color: cb.c && cb.c[0] === "#" ? cb.c : "",
        runs: prepRuns(cb.l)
      })
    }
    var tzLines = (d.timezones && d.timezones.lines) ? prepRuns(d.timezones.lines) : []
    var tzLabels = (d.timezones && d.timezones.labels) ? d.timezones.labels : []
    root.overlaysData = {
      plates: prepRuns(plateRuns),
      cables: cableGroups,
      tzLines: tzLines,
      tzLabels: tzLabels
    }
    root.overlaysLoaded = true
    if (visible) requestPaint()
  }

  function ensureOverlays() {
    if ((showPlates || showCables || showTimezones) && !overlaysLoaded) {
      overlayFile.reload()
    }
  }

  readonly property var _cam: globe.camera
  on_CamChanged: if (visible) requestPaint()
  onMeasureChanged: if (visible) requestPaint()
  onTrackChanged: if (visible) requestPaint()
  onFootprintChanged: if (visible) requestPaint()
  onShowPlatesChanged: { ensureOverlays(); if (visible) requestPaint() }
  onShowCablesChanged: { ensureOverlays(); if (visible) requestPaint() }
  onShowTimezonesChanged: { ensureOverlays(); if (visible) requestPaint() }
  onVisibleChanged: { ensureOverlays(); if (visible) requestPaint() }
  onWidthChanged: if (visible) requestPaint()
  onHeightChanged: if (visible) requestPaint()
  onObstaclesChanged: if (visible && showTimezones) requestPaint()

  function overlapsObstacles(bx, by, bw, bh) {
    var list = root.obstacles || []
    for (var i = 0; i < list.length; i++) {
      var o = list[i]
      if (bx < o.x + o.w && bx + bw > o.x && by < o.y + o.h && by + bh > o.y) return true
    }
    return false
  }

  function strokePath(ctx, pts) {
    var open = false
    ctx.beginPath()
    for (var i = 0; i < pts.length; i++) {
      var p = root.globe.project(pts[i].lon, pts[i].lat)
      if (!p) { open = false; continue }
      if (!open) { ctx.moveTo(p.x, p.y); open = true }
      else ctx.lineTo(p.x, p.y)
    }
    ctx.stroke()
  }

  function strokePreparedRun(ctx, run, cam, minHorizonDot, step) {
    // Back-hemisphere early reject via bounding cap around run midpoint.
    var dCenter = run.cu[0] * cam.pos[0] + run.cu[1] * cam.pos[1] + run.cu[2] * cam.pos[2]
    if (dCenter < minHorizonDot - Math.sin(run.radRad) * 1.4 && run.radRad < 1.35) return
    var pts = run.pts
    var open = false
    var w = root.width, h = root.height
    ctx.beginPath()
    for (var i = 0; i < pts.length; i += step) {
      var pt = pts[i]
      var p = root.globe.project(pt[0], pt[1])
      if (!p || p.x < -120 || p.x > w + 120 || p.y < -120 || p.y > h + 120) {
        open = false
        continue
      }
      if (!open) { ctx.moveTo(p.x, p.y); open = true }
      else ctx.lineTo(p.x, p.y)
    }
    if (step > 1 && (pts.length - 1) % step !== 0) {
      var last = pts[pts.length - 1]
      var pl = root.globe.project(last[0], last[1])
      if (pl && open) ctx.lineTo(pl.x, pl.y)
    }
    ctx.stroke()
  }

  function arcPoints(a, b) {
    var steps = Math.max(12, Math.round(Earth.angularDistance(a.lon, a.lat, b.lon, b.lat) * 1.5))
    var pts = []
    for (var k = 0; k <= steps; k++) pts.push(Earth.slerp(a.lon, a.lat, b.lon, b.lat, k / steps))
    return pts
  }

  onPaint: {
    var ctx = getContext("2d")
    if (!ctx) return
    ctx.reset()
    ctx.lineCap = "round"
    ctx.lineJoin = "round"

    var cam = root.globe.camera
    var horizonDot = 1.0 + 1e-4
    var decimate = root.globe.moving ? 2 : 1
    var d = root.overlaysData

    // UTC time zones.
    if (root.showTimezones && d) {
      ctx.lineWidth = 1.0
      ctx.setLineDash([4, 4])
      ctx.strokeStyle = Qt.rgba(root.tzColor.r, root.tzColor.g, root.tzColor.b, 0.34)
      for (var t = 0; t < d.tzLines.length; t++) {
        strokePreparedRun(ctx, d.tzLines[t], cam, horizonDot, decimate)
      }
      ctx.setLineDash([])
      ctx.font = "600 10px " + Style.font.family
      ctx.textAlign = "center"
      ctx.textBaseline = "middle"
      for (var tl = 0; tl < d.tzLabels.length; tl++) {
        var lb = d.tzLabels[tl]
        var lp = root.globe.project(lb.x, lb.y)
        if (!lp || lp.facing < 1 / Math.max(1.0001, root.globe.dist) + 0.08) continue
        if (overlapsObstacles(lp.x - 28, lp.y - 9, 56, 18)) continue
        ctx.fillStyle = Qt.rgba(root.haloColor.r, root.haloColor.g, root.haloColor.b, 0.72)
        ctx.fillText(lb.t, lp.x + 1, lp.y + 1)
        ctx.fillStyle = Qt.rgba(root.tzColor.r, root.tzColor.g, root.tzColor.b, 0.85)
        ctx.fillText(lb.t, lp.x, lp.y)
      }
    }

    // Submarine fiber-optic cables.
    if (root.showCables && d) {
      ctx.lineWidth = root.globe.zoom > 5.0 ? 1.4 : 1.0
      for (var ci = 0; ci < d.cables.length; ci++) {
        var cb = d.cables[ci]
        ctx.strokeStyle = cb.color ? cb.color : Qt.rgba(root.cableColor.r, root.cableColor.g, root.cableColor.b, 0.58)
        ctx.globalAlpha = 0.62
        for (var cr = 0; cr < cb.runs.length; cr++) {
          strokePreparedRun(ctx, cb.runs[cr], cam, horizonDot, decimate)
        }
      }
      ctx.globalAlpha = 1.0
    }

    // Tectonic plate boundaries.
    if (root.showPlates && d) {
      ctx.lineWidth = 3.2
      ctx.strokeStyle = Qt.rgba(root.haloColor.r, root.haloColor.g, root.haloColor.b, 0.50)
      for (var p0 = 0; p0 < d.plates.length; p0++) {
        strokePreparedRun(ctx, d.plates[p0], cam, horizonDot, decimate)
      }
      ctx.lineWidth = 1.6
      ctx.strokeStyle = Qt.rgba(root.plateColor.r, root.plateColor.g, root.plateColor.b, 0.88)
      for (var p1 = 0; p1 < d.plates.length; p1++) {
        strokePreparedRun(ctx, d.plates[p1], cam, horizonDot, decimate)
      }
    }

    // ISS visibility footprint small circle.
    if (root.footprint && root.footprint.length > 1) {
      ctx.setLineDash([3, 5])
      ctx.lineWidth = 1.2
      ctx.strokeStyle = Qt.rgba(root.trackColor.r, root.trackColor.g, root.trackColor.b, 0.38)
      strokePath(ctx, root.footprint)
      ctx.setLineDash([])
    }

    // ISS track: dashed, past half fainter than future half.
    if (root.track && root.track.length > 1) {
      var now = Date.now()
      var past = [], future = []
      for (var i = 0; i < root.track.length - 1; i++) {
        var a = root.track[i], b = root.track[i + 1]
        for (var s = 0; s <= 6; s++) {
          var q = Earth.slerp(a[0], a[1], b[0], b[1], s / 6)
          ;(a[2] < now ? past : future).push(q)
        }
      }
      ctx.setLineDash([4, 4])
      ctx.lineWidth = 1.5
      ctx.strokeStyle = Qt.rgba(root.trackColor.r, root.trackColor.g, root.trackColor.b, 0.35)
      strokePath(ctx, past)
      ctx.strokeStyle = Qt.rgba(root.trackColor.r, root.trackColor.g, root.trackColor.b, 0.78)
      strokePath(ctx, future)
      ctx.setLineDash([])
    }

    // Multi-point measurement route + closing polygon edge if 3+ points.
    if (root.measure && root.measure.length) {
      var m = root.measure
      for (var seg = 0; seg < m.length - 1; seg++) {
        var pts = arcPoints(m[seg], m[seg + 1])
        ctx.lineWidth = 4
        ctx.strokeStyle = Qt.rgba(root.haloColor.r, root.haloColor.g, root.haloColor.b, 0.72)
        strokePath(ctx, pts)
        ctx.lineWidth = 2
        ctx.strokeStyle = root.accent
        strokePath(ctx, pts)
      }
      if (m.length >= 3) {
        var closePts = arcPoints(m[m.length - 1], m[0])
        ctx.setLineDash([4, 4])
        ctx.lineWidth = 1.5
        ctx.strokeStyle = Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.55)
        strokePath(ctx, closePts)
        ctx.setLineDash([])
      }
      for (var j = 0; j < m.length; j++) {
        var mp = root.globe.project(m[j].lon, m[j].lat)
        if (!mp) continue
        ctx.beginPath()
        ctx.arc(mp.x, mp.y, 4.5, 0, Math.PI * 2)
        ctx.fillStyle = root.accent
        ctx.fill()
        ctx.lineWidth = 2
        ctx.strokeStyle = root.haloColor
        ctx.stroke()
      }
    }
  }
}
