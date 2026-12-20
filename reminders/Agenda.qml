import QtQuick
import Qt.labs.folderlistmodel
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
  property var tasks: []
  property bool taskTab: true
  property bool expanded: false
  readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/kuraeow.reminders/"
  readonly property var todo: tasks.filter(t => !t.done)
  readonly property var completed: tasks.filter(t => t.done)
  readonly property int total: todo.length + records.length

  // Keep the badge current while the panel is closed, including after login.
  Component.onCompleted: refresh()
  FolderListModel {
    folder: "file://" + root.stateDir + "pending/"
    nameFilters: ["*.message", "*.delivered"]
    showDirs: false
    onCountChanged: if (!root.opened) reminderUpdate.restart()
  }
  Timer { id: reminderUpdate; interval: 150; onTriggered: root.refresh() }
  FileView {
    id: tabState
    path: root.stateDir + "active-tab"
    printErrors: false
    onLoaded: root.taskTab = text().trim() !== "reminders"
  }
  FileView {
    id: taskFile
    path: root.stateDir + "tasks.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        var data = JSON.parse(text() || "{}")
        root.tasks = Object.keys(data).map(k => data[k]).sort((a,b) => (a.at || Infinity) - (b.at || Infinity))
      } catch (e) { root.problem = words.t("loadError") }
    }
  }
  function choose(tasks) {
    taskTab = tasks
    pending = ""
    tabState.setText(tasks ? "tasks" : "reminders")
  }
  function change(action, unit) {
    if (remove.running) return
    remove.command = ["/usr/bin/python3", Quickshell.env("HOME") + "/.local/lib/kuraeow.reminders/remind.py", "task", action, unit]
    remove.running = true
  }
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
    if (opened) { taskFile.reload(); refresh() }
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
      root.problem = code === 0 ? "" : words.t("changeError")
      root.pending = ""
      taskFile.reload()
      root.refresh()
    }
  }
  function cancel(unit) {
    if (remove.running) return
    if (pending !== unit) { pending = unit; return }
    if (taskTab) { change("delete", unit); return }
    remove.command = ["/usr/bin/python3", Quickshell.env("HOME") + "/.local/lib/kuraeow.reminders/remind.py", "cancel", unit]
    remove.running = true
  }
  function edit(record) {
    close()
    Quickshell.execDetached(["omarchy-shell", "shell", "summon", "omarchy.reminders", JSON.stringify(Object.assign({}, record || {}, {task: taskTab}))])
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
    labelText: root.total ? String(root.total) : ""
    tooltipText: words.t("agenda")
    onPressed: root.toggle()
  }
  component Label: Text {
    textFormat: Text.PlainText
    color: root.ink
    font.family: Style.font.family
    font.pixelSize: Style.font.heading
  }
  component TaskRow: Item {
    id: taskRow
    required property var modelData
    readonly property bool confirming: root.pending === modelData.unit
    readonly property bool overdue: !modelData.done && modelData.at > 0 && modelData.at * 1000 <= root.now
    width: parent.width
    height: Math.max(check.height, details.implicitHeight) + root.gap * 2
    Rectangle { width: parent.width; height: 1; color: Qt.alpha(root.ink, 0.18) }
    PanelActionButton {
      id: check
      y: root.gap
      iconText: taskRow.modelData.done ? "󰄲" : "󰄱"
      tooltipText: words.t(taskRow.modelData.done ? "undo" : "done")
      enabled: !remove.running
      onClicked: root.change(taskRow.modelData.done ? "undo" : "done", taskRow.modelData.unit)
    }
    Column {
      id: details
      anchors.left: check.right
      anchors.leftMargin: root.gap
      anchors.right: actions.left
      anchors.rightMargin: root.gap
      y: root.gap + Math.max(0, (check.height - implicitHeight) / 2)
      spacing: Style.space(4)
      Label {
        width: parent.width
        text: taskRow.confirming ? words.t("confirm") : taskRow.modelData.message
        wrapMode: Text.Wrap
        font.strikeout: taskRow.modelData.done && !taskRow.confirming
        opacity: taskRow.modelData.done ? 0.65 : 1
      }
      Label {
        visible: !!taskRow.modelData.at && !taskRow.modelData.done && !taskRow.confirming
        width: parent.width
        wrapMode: Text.Wrap
        text: visible ? root.dateLabel(taskRow.modelData.at) + (taskRow.overdue ? " · " + words.t("overdue") : taskRow.modelData.notify ? "  󰂚" : "") : ""
        font.pixelSize: Style.font.caption
        color: taskRow.overdue ? Commons.Color.accent : root.ink
        font.bold: taskRow.overdue
        opacity: taskRow.overdue ? 1 : 0.65
      }
    }
    Row {
      id: actions
      y: root.gap
      anchors.right: parent.right
      PanelActionButton {
        visible: taskRow.confirming || !taskRow.modelData.done
        iconText: taskRow.confirming ? "󰄬" : "󰏫"
        fontSize: Math.round(Style.font.icon * 0.85)
        size: cross.size
        tooltipText: words.t(taskRow.confirming ? "delete" : "edit")
        onClicked: taskRow.confirming ? root.cancel(taskRow.modelData.unit) : root.edit(taskRow.modelData)
      }
      PanelActionButton {
        id: cross
        iconText: "󰅖"
        tooltipText: words.t(taskRow.confirming ? "cancel" : "delete")
        onClicked: { if (taskRow.confirming) root.pending = ""; else root.cancel(taskRow.modelData.unit) }
      }
    }
  }
  KeyboardPanel {
    id: popup
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: popup.loadedContent
    contentWidth: popup.fittedContentWidth(Style.space(395))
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
        Row {
          spacing: Style.space(20)
          Repeater {
            model: [words.t("tasks"), words.t("title")]
            Item {
              required property int index
              required property string modelData
              readonly property bool current: root.taskTab === (index === 0)
              height: header.height
              width: caption.implicitWidth
              Label {
                id: caption
                anchors.verticalCenter: parent.verticalCenter
                text: parent.modelData + " " + (parent.index === 0 ? root.todo.length : root.records.length)
                font.bold: true
                opacity: parent.current || hit.containsMouse ? 1 : 0.58
              }
              Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: Style.space(2)
                visible: parent.current
                color: Commons.Color.accent
              }
              MouseArea {
                id: hit
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.choose(parent.index === 0)
              }
            }
          }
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
            visible: !!root.problem || (root.taskTab ? !root.todo.length : !root.records.length)
            text: root.problem || (root.taskTab ? words.t("emptyTasks") : query.running ? "…" : words.t("empty"))
            opacity: 0.7
            topPadding: root.gap; bottomPadding: root.gap
          }
          Repeater {
            model: root.taskTab ? root.todo : []
            TaskRow {}
          }
          Button {
            visible: root.taskTab && root.completed.length > 0
            width: body.width
            height: Style.space(30)
            text: words.t("completed") + " (" + root.completed.length + ")"
            iconText: root.expanded ? "󰅀" : "󰅂"
            onClicked: root.expanded = !root.expanded
          }
          Repeater {
            model: root.taskTab && root.expanded ? root.completed : []
            TaskRow {}
          }
          Repeater {
            model: root.taskTab ? [] : root.records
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
