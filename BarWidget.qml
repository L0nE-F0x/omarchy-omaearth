import QtQuick
import qs.Ui

// Bar launcher for OmaEarth. The overlay covers the bar while open;
// Escape or Super+Alt+E closes it.
BarWidget {
  id: root
  moduleName: "lonefox.omaearth"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰑱" // nf-md-satellite_variant
    tooltipText: "OmaEarth — 3D Globe & Live Atlas (Super+Alt+E)"
    onPressed: function(b) {
      if (root.bar) root.bar.run("omarchy-shell shell toggle lonefox.omaearth '{}'")
    }
  }
}
