import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Item {
  id: root
  property var shell: null
  property var manifest: null
  property bool opened: false
  property int token: 0
  property string address: ""
  property int px: 0
  property int py: 0
  property string layoutMode: "single"
  property bool floating: false
  property int header: -1
  property bool fromDock: false
  property bool parked: false
  property bool pinned: false
  property bool maximized: false
  property string page: ""
  property int selected: -1
  readonly property var actions: {
    if (page === "swap") return ["back", "", "left", "right", "up", "down"]
    if (page === "workspace") return ["back", "", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10"]
    var extras = header >= 0 ? ["header"] : []
    if (fromDock) extras.push("dock")
    if (parked) return ["show", ""].concat(extras, ["", "close"])
    var layout = floating ? ["tile"] : ["float"]
    if (layoutMode === "split") layout.unshift("split")
    if (layoutMode !== "single") layout.push("swap")
    return layout.concat(["workspace"], extras, ["", pinned ? "unpin" : "pin",
      maximized ? "restore" : "maximize", "full", "minimize", "", "close"])
  }
  readonly property var shortcuts: ({
    split: "Win + J", tile: "Win + T", float: "Win + T",
    maximize: "Win + Alt + F", restore: "Win + Alt + F", full: "Win + F",
    minimize: "Win + M", close: "Win + W", back: "←",
    left: "Win + Shift + ←", right: "Win + Shift + →",
    up: "Win + Shift + ↑", down: "Win + Shift + ↓"
  })
  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  function choose(key) {
    if (!key || !opened) return
    if (key === "swap" || key === "workspace" || key === "back") {
      selected = -1
      page = key === "back" ? "" : key
      return
    }
    opened = false
    Quickshell.execDetached(["hyprctl", "eval",
      "o.kuraeowTitleAction(" + token + ",'" + key + "')"])
  }
  function walk(delta) {
    var n = actions.length
    var i = selected < 0 && delta < 0 ? 0 : selected
    do { i = (i + n + delta) % n } while (!actions[i])
    selected = i
  }
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event.name === "configreloaded" || event.name === "workspace" ||
          (event.name === "closewindow" && "0x" + event.data === root.address)) root.opened = false
      if (event.name !== "custom") return
      var a = String(event.data).split(":")
      if (a[0] !== "kuraeow-title" || a.length !== 12) return
      root.token = Number(a[1])
      root.px = Number(a[2])
      root.py = Number(a[3])
      root.floating = a[4] === "1"
      root.pinned = a[5] === "1"
      root.maximized = a[6] === "1"
      root.address = a[7]
      root.layoutMode = a[8]
      root.header = Number(a[9])
      root.fromDock = a[10] === "1"
      root.parked = a[11] === "1"
      root.page = ""
      root.selected = -1
      root.opened = true
    }
  }
  OverlayWindow {
    id: overlay
    shown: root.opened
    WlrLayershell.namespace: "kuraeow-title-menu"
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.AllButtons
      onPressed: root.opened = false
    }
    BorderSurface {
      id: menu
      readonly property int pad: Style.space(6)
      x: Math.max(pad, Math.min(root.px - width + Style.space(24), overlay.width - width - pad))
      // Keep the pointer outside the menu on open, especially above a bottom dock.
      readonly property int offset: Style.space(root.fromDock ? 34 : 14)
      y: Math.max(pad, Math.min(overlay.height - height - pad,
          root.py + offset + height + pad <= overlay.height ? root.py + offset : root.py - height - offset))
      width: Math.min(overlay.width - 2 * pad, Style.space(342))
      height: Math.min(overlay.height - 2 * pad, rows.implicitHeight + 2 * pad)
      radius: Style.cornerRadius
      color: Commons.Color.popups.background
      borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.space(2))
      focus: true
      Keys.onEscapePressed: root.opened = false
      Keys.onDownPressed: root.walk(1)
      Keys.onUpPressed: root.walk(-1)
      Keys.onLeftPressed: if (root.page) root.choose("back")
      Keys.onReturnPressed: root.choose(root.actions[root.selected])
      Flickable {
        anchors.fill: parent
        anchors.margins: menu.pad
        contentHeight: rows.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
          id: rows
          width: parent.width
          Repeater {
            model: root.actions
            Item {
              required property string modelData
              required property int index
              width: rows.width
              height: modelData ? Style.spacing.popupRowHeight : Style.space(11)
              Rectangle {
                visible: !modelData
                anchors.centerIn: parent
                width: parent.width - 2 * Style.spacing.controlPaddingX
                height: 1
                color: Qt.alpha(Commons.Color.popups.text, 0.2)
              }
              PopupMenuRow {
                visible: !!modelData
                text: !modelData ? "" : Number(modelData) ? strings.t("slot").arg(modelData) : strings.t(modelData === "unpin" ? "pin" : modelData)
                checked: modelData === "unpin" || (modelData === "header" && root.header === 1)
                highlighted: root.selected === index
                submenu: modelData === "dock" || modelData === "swap" || modelData === "workspace"
                onTriggered: root.choose(modelData)
                onHoveredChanged: if (hovered) root.selected = -1
                Text {
                  anchors.right: parent.right
                  anchors.rightMargin: Style.spacing.controlPaddingX
                  anchors.verticalCenter: parent.verticalCenter
                  text: Number(modelData) ? "Win + Shift + " + (Number(modelData) % 10) : root.shortcuts[modelData] || ""
                  textFormat: Text.PlainText
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  color: Commons.Color.popups.text
                  opacity: 0.58
                }
              }
            }
          }
        }
      }
    }
  }
}
