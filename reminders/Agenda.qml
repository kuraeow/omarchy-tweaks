import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root
  moduleName: "kuraeow.agenda"
  ipcTarget: moduleName
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight
  readonly property color ink: Commons.Color.popups.text
  readonly property int gap: Style.space(8)
  property var records: []
  property bool queued: false
  property string pending: ""
  property string problem: ""
  property double now: Date.now()
  Commons.Translations { id: words; directory: Qt.resolvedUrl("i18n") }

  function refresh() {
    now = Date.now()
    if (query.running) queued = true
    else query.running = true
  }
  onOpenedChanged: {
    pending = ""
    problem = ""
    if (opened) refresh()
  }
  Timer { interval: 15000; running: root.opened; repeat: true; onTriggered: root.refresh() }
  Process {
    id: query
    command: ["/usr/bin/python3", Quickshell.env("HOME") + "/.local/lib/kuraeow.reminders/remind.py", "list"]
    onExited: function(code) {
      if (code !== 0) root.problem = words.t("loadError")
      if (root.queued) { root.queued = false; Qt.callLater(root.refresh) }
    }
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var items = JSON.parse(text).reminders.sort(function(a, b) { return a.at - b.at })
          if (root.problem === words.t("loadError")) root.problem = ""
          if (JSON.stringify(items.map(function(r) { return [r.unit, r.delivered, r.at, r.label] })) !==
              JSON.stringify(root.records.map(function(r) { return [r.unit, r.delivered, r.at, r.label] }))) root.records = items
        } catch (err) { root.problem = words.t("loadError") }
      }
    }
  }
  Process {
    id: remove
    onExited: function(code) {
      root.problem = code === 0 ? "" : words.t("deleteError")
      root.pending = ""
      root.refresh()
    }
  }
  function cancel(unit) {
    if (remove.running) return
    if (pending !== unit) { pending = unit; return }
    remove.command = ["/usr/bin/python3", Quickshell.env("HOME") + "/.local/lib/kuraeow.reminders/remind.py", "cancel", unit]
    remove.running = true
  }
  function edit(record) {
    close()
    Quickshell.execDetached(["omarchy-shell", "shell", "summon", "omarchy.reminders", JSON.stringify(record || {})])
  }
  function dateLabel(at) {
    var d = new Date(at * 1000)
    var today = new Date(now)
    var tomorrow = new Date(now)
    tomorrow.setDate(today.getDate() + 1)
    var label = d.toDateString() === today.toDateString() ? words.t("today") :
                d.toDateString() === tomorrow.toDateString() ? words.t("tomorrow") :
                d.toLocaleString(Qt.locale(Commons.I18n.formatLocale), d.getFullYear() === today.getFullYear() ? "d MMMM" : "d MMMM yyyy")
    return label + ", " + Qt.formatTime(d, "HH:mm")
  }
  function remaining(at) {
    var m = Math.floor((at * 1000 - now) / 60000)
    if (m < 1) return words.t("soon")
    var parts = []
    if (m >= 1440) parts.push(Math.floor(m / 1440) + " " + words.t("days"))
    if (m % 1440 >= 60) parts.push(Math.floor(m / 60) % 24 + " " + words.t("hours"))
    if (m < 1440 && m % 60) parts.push(m % 60 + " " + words.t("minutes"))
    return words.t("in") + " " + parts.join(" ")
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    slotSize: Style.bar.statusSlot
    text: "󰢌"
    tooltipText: words.t("title")
    onPressed: root.toggle()
  }
  component Label: Text {
    textFormat: Text.PlainText
    color: root.ink
    font.family: Style.font.family
    font.pixelSize: Style.font.heading
  }
  KeyboardPanel {
    id: popup
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: popup.loadedContent
    contentWidth: popup.fittedContentWidth(Style.space(365))
    contentHeight: popup.fittedContentHeight(popup.loadedContentHeight, Style.space(550))
    content: PanelKeyCatcher {
      anchors.fill: parent
      implicitHeight: header.height + root.gap + body.implicitHeight
      onCloseRequested: { if (root.pending) root.pending = ""; else root.close() }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text) { if (text === "+") root.edit(null) }
      Item {
        id: header
        width: parent.width
        height: add.height
        Label {
          anchors.verticalCenter: parent.verticalCenter
          text: words.t("title")
          font.bold: true
          font.pixelSize: Math.max(Style.font.title, Style.font.heading)
        }
        PanelActionButton {
          id: add
          anchors.right: parent.right
          iconText: "+"
          tooltipText: words.t("add")
          onClicked: root.edit(null)
        }
      }
      Flickable {
        anchors.top: header.bottom
        anchors.topMargin: root.gap
        anchors.bottom: parent.bottom
        width: parent.width
        contentHeight: body.implicitHeight
        contentWidth: width
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
          id: body
          width: parent.width
          Label {
            visible: !!root.problem || !root.records.length
            text: root.problem || (query.running ? "…" : words.t("empty"))
            opacity: 0.7
            topPadding: root.gap; bottomPadding: root.gap
          }
          Repeater {
            model: root.records
            Column {
              id: row
              required property var modelData
              readonly property bool confirming: root.pending === modelData.unit
              width: body.width
              spacing: Style.space(4)
              Rectangle { width: parent.width; height: 1; color: Qt.alpha(root.ink, 0.18) }
              Item {
                width: parent.width
                height: controls.height
                Label {
                  anchors.verticalCenter: parent.verticalCenter
                  text: row.confirming ? words.t("confirm") : root.dateLabel(row.modelData.at)
                  font.bold: true
                  color: root.ink
                }
                Row {
                  id: controls
                  anchors.right: parent.right
                  PanelActionButton {
                    iconText: row.confirming ? "󰄬" : "󰏫"
                    size: closeButton.size
                    fontSize: Math.round(Style.font.icon * 0.85)
                    tooltipText: words.t(row.confirming ? "delete" : "edit")
                    onClicked: { if (row.confirming) root.cancel(row.modelData.unit); else root.edit(row.modelData) }
                  }
                  PanelActionButton {
                    id: closeButton
                    iconText: "󰅖"
                    tooltipText: words.t(row.confirming ? "cancel" : "delete")
                    enabled: !remove.running
                    onClicked: { if (row.confirming) root.pending = ""; else root.cancel(row.modelData.unit) }
                  }
                }
              }
              Label {
                width: parent.width
                font.pixelSize: Style.font.body
                text: row.modelData.label
                wrapMode: Text.Wrap
              }
              Label {
                text: row.modelData.delivered ? words.t("delivered") : root.remaining(row.modelData.at)
                font.pixelSize: Style.font.caption
                opacity: 0.65
                bottomPadding: root.gap
              }
            }
          }
        }
      }
    }
  }
}
