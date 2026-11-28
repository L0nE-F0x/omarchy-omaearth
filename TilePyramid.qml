import QtQuick
import "Earth.js" as Earth

// Multi-tier GPU Web Mercator slippy-tile atlas (2048x2048 ShaderEffectSource).
// Combines a 3x3 backdrop tier (<= z8), 5x5 parent tier (z-1), and 8x8 fine tier (z)
// served by tile_server.py using atomic grid updates and explicit repaint scheduling.
Item {
  id: root

  required property bool active
  required property int port
  required property string style        // dark_base | sat | topo | osm | ocean | vector
  required property real centerLon
  required property real centerLat
  required property real zoom

  readonly property bool enabled: active && port > 0 && style !== "vector" && style !== ""
  readonly property alias source: atlasSource
  readonly property vector4d bounds: Qt.vector4d(grid.x0 / grid.n, grid.y0 / grid.n, 8.0 / grid.n, 8.0 / grid.n)
  signal tilesUpdated()

  property var grid: ({
    z: 3, n: 8, x0: 0, y0: 0,
    pz: 2, pn: 4, px0: 0, py0: 0,
    bz: 2, bn: 4, bx0: 0, by0: 0
  })

  function latToMercY(lat) {
    var s = Math.sin(Earth.clamp(lat, -85.05112878, 85.05112878) * Earth.D)
    return 0.5 - Math.log((1.0 + s) / (1.0 - s)) / (4.0 * Math.PI)
  }

  function wrapTile(x, n) {
    return ((x % n) + n) % n
  }

  function desiredZoom() {
    return Earth.clamp(Math.floor(root.zoom + 1.4), 3, 17)
  }

  function updateGrid(force) {
    if (!root.enabled) return
    var z = desiredZoom()
    var n = 1 << z
    var lonNorm = (Earth.wrapLon(root.centerLon) + 180.0) / 360.0
    var latNorm = latToMercY(root.centerLat)
    var tx = Math.floor(lonNorm * n)
    var ty = Earth.clamp(Math.floor(latNorm * n), 0, n - 1)

    var newX0 = z === 3 ? 0 : (tx - 4)
    var newY0 = z === 3 ? 0 : Earth.clamp(ty - 4, 0, Math.max(0, n - 8))

    if (!force && z === grid.z) {
      var dx = tx - (grid.x0 + 3.5)
      if (dx > n / 2) dx -= n
      if (dx < -n / 2) dx += n
      var dy = ty - (grid.y0 + 3.5)
      if (Math.abs(dx) <= 1.8 && (Math.abs(dy) <= 1.8 || (grid.y0 === 0 && ty < 4) || (grid.y0 === n - 8 && ty >= n - 4))) {
        return
      }
    }

    var pz = Math.max(2, z - 1)
    var pn = 1 << pz
    var px0 = Math.floor(newX0 / 2)
    var py0 = Math.floor(newY0 / 2)

    // Tier 0 backdrop (capped at z8 so Esri open ocean tiles always exist).
    var bz = Math.min(8, Math.max(2, z - 2))
    var bn = 1 << bz
    var scaleB = 1 << (z - bz)
    var bx0 = Math.floor((newX0 + 4) / scaleB) - 1
    var by0 = Math.floor((newY0 + 4) / scaleB) - 1

    root.grid = {
      z: z, n: n, x0: newX0, y0: newY0,
      pz: pz, pn: pn, px0: px0, py0: py0,
      bz: bz, bn: bn, bx0: bx0, by0: by0
    }
    dirtyTimer.start()
  }

  Timer {
    id: settleTimer
    interval: 55
    onTriggered: root.updateGrid(false)
  }

  Timer {
    id: dirtyTimer
    interval: 16
    onTriggered: {
      atlasSource.scheduleUpdate()
      root.tilesUpdated()
    }
  }

  onEnabledChanged: if (enabled) updateGrid(true)
  onStyleChanged: if (enabled) updateGrid(true)
  onPortChanged: if (enabled) updateGrid(true)
  onCenterLonChanged: if (enabled) settleTimer.start()
  onCenterLatChanged: if (enabled) settleTimer.start()
  onZoomChanged: if (enabled) settleTimer.start()

  width: 1
  height: 1
  z: -100

  Item {
    id: atlas
    width: 2048
    height: 2048
    clip: true
    visible: root.enabled

    // Tier 0: 3x3 capped backdrop tier (<= z8) covering open ocean outside local coastal imagery.
    Repeater {
      model: root.enabled ? 9 : 0
      delegate: Image {
        required property int index
        readonly property var g: root.grid
        readonly property int gx: index % 3
        readonly property int gy: Math.floor(index / 3)
        readonly property int bx: g.bx0 + gx
        readonly property int by: g.by0 + gy
        readonly property int wx: root.wrapTile(bx, g.bn)
        readonly property int scaleB: 1 << (g.z - g.bz)
        readonly property int tilePx: 256 * scaleB
        readonly property bool inRange: by >= 0 && by < g.bn
        x: (bx * scaleB - g.x0) * 256
        y: (by * scaleB - g.y0) * 256
        width: tilePx
        height: tilePx
        asynchronous: true
        cache: true
        smooth: true
        visible: status === Image.Ready
        onStatusChanged: if (status === Image.Ready) dirtyTimer.start()
        source: (root.enabled && inRange)
          ? ("http://127.0.0.1:" + root.port + "/tile/" + root.style + "/" + g.bz + "/" + wx + "/" + by)
          : ""
      }
    }

    // Tier 1: 5x5 coarse parent tiles (each 512x512 in atlas) for crisp pan fallback.
    Repeater {
      model: root.enabled ? 25 : 0
      delegate: Image {
        required property int index
        readonly property var g: root.grid
        readonly property int gx: index % 5
        readonly property int gy: Math.floor(index / 5)
        readonly property int px: g.px0 + gx
        readonly property int py: g.py0 + gy
        readonly property int wx: root.wrapTile(px, g.pn)
        readonly property bool inRange: py >= 0 && py < g.pn
        x: (px * 2 - g.x0) * 256
        y: (py * 2 - g.y0) * 256
        width: 512
        height: 512
        asynchronous: true
        cache: true
        smooth: true
        visible: status === Image.Ready
        onStatusChanged: if (status === Image.Ready) dirtyTimer.start()
        source: (root.enabled && inRange)
          ? ("http://127.0.0.1:" + root.port + "/tile/" + root.style + "/" + g.pz + "/" + wx + "/" + py)
          : ""
      }
    }

    // Tier 2: 8x8 high-detail tiles (each 256x256 in atlas).
    Repeater {
      model: root.enabled ? 64 : 0
      delegate: Image {
        required property int index
        readonly property var g: root.grid
        readonly property int gx: index % 8
        readonly property int gy: Math.floor(index / 8)
        readonly property int tx: g.x0 + gx
        readonly property int ty: g.y0 + gy
        readonly property int wx: root.wrapTile(tx, g.n)
        readonly property bool inRange: ty >= 0 && ty < g.n
        x: gx * 256
        y: gy * 256
        width: 256
        height: 256
        asynchronous: true
        cache: true
        smooth: true
        visible: status === Image.Ready
        onStatusChanged: if (status === Image.Ready) dirtyTimer.start()
        source: (root.enabled && inRange)
          ? ("http://127.0.0.1:" + root.port + "/tile/" + root.style + "/" + g.z + "/" + wx + "/" + ty)
          : ""
      }
    }
  }

  ShaderEffectSource {
    id: atlasSource
    anchors.fill: parent
    sourceItem: atlas
    sourceRect: Qt.rect(0, 0, 2048, 2048)
    hideSource: true
    live: root.enabled
    textureSize: Qt.size(2048, 2048)
    smooth: true
    mipmap: false
  }
}
