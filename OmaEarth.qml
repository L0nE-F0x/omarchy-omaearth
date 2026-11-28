import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons

// OmaEarth: a themed 3D globe you can spin, tilt, zoom, measure and search.
//
// Shell contract (overlay kind, not keepLoaded): the shell creates this item
// on summon and destroys it on hide, so GPU textures and the place index
// only exist while the globe is on screen. close() must never throw --
// a throwing close() leaves a fullscreen keyboard-exclusive surface mapped.
Item {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null
  property bool opened: false

  readonly property string pluginId: (manifest && manifest.id) || "lonefox.omaearth"
  property var targetScreen: null

  function open(payloadJson) {
    var payload = {}
    try { payload = JSON.parse(payloadJson || "{}") || {} } catch (e) { payload = {} }
    if (root.opened) {
      if (payload.query) view.runQuery(String(payload.query), !!payload.go)
      return
    }
    root.targetScreen = root.pickScreen()
    root.opened = true
    view.start(payload)
  }

  function close() {
    root.opened = false
    try { view.stop() } catch (e) { console.warn("OmaEarth: saving state failed:", e) }
  }

  function dismiss() {
    root.close()
    if (root.shell && typeof root.shell.hide === "function") root.shell.hide(root.pluginId)
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  // `omarchy-shell shell call lonefox.omaearth fly "Lisbon"`
  function fly(query) {
    if (!root.opened) root.open("{}")
    view.runQuery(String(query || ""), true)
    return "ok"
  }

  // `omarchy-shell shell call lonefox.omaearth coords "-8.65,115.21,450,48,20"`
  function coords(spec) {
    if (!root.opened) root.open("{}")
    return view.flyCoordsSpec(String(spec || ""))
  }

  // `omarchy-shell shell call lonefox.omaearth explore`
  function explore() {
    if (!root.opened) root.open("{}")
    view.exploreNext()
    return "ok"
  }

  // `omarchy-shell shell call lonefox.omaearth antipode`
  function antipode() {
    if (!root.opened) root.open("{}")
    view.goAntipode()
    return "ok"
  }

  // `omarchy-shell shell call lonefox.omaearth home`
  function home() {
    if (!root.opened) root.open("{}")
    view.goHome(true)
    return "ok"
  }

  // `omarchy-shell shell call lonefox.omaearth status`
  function status() {
    return view.statusJson()
  }

  function pickScreen() {
    var name = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++) if (screens[i].name === name) return screens[i]
    return screens.length ? screens[0] : null
  }

  PanelWindow {
    id: panel
    visible: root.opened
    screen: root.targetScreen
    anchors { top: true; bottom: true; left: true; right: true }
    color: Commons.Color.background
    WlrLayershell.namespace: "omarchy-omaearth"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore

    EarthView {
      id: view
      anchors.fill: parent
      onCloseRequested: root.dismiss()
    }
  }
}
