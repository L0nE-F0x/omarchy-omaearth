import QtQuick
import Quickshell.Io

// One live layer. Fetches through feeds.py only while `on`, then every `interval` ms.
// A failed fetch keeps the last good items and reports the error.
Item {
  id: root
  required property string feedName
  required property string script
  property bool on: false
  property int interval: 600000
  property var extraArgs: []
  property var items: []
  property bool loading: false
  property string error: ""
  property real fetched: 0
  property real metaKp: 0
  property string metaScale: ""
  signal updated()

  function refresh(force) {
    if (!root.on) return
    if (proc.running) {
      if (!force) return
      proc.running = false
    }
    root.loading = true
    var cmd = ["python3", root.script]
    if (force) cmd.push("--no-cache")
    cmd.push(root.feedName)
    if (root.extraArgs && root.extraArgs.length) {
      for (var i = 0; i < root.extraArgs.length; i++) cmd.push(String(root.extraArgs[i]))
    }
    proc.command = cmd
    proc.running = true
  }

  onOnChanged: {
    if (on) refresh(false)
    else {
      proc.running = false
      root.loading = false
      root.metaKp = 0
      root.metaScale = ""
    }
  }
  Component.onCompleted: if (on) refresh(false)

  Timer {
    interval: root.interval
    repeat: true
    running: root.on
    onTriggered: root.refresh(false)
  }

  Process {
    id: proc
    stdout: StdioCollector {
      onStreamFinished: {
        root.loading = false
        var d = null
        try { d = JSON.parse(text) } catch (e) { d = null }
        if (!d) { root.error = "no data"; return }
        if (!d.ok) { root.error = d.error ? "offline?" : "failed"; return }
        root.error = ""
        root.items = d.items || []
        root.fetched = d.fetched || Date.now()
        root.metaKp = Number(d.kp || 0)
        root.metaScale = String(d.scale || "")
        root.updated()
      }
    }
    onExited: function(code) {
      if (code !== 0) { root.loading = false; root.error = "failed" }
    }
  }
}
