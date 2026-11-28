import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Earth.js" as Earth

// The planet: a fragment-shaded globe plus its 3D orbital camera and pointer
// handling (spin, zoom, 3D tilt & heading orbit, flyTo arcs).
Item {
  id: root

  property real centerLon: 0
  property real centerLat: 15
  property real altitude: 19000
  property real heading: 0           // -180..180 deg clockwise from north-up
  property real pitch: 0             // 0..66 deg tilt from nadir
  // Tile pyramid streams Web Mercator tiles down to 1.2 km orbital altitude.
  readonly property real minAltitude: 1.2
  readonly property real maxAltitude: 60000
  property string basemapStyle: "dark_base"
  property int tileServerPort: 0
  property bool tilesActive: false
  property real fovDeg: 34
  readonly property real tanHalfFov: Math.tan(fovDeg * Math.PI / 360)
  readonly property real zoom: Earth.zoomFor(altitude, tanHalfFov)
  readonly property var camera: Earth.cameraFor(centerLon, centerLat, altitude, heading, pitch, tanHalfFov, width, height)
  readonly property real dist: camera.dist
  readonly property bool moving: flight.running || orientAnim.running || inertia.active || zoomer.active || mouse.dragging

  // Look & layers.
  property color spaceColor: Commons.Color.background
  property color oceanDeep: "#0b1016"
  property color oceanShallow: "#14232c"
  property color landLow: "#1d1d20"
  property color landHigh: "#57575c"
  property color iceColor: "#9a9aa0"
  property color lineColor: Commons.Color.foreground
  property color waterLine: "#2f6f8f"
  property color accent: Commons.Color.accent
  property color glowColor: "#8fb8d8"
  property bool showBorders: true
  property bool showGrid: true
  property bool showRelief: true
  property bool showClouds: false
  property bool showPolitical: false
  property real auroraPower: 0
  property real cloudDrift: 0
  property bool sunlight: false
  property int selectedTid: 0
  property int hoverTid: 0
  property real intro: 0
  property real utcMs: Date.now()
  property int idleCursor: Qt.ArrowCursor
  property int lastModifiers: 0
  property bool twinkling: false
  property bool milkyway: true
  property real motionScale: 0.6

  readonly property bool ready: previewImg.status === Image.Ready || vectorImg.status === Image.Ready
  readonly property bool fullyLoaded: vectorImg.status === Image.Ready && terrainImg.status === Image.Ready && identImg.status === Image.Ready

  signal tapped(real x, real y, var geo)
  signal rightTapped(real x, real y, var geo)
  signal pointerAt(real x, real y, var geo)
  signal pointerLeft()
  signal userMoved()

  function project(lon, lat) { return Earth.project(camera, lon, lat) }
  function unproject(x, y) { return Earth.unproject(camera, x, y) }

  function maxPitchForAlt(alt) {
    // Allow steep 3D horizon views close in; gently limit far from Earth.
    var t = Earth.clamp((Math.log(alt) - Math.log(1200)) / (Math.log(30000) - Math.log(1200)), 0, 1)
    return 66 * (1 - t) + 22 * t
  }

  function stopMotion() {
    flight.stop()
    orientAnim.stop()
    inertia.active = false
    zoomer.active = false
    zoomer.anchor = null
  }

  function setView(lon, lat, alt, hd, pt) {
    root.centerLon = Earth.wrapLon(lon)
    root.centerLat = Earth.clamp(lat, -88, 88)
    root.altitude = Earth.clamp(alt, root.minAltitude, root.maxAltitude)
    if (hd !== undefined && isFinite(hd)) root.heading = Earth.wrapAngle180(hd)
    if (pt !== undefined && isFinite(pt)) root.pitch = Earth.clamp(pt, 0, maxPitchForAlt(root.altitude))
    else root.pitch = Earth.clamp(root.pitch, 0, maxPitchForAlt(root.altitude))
  }

  function flyTo(lon, lat, alt, durationMs, targetPitch, targetHeading) {
    stopMotion()
    alt = Earth.clamp(alt, root.minAltitude, root.maxAltitude)
    var dstPitch = targetPitch !== undefined && targetPitch !== null ? Earth.clamp(targetPitch, 0, maxPitchForAlt(alt)) : Earth.clamp(root.pitch, 0, maxPitchForAlt(alt))
    var dstHead = targetHeading !== undefined && targetHeading !== null ? Earth.wrapAngle180(targetHeading) : root.heading
    if (Style.reduceMotion) {
      setView(lon, lat, alt, dstHead, dstPitch)
      return
    }
    var arc = Earth.angularDistance(root.centerLon, root.centerLat, lon, lat)
    var arcKm = arc * Earth.D * Earth.EARTH_KM
    flight.from = { lon: root.centerLon, lat: root.centerLat, alt: root.altitude, pitch: root.pitch, heading: root.heading }
    flight.to = { lon: lon, lat: lat, alt: alt, pitch: dstPitch, heading: dstHead }
    var peak = Math.max(root.altitude, alt, Math.min(arcKm * 0.85, 22000))
    flight.peakLog = Math.log(peak)
    var lift = Math.log(peak) - (Math.log(root.altitude) + Math.log(alt)) / 2
    flight.duration = Style.duration(durationMs || Math.round(Earth.clamp(650 + arc * 9 + lift * 260, 650, 2600)))
    flight.t = 0
    flight.start()
  }

  function flyToFrame(lon, lat, radiusDeg, durationMs, targetPitch, targetHeading) {
    flyTo(lon, lat, Earth.altitudeToFrame(radiusDeg, root.tanHalfFov, root.minAltitude, 26000), durationMs, targetPitch, targetHeading)
  }

  function resetOrientation() {
    if (Style.reduceMotion) {
      root.heading = 0
      root.pitch = 0
      return
    }
    stopMotion()
    orientFromH = root.heading
    orientFromP = root.pitch
    orientT = 0
    orientAnim.restart()
  }
  property real orientFromH: 0
  property real orientFromP: 0
  property real orientT: 0
  onOrientTChanged: {
    if (!orientAnim.running) return
    var dH = Earth.wrapAngle180(0 - orientFromH)
    root.heading = Earth.wrapAngle180(orientFromH + dH * orientT)
    root.pitch = orientFromP * (1 - orientT)
  }
  NumberAnimation {
    id: orientAnim
    target: root
    property: "orientT"
    from: 0; to: 1
    duration: Style.duration(320)
    easing.type: Easing.Bezier
    easing.bezierCurve: Style.easeOut
  }

  function panBy(fx, fy) {
    var span = Earth.viewCap(root.camera) * 2
    var hd = root.heading * Earth.D
    var ch = Math.cos(hd), sh = Math.sin(hd)
    var eastFrac = fx * ch - fy * sh
    var northFrac = -fx * sh - fy * ch
    var stepLat = northFrac * span * 0.35
    var stepLon = eastFrac * span * 0.35 / Math.max(0.2, Math.cos(root.centerLat * Earth.D))
    flyTo(root.centerLon + stepLon, Earth.clamp(root.centerLat + stepLat, -85, 85), root.altitude, 380)
  }

  function zoomBy(factor, x, y) {
    zoomer.begin(root.altitude * factor, x === undefined ? width / 2 : x, y === undefined ? height / 2 : y)
  }

  function dragTo(x, y, grab, lastX, lastY) {
    for (var pass = 0; pass < 2; pass++) {
      var cur = grab ? root.unproject(x, y) : null
      if (grab && cur) {
        var dLon = Earth.wrapLon(grab.lon - cur.lon)
        var dLat = grab.lat - cur.lat
        root.centerLon = Earth.wrapLon(root.centerLon + dLon)
        root.centerLat = Earth.clamp(root.centerLat + dLat, -85, 85)
      } else {
        if (pass > 0) break
        var degPerPx = (root.dist - 1) * root.camera.k / Earth.D
        degPerPx = Math.min(degPerPx, 0.6)
        var dx = x - lastX, dy = y - lastY
        var hd = root.heading * Earth.D
        var ch = Math.cos(hd), sh = Math.sin(hd)
        var dEast = -dx * ch - dy * sh
        var dNorth = -dx * sh + dy * ch
        root.centerLon = Earth.wrapLon(root.centerLon + dEast * degPerPx / Math.max(0.2, Math.cos(root.centerLat * Earth.D)))
        root.centerLat = Earth.clamp(root.centerLat + dNorth * degPerPx, -85, 85)
      }
    }
  }

  QtObject {
    id: flight
    property var from: null
    property var to: null
    property real peakLog: 0
    property int duration: 1000
    property real t: 0
    readonly property bool running: anim.running
    function start() { anim.duration = duration; anim.restart() }
    function stop() { anim.stop() }
    onTChanged: {
      if (!from || !to) return
      var p = Earth.slerp(from.lon, from.lat, to.lon, to.lat, t)
      var a0 = Math.log(from.alt), a1 = Math.log(to.alt)
      var base = a0 + (a1 - a0) * t
      var mid = (a0 + a1) / 2
      var bump = Math.max(0, peakLog - mid) * 4 * t * (1 - t)
      root.centerLon = Earth.wrapLon(p.lon)
      root.centerLat = p.lat
      root.altitude = Math.exp(base + bump)
      var dH = Earth.wrapAngle180(to.heading - from.heading)
      root.heading = Earth.wrapAngle180(from.heading + dH * t)
      root.pitch = from.pitch + (to.pitch - from.pitch) * t
    }
  }
  NumberAnimation {
    id: anim
    target: flight
    property: "t"
    from: 0
    to: 1
    easing.type: Easing.InOutCubic
  }

  QtObject {
    id: inertia
    property bool active: false
    property real vLon: 0
    property real vLat: 0
    property var samples: []
    function record() {
      var now = Date.now()
      var s = samples.slice(-12)
      s.push({ t: now, lon: root.centerLon, lat: root.centerLat })
      samples = s
    }
    function release() {
      var now = Date.now()
      var s = samples.filter(function(p) { return now - p.t < 90 })
      samples = []
      if (s.length < 2) return
      var a = s[0], b = s[s.length - 1]
      var dt = (b.t - a.t) / 1000
      if (dt <= 0.008) return
      vLon = Earth.wrapLon(b.lon - a.lon) / dt
      vLat = (b.lat - a.lat) / dt
      var degPerPx = (root.dist - 1) * root.camera.k / Earth.D
      if (Math.hypot(vLon * Math.cos(root.centerLat * Earth.D), vLat) > degPerPx * 120) active = true
    }
    function step(dt) {
      root.centerLon = Earth.wrapLon(root.centerLon + vLon * dt)
      root.centerLat = Earth.clamp(root.centerLat + vLat * dt, -85, 85)
      var decay = Math.exp(-dt * 3.2)
      vLon *= decay
      vLat *= decay
      var degPerPx = (root.dist - 1) * root.camera.k / Earth.D
      if (Math.hypot(vLon * Math.cos(root.centerLat * Earth.D), vLat) < degPerPx * 12) active = false
    }
  }

  QtObject {
    id: zoomer
    property bool active: false
    property real target: 0
    property real ax: 0
    property real ay: 0
    property var anchor: null
    function begin(targetAlt, x, y) {
      flight.stop()
      inertia.active = false
      target = Earth.clamp(targetAlt, root.minAltitude, root.maxAltitude)
      ax = x
      ay = y
      anchor = root.unproject(x, y)
      active = true
    }
    function step(dt) {
      var k = Math.min(1, dt * 13)
      var la = Math.log(root.altitude), lt = Math.log(target)
      var next = Math.abs(lt - la) < 0.002 ? lt : la + (lt - la) * k
      root.altitude = Math.exp(next)
      root.pitch = Earth.clamp(root.pitch, 0, root.maxPitchForAlt(root.altitude))
      if (anchor) {
        for (var pass = 0; pass < 2; pass++) {
          var cur = root.unproject(ax, ay)
          if (!cur) { anchor = null; break }
          root.centerLon = Earth.wrapLon(root.centerLon + Earth.wrapLon(anchor.lon - cur.lon))
          root.centerLat = Earth.clamp(root.centerLat + anchor.lat - cur.lat, -85, 85)
        }
      }
      if (next === lt) active = false
    }
  }

  FrameAnimation {
    running: inertia.active || zoomer.active
    onTriggered: {
      var dt = Math.min(frameTime, 0.05)
      if (inertia.active) inertia.step(dt)
      if (zoomer.active) zoomer.step(dt)
    }
  }

  // ---------------------------------------------------------------- textures
  Image {
    id: previewImg
    source: "data/preview.png"
    visible: false
    asynchronous: false
    cache: false
    mipmap: true
    smooth: true
  }
  Image {
    id: vectorImg
    source: "data/vector.png"
    visible: false
    asynchronous: true
    cache: false
    mipmap: true
    smooth: true
  }
  Image {
    id: terrainImg
    source: "data/terrain.png"
    visible: false
    asynchronous: true
    cache: false
    mipmap: true
    smooth: true
  }
  Image {
    id: identImg
    source: "data/ident.png"
    visible: false
    asynchronous: true
    cache: false
    mipmap: true
    smooth: true
  }
  Image {
    id: cloudsImg
    source: "data/clouds.png"
    visible: false
    asynchronous: true
    cache: false
    mipmap: true
    smooth: true
  }
  Image { id: blankTerrain; source: "data/blank-terrain.png"; visible: false }
  Image { id: blankIdent; source: "data/blank-ident.png"; visible: false }
  Image { id: blankClouds; source: "data/blank-clouds.png"; visible: false }

  ShaderEffect {
    id: sky
    anchors.fill: parent
    property vector2d viewSize: Qt.vector2d(width, height)
    property real tanHalfFov: root.tanHalfFov
    property vector3d camPos: Qt.vector3d(root.camera.pos[0], root.camera.pos[1], root.camera.pos[2])
    property vector3d camRight: Qt.vector3d(root.camera.right[0], root.camera.right[1], root.camera.right[2])
    property vector3d camUp: Qt.vector3d(root.camera.up[0], root.camera.up[1], root.camera.up[2])
    property vector3d camFwd: Qt.vector3d(root.camera.fwd[0], root.camera.fwd[1], root.camera.fwd[2])
    readonly property var sun: Earth.subsolar(root.utcMs)
    readonly property var sunUnit: Earth.unit(sun.lon, sun.lat)
    property vector3d sunDir: Qt.vector3d(sunUnit[0], sunUnit[1], sunUnit[2])
    readonly property var moon: Earth.sublunar(root.utcMs)
    readonly property var moonUnit: Earth.unit(moon.lon, moon.lat)
    property vector3d moonDir: Qt.vector3d(moonUnit[0], moonUnit[1], moonUnit[2])
    property real moonPhase: Earth.moonPhase(root.utcMs).phase
    property real sunlight: globe.sunMix
    property real gmst: Earth.gmstRad(root.utcMs)
    property real time: 0
    property real twinkle: twinkleMix
    property real twinkleMix: root.twinkling ? 1 : 0
    Behavior on twinkleMix { NumberAnimation { duration: Style.duration(1200) } }
    property real milkyway: milkyMix
    property real milkyMix: root.milkyway ? 1 : 0
    Behavior on milkyMix { NumberAnimation { duration: Style.duration(300) } }
    property real lightTheme: ((root.spaceColor.r + root.spaceColor.g + root.spaceColor.b) / 3 > 0.5) ? 1 : 0
    property real intro: root.intro
    property color spaceColor: root.spaceColor
    property color starColor: root.lineColor
    property color glowColor: root.glowColor
    property color accent: root.accent
    fragmentShader: "shaders/stars.frag.qsb"
    NumberAnimation on time {
      running: root.twinkling || sky.twinkleMix > 0
      from: 0; to: 100000; duration: 100000000; loops: Animation.Infinite
    }
  }

  TilePyramid {
    id: tilePyramid
    active: root.tilesActive
    port: root.tileServerPort
    style: root.basemapStyle
    centerLon: root.centerLon
    centerLat: root.centerLat
    zoom: root.zoom
    onTilesUpdated: globe.update()
  }

  ShaderEffect {
    id: globe
    anchors.fill: parent
    visible: root.ready
    layer.enabled: root.moving && root.motionScale < 1 && root.altitude > 180
    layer.smooth: true
    layer.textureSize: Qt.size(Math.round(width * Screen.devicePixelRatio * root.motionScale),
                               Math.round(height * Screen.devicePixelRatio * root.motionScale))
    property var vectorTex: vectorImg.status === Image.Ready ? vectorImg : previewImg
    property var terrainTex: terrainImg.status === Image.Ready ? terrainImg : blankTerrain
    property var identTex: identImg.status === Image.Ready ? identImg : blankIdent
    property var cloudsTex: cloudsImg.status === Image.Ready ? cloudsImg : blankClouds
    property var detailTex: tilePyramid.enabled ? tilePyramid.source : blankClouds
    property vector2d viewSize: Qt.vector2d(width, height)
    property real tanHalfFov: root.tanHalfFov
    property real dist: root.dist
    property vector3d camPos: sky.camPos
    property vector3d camRight: sky.camRight
    property vector3d camUp: sky.camUp
    property vector3d camFwd: sky.camFwd
    property vector3d sunDir: sky.sunDir
    property real sunlight: sunMix
    property real sunMix: root.sunlight ? 1 : 0
    Behavior on sunMix { NumberAnimation { duration: Style.duration(380); easing.type: Easing.InOutQuad } }
    property real zoom: root.zoom
    property real dpr: 1
    property color spaceColor: root.spaceColor
    property color oceanDeep: root.oceanDeep
    property color oceanShallow: root.oceanShallow
    property color landLow: root.landLow
    property color landHigh: root.landHigh
    property color iceColor: root.iceColor
    property color lineColor: root.lineColor
    property color waterLine: root.waterLine
    property color accent: root.accent
    property color glowColor: root.glowColor
    property real selId: root.selectedTid
    property real hoverId: root.hoverTid
    property real showBorders: bordersMix
    property real bordersMix: root.showBorders ? 1 : 0
    Behavior on bordersMix { NumberAnimation { duration: Style.duration(220) } }
    property real showGrid: gridMix
    property real gridMix: root.showGrid ? 1 : 0
    Behavior on gridMix { NumberAnimation { duration: Style.duration(220) } }
    property real showRelief: reliefMix
    property real reliefMix: root.showRelief ? 1 : 0
    Behavior on reliefMix { NumberAnimation { duration: Style.duration(220) } }
    property real showClouds: cloudsMix
    property real cloudsMix: root.showClouds ? 1 : 0
    Behavior on cloudsMix { NumberAnimation { duration: Style.duration(260) } }
    property real showPolitical: politicalMix
    property real politicalMix: root.showPolitical ? 1 : 0
    Behavior on politicalMix { NumberAnimation { duration: Style.duration(260) } }
    property real auroraPower: auroraMix
    property real auroraMix: root.auroraPower
    Behavior on auroraMix { NumberAnimation { duration: Style.duration(400) } }
    property real cloudDrift: root.cloudDrift
    property real gridStep: root.zoom < 3 ? 15 : (root.zoom < 4.5 ? 10 : (root.zoom < 6 ? 5 : 1))
    property real intro: root.intro
    property vector4d tileBounds: tilePyramid.enabled ? tilePyramid.bounds : Qt.vector4d(0, 0, 0, 0)
    property real basemapStyle: {
      switch (root.basemapStyle) {
      case "dark_base": return 1
      case "sat": return 2
      case "topo": return 3
      case "osm": return 4
      case "ocean": return 5
      default: return 0
      }
    }
    fragmentShader: "shaders/globe.frag.qsb"
  }

  // ---------------------------------------------------------------- input
  MouseArea {
    id: mouse
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
    preventStealing: true
    cursorShape: dragging ? Qt.ClosedHandCursor : root.idleCursor

    property bool dragging: false
    property bool orbiting: false
    property var grab: null
    property real pressX: 0
    property real pressY: 0
    property real lastX: 0
    property real lastY: 0

    onPressed: function(ev) {
      root.stopMotion()
      pressX = ev.x; pressY = ev.y
      lastX = ev.x; lastY = ev.y
      orbiting = (ev.button === Qt.RightButton) || (ev.button === Qt.MiddleButton) || !!(ev.modifiers & Qt.AltModifier)
      grab = orbiting ? null : root.unproject(ev.x, ev.y)
      dragging = false
    }
    onPositionChanged: function(ev) {
      if (!(ev.buttons & (Qt.LeftButton | Qt.MiddleButton | Qt.RightButton))) {
        root.pointerAt(ev.x, ev.y, root.unproject(ev.x, ev.y))
        return
      }
      if (!dragging && Math.hypot(ev.x - pressX, ev.y - pressY) < 7) return
      if (!dragging) {
        dragging = true
        root.userMoved()
      }
      if (orbiting) {
        var dx = ev.x - lastX
        var dy = ev.y - lastY
        root.heading = Earth.wrapAngle180(root.heading + dx * 0.25)
        root.pitch = Earth.clamp(root.pitch - dy * 0.22, 0, root.maxPitchForAlt(root.altitude))
      } else {
        root.dragTo(ev.x, ev.y, grab, lastX, lastY)
        inertia.record()
      }
      lastX = ev.x; lastY = ev.y
    }
    onReleased: function(ev) {
      if (dragging && !orbiting) inertia.release()
      dragging = false
      orbiting = false
      grab = null
    }
    onClicked: function(ev) {
      if (Math.hypot(ev.x - pressX, ev.y - pressY) >= 7) return
      root.lastModifiers = ev.modifiers
      if (ev.button === Qt.RightButton) root.rightTapped(ev.x, ev.y, root.unproject(ev.x, ev.y))
      else root.tapped(ev.x, ev.y, root.unproject(ev.x, ev.y))
    }
    onDoubleClicked: function(ev) {
      if (ev.button !== Qt.LeftButton) return
      var g = root.unproject(ev.x, ev.y)
      root.userMoved()
      if (g) root.flyTo(g.lon, g.lat, root.altitude * 0.35, 650)
      else root.zoomBy(0.5)
    }
    onWheel: function(ev) {
      var dy = ev.angleDelta.y
      var dx = ev.angleDelta.x
      root.userMoved()
      if (Math.abs(dx) > Math.abs(dy) * 1.5) {
        var degPerPx = (root.dist - 1) * root.camera.k / Earth.D
        root.stopMotion()
        root.centerLon = Earth.wrapLon(root.centerLon - dx * 0.5 * degPerPx / Math.max(0.2, Math.cos(root.centerLat * Earth.D)))
        return
      }
      if (dy === 0) return
      var base = zoomer.active ? zoomer.target : root.altitude
      zoomer.begin(base * Math.pow(0.8, dy / 120), ev.x, ev.y)
    }
    onExited: root.pointerLeft()
  }

  PinchHandler {
    id: pinch
    target: null
    property real last: 1
    onActiveChanged: last = 1
    onActiveScaleChanged: {
      if (!active) return
      var f = activeScale / Math.max(0.01, last)
      last = activeScale
      root.userMoved()
      var base = zoomer.active ? zoomer.target : root.altitude
      zoomer.begin(base / f, centroid.position.x, centroid.position.y)
    }
  }
}
