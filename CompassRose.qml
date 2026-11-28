import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Earth.js" as Earth

// Interactive 3D Compass & Tilt widget: displays current heading and tilt pitch,
// clicks to snap smoothly back to North-Up flat view (N), or drags to orbit/tilt.
BorderSurface {
  id: root

  required property var globe
  property color cardColor: Commons.Color.menu.background
  property var cardBorder: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2)))
  property color fg: Commons.Color.foreground
  property color accent: Commons.Color.accent
  property color dim: Qt.rgba(fg.r, fg.g, fg.b, 0.6)

  readonly property bool tilted: Math.abs(globe.heading) > 0.5 || globe.pitch > 0.5
  width: Style.space(52)
  height: tilted ? Style.space(66) : Style.space(52)
  color: cardColor
  borderSpec: cardBorder
  radius: Style.cornerRadius

  PanelToolTip {
    visible: area.containsMouse && !area.dragging
    text: "Compass · Click to reset north-up (N) · Drag to orbit/tilt"
  }

  Item {
    id: dialWrap
    anchors.horizontalCenter: parent.horizontalCenter
    y: Style.space(7)
    width: Style.space(38)
    height: Style.space(38)

    Canvas {
      id: dial
      anchors.fill: parent
      renderStrategy: Canvas.Cooperative
      readonly property real h: root.globe.heading
      readonly property real p: root.globe.pitch
      onHChanged: requestPaint()
      onPChanged: requestPaint()
      onWidthChanged: requestPaint()

      onPaint: {
        var ctx = getContext("2d")
        if (!ctx) return
        ctx.reset()
        var cx = width / 2, cy = height / 2
        var r = width * 0.42
        var tiltScale = Math.max(0.45, Math.cos(root.globe.pitch * Math.PI / 180))

        ctx.save()
        ctx.translate(cx, cy)
        ctx.scale(1, tiltScale)
        ctx.rotate(-root.globe.heading * Math.PI / 180)

        // Outer ring
        ctx.beginPath()
        ctx.arc(0, 0, r, 0, Math.PI * 2)
        ctx.lineWidth = 1.25
        ctx.strokeStyle = Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.25)
        ctx.stroke()

        // Cardinal tick marks
        for (var i = 0; i < 4; i++) {
          var a = i * Math.PI / 2
          ctx.beginPath()
          ctx.moveTo(Math.sin(a) * (r - 3), -Math.cos(a) * (r - 3))
          ctx.lineTo(Math.sin(a) * r, -Math.cos(a) * r)
          ctx.lineWidth = i === 0 ? 1.8 : 1.0
          ctx.strokeStyle = i === 0 ? root.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.4)
          ctx.stroke()
        }

        // North needle (accent)
        ctx.beginPath()
        ctx.moveTo(0, -r * 0.78)
        ctx.lineTo(3.2, 0)
        ctx.lineTo(-3.2, 0)
        ctx.closePath()
        ctx.fillStyle = root.accent
        ctx.fill()

        // South needle (dim)
        ctx.beginPath()
        ctx.moveTo(0, r * 0.72)
        ctx.lineTo(2.8, 0)
        ctx.lineTo(-2.8, 0)
        ctx.closePath()
        ctx.fillStyle = Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.35)
        ctx.fill()

        ctx.restore()
      }
    }

    PlainText {
      anchors.centerIn: parent
      anchors.verticalCenterOffset: -Style.space(12)
      visible: !root.tilted
      text: "N"
      color: root.accent
      font.pixelSize: Math.max(8, Style.font.caption - 2)
      font.weight: Font.Bold
      opacity: 0.9
    }
  }

  PlainText {
    visible: root.tilted
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Style.space(5)
    text: Math.round(root.globe.pitch) + "°"
    color: root.dim
    font.pixelSize: Math.max(8, Style.font.caption - 1)
    font.weight: Font.DemiBold
  }

  MouseArea {
    id: area
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
    property bool dragging: false
    property real px: 0
    property real py: 0
    property real lx: 0
    property real ly: 0

    onPressed: function(ev) {
      root.globe.stopMotion()
      px = ev.x; py = ev.y; lx = ev.x; ly = ev.y
      dragging = false
    }
    onPositionChanged: function(ev) {
      if (!(ev.buttons & Qt.LeftButton)) return
      if (!dragging && Math.hypot(ev.x - px, ev.y - py) < 3) return
      dragging = true
      root.globe.userMoved()
      root.globe.heading = Earth.wrapAngle180(root.globe.heading + (ev.x - lx) * 0.8)
      root.globe.pitch = Earth.clamp(root.globe.pitch - (ev.y - ly) * 0.5, 0, root.globe.maxPitchForAlt(root.globe.altitude))
      lx = ev.x; ly = ev.y
    }
    onReleased: dragging = false
    onClicked: function(ev) {
      if (Math.hypot(ev.x - px, ev.y - py) < 3) root.globe.resetOrientation()
    }
  }
}
