import QtQuick
import qs.Commons
import qs.Commons as Commons
import "../Earth.js" as Earth

// Live-event markers pinned to the globe with screen-space clustering and a
// fixed pooled Repeater so hundreds of events render cleanly at 144Hz.
Item {
  id: root
  required property var globe
  property var items: []
  property color haloColor: Commons.Color.background
  property string selectedId: ""
  property int hoveredSlot: -1
  property int maxMarkers: 220
  property var slots: []
  property int pulseSeq: 0

  visible: items && items.length > 0

  readonly property var styles: ({
    quake:     { glyph: "●", color: "#ff5a4f", name: "Earthquake" },
    fire:      { glyph: "▲", color: "#ff8c1a", name: "Wildfire" },
    volcano:   { glyph: "◆", color: "#e0365f", name: "Volcano" },
    storm:     { glyph: "✺", color: "#b48cff", name: "Severe storm" },
    cyclone:   { glyph: "✺", color: "#c77dff", name: "Tropical cyclone" },
    flood:     { glyph: "≈", color: "#3fa0ff", name: "Flood" },
    drought:   { glyph: "☼", color: "#d9b44a", name: "Drought" },
    dust:      { glyph: "∴", color: "#c8a878", name: "Dust and haze" },
    landslide: { glyph: "▼", color: "#b07a50", name: "Landslide" },
    ice:       { glyph: "✱", color: "#9fe3ff", name: "Sea and lake ice" },
    snow:      { glyph: "✱", color: "#dfefff", name: "Snow" },
    heat:      { glyph: "☀", color: "#ff6f3c", name: "Temperature extreme" },
    water:     { glyph: "≈", color: "#4fd1c5", name: "Water colour" },
    manmade:   { glyph: "■", color: "#a0a0a0", name: "Manmade" },
    aurora:    { glyph: "✦", color: "#38f29c", name: "Aurora oval" },
    conflict:  { glyph: "✕", color: "#ff3b6b", name: "Conflict (news-derived)" },
    iss:       { glyph: "◉", color: "#7ee0ff", name: "Space station" },
    sat:       { glyph: "◈", color: "#a5b4fc", name: "Orbital craft" },
    flight:    { glyph: "✈", color: "#ffd166", name: "Live flight" },
    other:     { glyph: "•", color: "#d0d0d0", name: "Event" }
  })
  function styleFor(cat) { return styles[cat] || styles.other }

  function sizeFor(it) {
    if (it.cat === "quake") return Earth.clamp(5 + (it.mag - 2.5) * 4, 5, 26)
    if (it.cat === "conflict") return Earth.clamp(6 + Math.sqrt(it.mag || 1) * 1.1, 7, 22)
    if (it.cat === "aurora") return Earth.clamp(10 + (it.mag || 20) * 0.08, 10, 18)
    if (it.cat === "iss") return 13
    if (it.cat === "sat") return 13
    if (it.cat === "flight") return 13
    if (it.layer === "gdacs") return it.mag >= 2 ? 16 : 13
    return 12
  }

  function schedule() { relayoutTimer.restart() }
  Timer { id: relayoutTimer; interval: 0; onTriggered: root.relayout() }

  readonly property var _cam: globe.camera
  on_CamChanged: if (visible) schedule()
  onItemsChanged: { pulseSeq++; if (visible) schedule(); else slots = [] }
  onSelectedIdChanged: if (visible) schedule()
  onWidthChanged: if (visible) schedule()
  onHeightChanged: if (visible) schedule()

  function relayout() {
    var list = root.items || []
    if (!list.length) { root.slots = []; return }
    var w = root.width, h = root.height
    var cell = 24
    var horizon = 1 / root.globe.dist
    var clusters = {}
    var out = []
    for (var i = 0; i < list.length; i++) {
      var it = list[i]
      var p = root.globe.project(it.lon, it.lat)
      if (!p || p.x < -20 || p.x > w + 20 || p.y < -20 || p.y > h + 20) continue
      var fade = Earth.clamp((p.facing - horizon) * 12, 0, 1)
      if (fade < 0.08) continue
      var isSel = root.selectedId === it.id
      if (it.cat === "iss" || it.cat === "sat" || (it.cat === "flight" && root.globe.zoom > 4.2) || isSel || root.globe.zoom > 5.2) {
        out.push({ item: it, px: p.x, py: p.y, fade: fade, count: 1, sel: isSel, size: root.sizeFor(it), st: root.styleFor(it.cat) })
        continue
      }
      var gx = Math.floor(p.x / cell), gy = Math.floor(p.y / cell)
      var key = it.cat + ":" + gx + ":" + gy
      var cl = clusters[key]
      if (!cl) {
        cl = {
          item: it, px: p.x, py: p.y, fade: fade, count: 1, sel: false,
          size: root.sizeFor(it), st: root.styleFor(it.cat),
          sumLon: it.lon, sumLat: it.lat
        }
        clusters[key] = cl
        out.push(cl)
      } else {
        cl.count++
        cl.sumLon += it.lon
        cl.sumLat += it.lat
        if ((it.mag || 0) > (cl.item.mag || 0)) {
          cl.item = it
          cl.size = root.sizeFor(it)
        }
        cl.px = (cl.px * (cl.count - 1) + p.x) / cl.count
        cl.py = (cl.py * (cl.count - 1) + p.y) / cl.count
      }
    }
    if (out.length > root.maxMarkers) out.length = root.maxMarkers
    root.slots = out
  }

  function hitTest(x, y) {
    var best = -1, bestD = 1e9
    for (var i = 0; i < root.slots.length; i++) {
      var sl = root.slots[i]
      var r = Math.max(9, sl.size / 2 + 4)
      var d = Math.hypot(sl.px - x, sl.py - y)
      if (d <= r && d < bestD) { bestD = d; best = i }
    }
    return best
  }

  Repeater {
    model: root.maxMarkers
    delegate: Item {
      id: m
      required property int index
      readonly property var d: index < root.slots.length ? root.slots[index] : null
      readonly property var it: d ? d.item : null
      readonly property bool hov: root.hoveredSlot === index
      visible: d !== null
      x: d ? d.px : 0
      y: d ? d.py : 0
      opacity: d ? d.fade : 0

      // Pulse ring for quakes, cyclones, ISS, and major aurora/conflict clusters.
      Rectangle {
        id: ring
        readonly property bool pulses: !!m.it && (m.it.cat === "quake" || m.it.cat === "cyclone" || m.it.cat === "iss" || (m.it.cat === "conflict" && m.it.mag > 60))
        visible: pulses && m.d.count === 1
        anchors.centerIn: parent
        width: m.d ? m.d.size : 10; height: width; radius: width / 2
        color: "transparent"
        border.width: 1.5
        border.color: m.d ? m.d.st.color : "transparent"
        opacity: 0
        Connections {
          target: root
          function onPulseSeqChanged() { if (ring.pulses) { ringScale.restart(); ringFade.restart() } }
        }
        Component.onCompleted: if (pulses) { ringScale.restart(); ringFade.restart() }
        SequentialAnimation on scale {
          id: ringScale; running: false; loops: 5
          NumberAnimation { from: 1; to: 2.6; duration: Style.duration(1400); easing.type: Easing.OutCubic }
          PauseAnimation { duration: Style.duration(300) }
        }
        SequentialAnimation on opacity {
          id: ringFade; running: false; loops: 5
          NumberAnimation { from: 0.85; to: 0; duration: Style.duration(1400); easing.type: Easing.OutCubic }
          PauseAnimation { duration: Style.duration(300) }
        }
      }

      Rectangle {
        visible: !!m.it && (m.it.cat === "quake" || m.it.cat === "iss") && m.d.count === 1
        anchors.centerIn: parent
        width: m.it && m.it.cat === "iss" ? 9 : (m.d ? m.d.size * 0.62 : 6)
        height: width; radius: width / 2
        color: m.d ? Qt.rgba(m.d.st.color.r, m.d.st.color.g, m.d.st.color.b, m.it && m.it.cat === "iss" ? 1 : 0.55) : "transparent"
        border.width: (m.d && m.d.sel) || m.hov ? 2 : 1
        border.color: (m.d && m.d.sel) ? Commons.Color.accent : (m.d ? m.d.st.color : "transparent")
      }
      Text {
        visible: !!m.it && (m.it.cat !== "quake" && m.it.cat !== "iss") && m.d.count === 1
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: m.d ? m.d.st.glyph : ""
        color: m.d ? m.d.st.color : Commons.Color.foreground
        font.pixelSize: m.d ? m.d.size : 10
        style: Text.Outline
        styleColor: (m.d && m.d.sel) ? Commons.Color.accent : Qt.rgba(root.haloColor.r, root.haloColor.g, root.haloColor.b, 0.9)
        rotation: (m.it && m.it.cat === "flight" && m.it.hdg !== undefined) ? (m.it.hdg - root.globe.heading - 90) : 0
        scale: m.hov || (m.d && m.d.sel) ? 1.3 : 1
      }
      // Cluster badge when multiple overlapping events group together.
      Rectangle {
        visible: !!m.d && m.d.count > 1
        anchors.centerIn: parent
        width: Math.max(18, clLabel.implicitWidth + 8)
        height: 18; radius: 9
        color: root.haloColor
        border.width: m.hov ? 2 : 1.5
        border.color: m.d ? m.d.st.color : Commons.Color.accent
        Text {
          id: clLabel
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: m.d ? String(m.d.count) : ""
          color: m.d ? m.d.st.color : Commons.Color.foreground
          font.family: Style.font.family
          font.pixelSize: Math.max(9, Style.font.caption - 1)
          font.weight: Font.DemiBold
        }
      }
    }
  }
}
