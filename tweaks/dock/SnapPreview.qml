import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Commons as Commons

PanelWindow {
  id: panel
  property var box: []
  readonly property color ink: Commons.Color.popups.text
  visible: box.length === 8
  anchors { left: true; right: true; top: true; bottom: true }
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  mask: Region {}
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  WlrLayershell.namespace: "kuraeow-snap"

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event.name === "configreloaded" || event.name === "workspace") panel.box = []
      if (event.name !== "custom") return
      const fields = String(event.data).split(":")
      if (fields[0] !== "kuraeow-snap") return
      const output = Quickshell.screens.find(s => s.name === fields[1])
      if (!output || fields.length !== 10) { panel.box = []; return }
      panel.screen = output
      panel.box = fields.slice(2).map(Number)
    }
  }

  Rectangle {
    x: panel.box[0] || 0
    y: panel.box[1] || 0
    width: panel.box[2] || 0
    height: panel.box[3] || 0
    color: Qt.alpha(panel.ink, 0.15)
    border.color: Qt.alpha(panel.ink, 0.8)
    border.width: 2
  }
  Rectangle {
    x: panel.box[4] || 0
    y: panel.box[5] || 0
    width: panel.box[6] || 0
    height: panel.box[7] || 0
    color: panel.ink
  }
}
