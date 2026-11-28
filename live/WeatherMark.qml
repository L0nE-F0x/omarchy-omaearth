import QtQuick
import qs.Commons
import qs.Commons as Commons

Canvas {
  id: root
  property string kind: "sun"
  property color foreground: Commons.Color.foreground
  implicitWidth: 14
  implicitHeight: 14
  width: implicitWidth
  height: implicitHeight
  renderStrategy: Canvas.Cooperative

  onPaint: {
    var ctx = getContext("2d")
    if (!ctx) return
    ctx.reset()
    var fg = root.foreground
    var c = Qt.rgba(fg.r, fg.g, fg.b, 0.7)
    ctx.strokeStyle = c
    ctx.fillStyle = c
    ctx.lineWidth = 1.2
    ctx.lineCap = "round"
    ctx.lineJoin = "round"
    var cx = width / 2
    var cy = height / 2
    var k = root.kind

    function sun(ox, oy, r) {
      ctx.beginPath()
      ctx.arc(ox, oy, r, 0, Math.PI * 2)
      ctx.fill()
      for (var i = 0; i < 6; i++) {
        var a = i * Math.PI / 3
        ctx.beginPath()
        ctx.moveTo(ox + Math.cos(a) * (r + 1.4), oy + Math.sin(a) * (r + 1.4))
        ctx.lineTo(ox + Math.cos(a) * (r + 3.2), oy + Math.sin(a) * (r + 3.2))
        ctx.stroke()
      }
    }

    function cloud(ox, oy) {
      ctx.beginPath()
      ctx.arc(ox - 2.2, oy + 0.6, 2.4, 0, Math.PI * 2)
      ctx.arc(ox + 0.4, oy - 1.1, 3.0, 0, Math.PI * 2)
      ctx.arc(ox + 3.0, oy + 0.4, 2.3, 0, Math.PI * 2)
      ctx.fill()
    }

    if (k === "sun") sun(cx, cy, 2.6)
    else if (k === "moon") {
      ctx.beginPath()
      ctx.arc(cx, cy, 3.4, 0, Math.PI * 2)
      ctx.fill()
      ctx.globalCompositeOperation = "destination-out"
      ctx.beginPath()
      ctx.arc(cx + 2.0, cy - 0.6, 3.2, 0, Math.PI * 2)
      ctx.fill()
      ctx.globalCompositeOperation = "source-over"
    } else if (k === "cloud") cloud(cx, cy)
    else if (k === "cloud-sun") {
      sun(cx - 2.4, cy - 2.2, 1.8)
      cloud(cx + 0.6, cy + 1.0)
    } else if (k === "cloud-moon") {
      ctx.beginPath()
      ctx.arc(cx - 2.6, cy - 2.2, 2.2, 0, Math.PI * 2)
      ctx.fill()
      ctx.globalCompositeOperation = "destination-out"
      ctx.beginPath()
      ctx.arc(cx - 1.2, cy - 2.8, 2.0, 0, Math.PI * 2)
      ctx.fill()
      ctx.globalCompositeOperation = "source-over"
      cloud(cx + 0.6, cy + 1.0)
    } else if (k === "rain") {
      cloud(cx, cy - 1.4)
      ctx.beginPath()
      ctx.moveTo(cx - 2.2, cy + 3.2)
      ctx.lineTo(cx - 3.0, cy + 5.6)
      ctx.moveTo(cx + 0.4, cy + 3.4)
      ctx.lineTo(cx - 0.4, cy + 5.8)
      ctx.moveTo(cx + 2.8, cy + 3.2)
      ctx.lineTo(cx + 2.0, cy + 5.6)
      ctx.stroke()
    } else if (k === "snow") {
      cloud(cx, cy - 1.6)
      ctx.beginPath()
      ctx.arc(cx - 2.0, cy + 4.2, 0.7, 0, Math.PI * 2)
      ctx.arc(cx + 0.6, cy + 5.0, 0.7, 0, Math.PI * 2)
      ctx.arc(cx + 2.8, cy + 4.0, 0.7, 0, Math.PI * 2)
      ctx.fill()
    } else if (k === "storm") {
      cloud(cx, cy - 1.8)
      ctx.beginPath()
      ctx.moveTo(cx + 0.6, cy + 1.6)
      ctx.lineTo(cx - 1.4, cy + 3.6)
      ctx.lineTo(cx + 0.2, cy + 3.6)
      ctx.lineTo(cx - 1.6, cy + 6.2)
      ctx.fill()
    } else if (k === "fog") {
      ctx.beginPath()
      ctx.moveTo(cx - 5, cy - 1.5)
      ctx.lineTo(cx + 5, cy - 1.5)
      ctx.moveTo(cx - 4, cy + 1.0)
      ctx.lineTo(cx + 5, cy + 1.0)
      ctx.moveTo(cx - 5, cy + 3.5)
      ctx.lineTo(cx + 4, cy + 3.5)
      ctx.stroke()
    } else cloud(cx, cy)
  }

  onKindChanged: requestPaint()
  onForegroundChanged: requestPaint()
}
