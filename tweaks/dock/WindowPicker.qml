import QtQuick
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A single picker per monitor. No delegates or captures while closed.
BorderSurface {
  id: picker
  required property var dock
  required property bool vertical
  required property int available
  required property int depth
  signal menuRequested(var client, var sourceSlot)
  property Item slot: null
  readonly property var app: slot ? slot.modelData : null
  readonly property var clients: app ? app.previewWindows : []
  readonly property color ink: Commons.Color.popups.text
  readonly property int pad: Style.spacing.xs
  readonly property int cardWidth: Math.min(Style.space(196), (vertical ? depth : available) - 2 * padding)
  readonly property int cardHeight: Math.min(Style.space(132), (vertical ? available : depth) - 2 * padding)
  readonly property int stride: (vertical ? cardHeight : cardWidth) + pad
  readonly property int capacity: Math.max(1, Math.floor((available - 2 * padding + pad) / stride))
  readonly property int span: Math.max(0, Math.min(capacity, clients.length) * stride - pad)
  visible: !!slot && clients.length > 1
  width: (vertical ? cardWidth : span) + 2 * padding
  height: (vertical ? span : cardHeight) + 2 * padding
  padding: pad + Style.normalBorderWidth
  color: Commons.Color.popups.background
  radius: Style.cornerRadius
  borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Style.normalBorderWidth)

  // Reset outside the model update so closing a window cannot re-enter
  // the binding that supplied its own app.
  onClientsChanged: if (slot && clients.length < 2) Qt.callLater(clearSingle)
  function clearSingle() {
    if (clients.length < 2) slot = null
  }
  onSlotChanged: cards.positionViewAtBeginning()
  HoverHandler { id: over }
  Timer {
    interval: 220
    running: picker.visible && !over.hovered && !picker.slot?.hovered
    onTriggered: picker.slot = null
  }

  ListView {
    id: cards
    anchors.fill: parent
    anchors.margins: picker.padding
    orientation: picker.vertical ? ListView.Vertical : ListView.Horizontal
    spacing: picker.pad
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    model: picker.visible ? picker.clients.length : 0
    cacheBuffer: 0
    WheelHandler {
      enabled: cards.count > picker.capacity
      onWheel: event => {
        const step = (event.angleDelta.y || event.angleDelta.x) > 0 ? -picker.stride : picker.stride
        if (picker.vertical) cards.contentY = Math.max(0, Math.min(cards.contentHeight - cards.height, cards.contentY + step))
        else cards.contentX = Math.max(0, Math.min(cards.contentWidth - cards.width, cards.contentX + step))
        event.accepted = true
      }
    }
    delegate: Rectangle {
      id: card
      required property int index
      readonly property var client: picker.clients[index] || null
      readonly property var handle: client?.toplevel ?? null
      width: picker.cardWidth
      height: picker.cardHeight
      radius: Style.cornerRadius
      color: hit.containsMouse ? Style.selectedFillFor(picker.ink, Commons.Color.accent) : Qt.alpha(picker.ink, 0.055)
      border.width: hit.containsMouse ? Style.space(2) : 0
      border.color: Commons.Color.accent

      Item {
        anchors { top: parent.top; left: parent.left; right: parent.right; bottom: title.top; margins: picker.pad }
        Image {
          anchors.centerIn: parent
          width: Style.space(36)
          height: width
          visible: !still.hasContent
          source: picker.app ? picker.dock.iconFor(picker.app) : ""
        }
        ScreencopyView {
          id: still
          anchors.centerIn: parent
          constraintSize: Qt.size(parent.width, parent.height)
          captureSource: card.handle
          paintCursor: false
          live: false
        }
      }
      Text {
        id: title
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: Style.spacing.sm }
        text: card.handle?.title || card.handle?.appId || ""
        textFormat: Text.PlainText
        color: picker.ink
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
      MouseArea {
        id: hit
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        property string pressedAddress
        onPressed: pressedAddress = card.client?.address || ""
        onClicked: function(event) {
          if (!card.handle || !pressedAddress || pressedAddress !== card.client.address) return
          if (event.button === Qt.RightButton) picker.menuRequested(card.client, picker.slot)
          else picker.dock.bringForward(card.client)
          picker.slot = null
        }
      }
      // Replace the button if the card changes during a press so the
      // release cannot close a different window.
      Repeater {
        model: card.handle ? [card.handle] : []
        delegate: PanelActionButton {
          required property var modelData
          anchors { right: parent.right; top: parent.top; margins: picker.pad }
          iconText: "󰅖"
          onClicked: if (modelData && modelData === card.handle) modelData.close()
        }
      }
    }
  }
}
