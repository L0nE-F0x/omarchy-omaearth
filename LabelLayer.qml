import QtQuick
import qs.Commons
import qs.Commons as Commons
import "Earth.js" as Earth

// Place names pinned to the globe.
// Fixed pool of delegates re-pointed at greedy non-overlapping winners, using
// Text.PlainText for safety and precomputed dedup keys from Places.mjs.
Item {
  id: root

  required property var globe
  property var candidates: []
  property var obstacles: []        // [{x, y, w, h}] in this item's coordinates
  property int maxLabels: 110
  property var slots: []
  property string fontFamily: Style.font.family
  property color textColor: Commons.Color.foreground
  property color haloColor: Commons.Color.background
  property color waterColor: "#6fa8c8"
  property color accent: Commons.Color.accent
  property int hoveredIndex: -1
  property int hiddenIndex: -1
  onHiddenIndexChanged: schedule()

  function schedule() { relayoutTimer.restart() }
  Timer { id: relayoutTimer; interval: 0; onTriggered: root.relayout() }

  signal labelClicked(int placeIndex)

  readonly property int kCountry: 0
  readonly property int kAdmin1: 1
  readonly property int kCity: 2
  readonly property int kCapital: 3
  readonly property int kOcean: 4
  readonly property int kSea: 5
  readonly property int kLake: 6
  readonly property int kRiver: 7
  readonly property int kPeak: 8
  readonly property int kRegion: 9
  readonly property int kIsland: 10
  readonly property int kPoint: 11
  readonly property int kAirport: 12
  readonly property int kPort: 13
  property bool overPhoto: false

  function styleFor(k) {
    switch (k) {
    case kCountry: return { size: 11, upper: true, spacing: 2.2, weight: Font.DemiBold, italic: false, alpha: 0.84, water: false, marker: "" }
    case kCapital: return { size: 12, upper: false, spacing: 0, weight: Font.DemiBold, italic: false, alpha: 0.96, water: false, marker: "capital" }
    case kCity: return { size: 11, upper: false, spacing: 0, weight: Font.Normal, italic: false, alpha: 0.88, water: false, marker: "city" }
    case kAdmin1: return { size: 9, upper: true, spacing: 1.6, weight: Font.Normal, italic: false, alpha: 0.46, water: false, marker: "" }
    case kOcean: return { size: 12, upper: true, spacing: 4, weight: Font.Normal, italic: true, alpha: 0.72, water: true, marker: "" }
    case kSea: return { size: 10, upper: false, spacing: 0.6, weight: Font.Normal, italic: true, alpha: 0.76, water: true, marker: "" }
    case kLake: return { size: 10, upper: false, spacing: 0.4, weight: Font.Normal, italic: true, alpha: 0.8, water: true, marker: "" }
    case kRiver: return { size: 9.5, upper: false, spacing: 0.4, weight: Font.Normal, italic: true, alpha: 0.75, water: true, marker: "" }
    case kPeak: return { size: 9.5, upper: false, spacing: 0, weight: Font.Normal, italic: false, alpha: 0.72, water: false, marker: "peak" }
    case kIsland: return { size: 10, upper: false, spacing: 0.4, weight: Font.Normal, italic: true, alpha: 0.72, water: false, marker: "" }
    case kAirport: return { size: 9.5, upper: false, spacing: 0.2, weight: Font.Medium, italic: false, alpha: 0.86, water: false, marker: "airport" }
    case kPort: return { size: 9.5, upper: false, spacing: 0.2, weight: Font.Normal, italic: false, alpha: 0.78, water: true, marker: "port" }
    default: return { size: 10, upper: false, spacing: 0.6, weight: Font.Normal, italic: true, alpha: 0.56, water: false, marker: "" }
    }
  }

  FontMetrics {
    id: metrics
    font.family: root.fontFamily
    font.pixelSize: 100
  }
  property var widthCache: ({})
  function textWidth(text, style) {
    var w = widthCache[text]
    if (w === undefined) {
      w = metrics.advanceWidth(text)
      widthCache[text] = w
    }
    return w * style.size / 100 + style.spacing * text.length * 1.05 + (style.italic ? style.size * 0.15 : 0)
  }

  function overlaps(a, list) {
    for (var i = 0; i < list.length; i++) {
      var b = list[i]
      if (a.x < b.x + b.w && a.x + a.w > b.x && a.y < b.y + b.h && a.y + a.h > b.y) return true
    }
    return false
  }

  function relayout() {
    var cands = root.candidates || []
    var placed = []
    var out = []
    var names = []
    var w = root.width, h = root.height
    var blockers = root.obstacles || []
    var horizon = 1 / Math.max(1.0001, root.globe.dist)
    for (var i = 0; i < cands.length && out.length < root.maxLabels; i++) {
      var c = cands[i]
      if (c.i === root.hiddenIndex) continue
      var p = root.globe.project(c.x, c.y)
      if (!p) continue
      var edge = Earth.clamp((p.facing - horizon) / Math.max(1e-6, 1 - horizon) * 6, 0, 1)
      if (edge < 0.15) continue
      var key = c.d || String(c.n).toLowerCase().split(/[ ,(-]/)[0]
      var dup = false
      for (var q = 0; q < names.length; q++) {
        if (names[q].key === key && Math.abs(names[q].x - p.x) + Math.abs(names[q].y - p.y) < 140) { dup = true; break }
      }
      if (dup) continue
      var st = root.styleFor(c.k)
      var text = c.n
      if (c.k === kPeak && c.e > 0) text = c.n + " " + Earth.group(c.e) + " m"
      if (st.upper) text = text.toUpperCase()
      var tw = root.textWidth(text, st)
      var th = st.size * 1.35
      var point = st.marker !== ""
      var box, tx, ty
      if (point) {
        tx = p.x + 7
        ty = p.y - th / 2
        box = { x: p.x - 4, y: ty - 2, w: tw + 13, h: th + 4 }
      } else {
        tx = p.x - tw / 2
        ty = p.y - th / 2
        box = { x: tx - 4, y: ty - 3, w: tw + 8, h: th + 6 }
      }
      if (box.x + box.w < 0 || box.x > w || box.y + box.h < 0 || box.y > h) continue
      if (overlaps(box, placed) || overlaps(box, blockers)) {
        if (!point) continue
        tx = p.x - 7 - tw
        box = { x: tx - 2, y: ty - 2, w: tw + 13, h: th + 4 }
        if (overlaps(box, placed) || overlaps(box, blockers)) continue
      }
      placed.push(box)
      names.push({ key: key, x: p.x, y: p.y })
      out.push({
        i: c.i, k: c.k, text: text, px: p.x, py: p.y, tx: tx, ty: ty, tw: tw, th: th,
        style: st, fade: edge, box: box
      })
    }
    root.slots = out
  }

  function hitTest(x, y) {
    for (var i = slots.length - 1; i >= 0; i--) {
      var b = slots[i].box
      if (x >= b.x && x <= b.x + b.w && y >= b.y && y <= b.y + b.h) return slots[i].i
    }
    return -1
  }

  Repeater {
    model: root.maxLabels
    delegate: Item {
      id: slot
      required property int index
      readonly property var d: index < root.slots.length ? root.slots[index] : null
      visible: d !== null
      x: 0
      y: 0

      Rectangle {
        visible: !!slot.d && slot.d.style.marker === "city"
        x: slot.d ? slot.d.px - 2.5 : 0
        y: slot.d ? slot.d.py - 2.5 : 0
        width: 5; height: 5; radius: 2.5
        color: root.textColor
        opacity: slot.d ? 0.9 * slot.d.fade : 0
        border.width: 1
        border.color: root.haloColor
      }
      Rectangle {
        visible: !!slot.d && slot.d.style.marker === "capital"
        x: slot.d ? slot.d.px - 4 : 0
        y: slot.d ? slot.d.py - 4 : 0
        width: 8; height: 8
        color: root.haloColor
        border.width: 1.5
        border.color: root.textColor
        opacity: slot.d ? slot.d.fade : 0
        Rectangle { anchors.centerIn: parent; width: 3; height: 3; color: root.textColor }
      }
      Text {
        visible: !!slot.d && slot.d.style.marker === "peak"
        x: slot.d ? slot.d.px - width / 2 : 0
        y: slot.d ? slot.d.py - height / 2 - 1 : 0
        textFormat: Text.PlainText
        text: "▲"
        font.pixelSize: 7
        color: root.overPhoto ? "#ffffff" : root.textColor
        style: Text.Outline
        styleColor: root.overPhoto ? "#cc000000" : root.haloColor
        opacity: slot.d ? 0.82 * slot.d.fade : 0
      }
      Text {
        visible: !!slot.d && (slot.d.style.marker === "airport" || slot.d.style.marker === "port")
        x: slot.d ? slot.d.px - width / 2 : 0
        y: slot.d ? slot.d.py - height / 2 : 0
        textFormat: Text.PlainText
        text: slot.d && slot.d.style.marker === "airport" ? "✈" : "⚓"
        font.pixelSize: 9
        color: slot.d && slot.d.style.marker === "airport" ? root.accent : root.waterColor
        style: Text.Outline
        styleColor: root.overPhoto ? "#dd000000" : root.haloColor
        opacity: slot.d ? 0.9 * slot.d.fade : 0
      }

      Text {
        x: slot.d ? slot.d.tx : 0
        y: slot.d ? slot.d.ty : 0
        textFormat: Text.PlainText
        text: slot.d ? slot.d.text : ""
        font.family: root.fontFamily
        font.pixelSize: slot.d ? slot.d.style.size : 10
        font.weight: slot.d ? slot.d.style.weight : Font.Normal
        font.italic: slot.d ? slot.d.style.italic : false
        font.letterSpacing: slot.d ? slot.d.style.spacing : 0
        color: !slot.d ? root.textColor
             : (root.hoveredIndex === slot.d.i ? root.accent
             : (slot.d.style.water ? root.waterColor : (root.overPhoto ? "#f5f7fa" : root.textColor)))
        opacity: slot.d ? slot.d.style.alpha * slot.d.fade : 0
        style: Text.Outline
        styleColor: root.overPhoto ? "#dc0a0c10" : Qt.rgba(root.haloColor.r, root.haloColor.g, root.haloColor.b, 0.88)
        renderType: Text.QtRendering
      }
    }
  }
}
