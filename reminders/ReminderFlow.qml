import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Item {
  id: root
  property var shell: null
  property var manifest: null
  property bool opened: false
  property string editing: ""
  property double originalTime: 0
  property bool task: false
  property bool wasTask: false
  property bool dated: false
  property bool notify: false
  property bool delivered: false
  property bool calendar: false
  property string errorText: ""
  readonly property int gap: Style.space(8)
  readonly property int rowHeight: Math.max(Style.space(36), Style.font.heading + gap * 2)
  readonly property color ink: Commons.Color.menu.text
  readonly property color accent: Commons.Color.menu.border
  readonly property color background: Commons.Color.menu.background
  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function setDay(offset) {
    var d = new Date()
    d.setDate(d.getDate() + offset)
    day.text = Qt.formatDate(d, "dd.MM.yyyy")
    errorText = ""
  }

  function open(payloadJson) {
    if (save.running) return
    opened = true
    var record = JSON.parse(payloadJson || "{}")
    editing = record.unit || ""
    originalTime = Number(record.at || 0) * 1000
    wasTask = !!record.task
    task = wasTask
    dated = !!originalTime
    notify = wasTask ? !!record.notify : !!editing && originalTime > Date.now()
    delivered = !!record.delivered
    calendar = !!editing || task
    errorText = ""
    delay.text = ""
    message.text = record.message || ""
    var d = new Date(originalTime ? originalTime : Date.now() + 3600000)
    day.text = Qt.formatDate(d, "dd.MM.yyyy")
    clock.text = Qt.formatTime(d, "HH:mm")
    Qt.callLater(function() { if (root.editing || root.task) { message.forceActiveFocus(); message.cursorPosition = message.length } else delay.forceActiveFocus() })
  }

  function close() { opened = false }
  function dismiss() {
    close()
    if (shell) shell.hide(manifest ? manifest.id : "omarchy.reminders")
  }
  function toggle() { if (opened) dismiss(); else open("{}") }

  function submit() {
    if (save.running) return
    var at = 0
    if (task && !message.text.trim()) {
      errorText = strings.t("needText")
      return
    }
    if (task && !dated) at = 0
    else if (calendar) {
      var parts = day.text.split(".")
      var hm = clock.text.split(":")
      var d = new Date(+parts[2], +parts[1] - 1, +parts[0], +hm[0], +hm[1])
      if (Qt.formatDateTime(d, "dd.MM.yyyy HH:mm") === day.text + " " + clock.text)
        at = d.getTime()
      if (editing && at === Math.floor(originalTime / 60000) * 60000) at = originalTime
    } else if (/^[0-9]{1,7}$/.test(delay.text)) {
      at = Date.now() + Number(delay.text) * 60000
    }
    var needsFuture = !task || (dated && notify && !(wasTask && delivered && at === originalTime))
    if ((needsFuture && !(at > Date.now())) || (task && dated && !(at > 0))) {
      errorText = strings.t("invalid")
      return
    }
    errorText = ""
    var args = [String(Math.floor(at / 1000)), message.text]
    if (task) args = ["task", "save", editing].concat(args, [dated && notify ? "1" : "0"])
    else if (wasTask && editing) args = ["task", "reminder", editing].concat(args)
    else args = (editing ? ["edit", editing] : ["create"]).concat(args)
    save.command = ["/usr/bin/python3", Quickshell.env("HOME") + "/.local/lib/kuraeow.reminders/remind.py"].concat(args)
    save.running = true
  }

  Process {
    id: save
    onExited: function(code) {
      if (code === 0) root.dismiss()
      else root.errorText = strings.t("error")
    }
  }

  OverlayWindow {
    id: panel
    shown: root.opened
    WlrLayershell.namespace: "omarchy-reminders"
    Rectangle { anchors.fill: parent; color: Commons.Color.menu.scrim }
    MouseArea { anchors.fill: parent; onClicked: root.dismiss() }
    BorderSurface {
      id: card
      anchors.centerIn: parent
      width: Math.min(Style.space(410), panel.width - 2 * Style.gapsOut)
      height: form.implicitHeight + contentTopInset + contentBottomInset
      radius: Style.cornerRadius
      color: root.background
      borderSpec: Border.surfaceSpec("menu", "border", root.accent, Style.space(2))
      padding: Style.spacing.panelPadding
      MouseArea { anchors.fill: parent; onClicked: {} }
      Column {
        id: form
        x: card.contentLeftInset
        y: card.contentTopInset
        width: card.width - card.contentLeftInset - card.contentRightInset
        spacing: root.gap
        enabled: !save.running
        Keys.onEscapePressed: root.dismiss()
        Row {
          spacing: root.gap
          Repeater {
            model: [strings.t("kindTask"), strings.t("kindReminder")]
            Button {
              required property int index
              required property string modelData
              height: root.rowHeight
              width: (form.width - root.gap) / 2
              text: modelData
              selected: root.task === (index === 0)
              bordered: true
              onClicked: {
                root.task = index === 0
                root.calendar = root.task || root.dated
                root.errorText = ""
                if (root.task || root.calendar) message.forceActiveFocus()
                else delay.forceActiveFocus()
              }
            }
          }
        }
        component Option: Item {
          property string label
          property bool checked
          signal changedByUser()
          width: form.width
          height: root.rowHeight
          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: parent.label
            color: root.ink
            font.family: Style.font.menuFamily
            font.pixelSize: Style.font.heading
          }
          ToggleSwitch {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            checked: parent.checked
            onToggled: parent.changedByUser()
          }
        }
        Option {
          visible: root.task
          label: strings.t("deadline")
          checked: root.dated
          onChangedByUser: { root.dated = !root.dated; root.errorText = "" }
        }
        Row {
          visible: !root.task
          spacing: root.gap
          Button {
            height: root.rowHeight
            bordered: true
            width: (form.width - root.gap) / 2
            text: strings.t("delay")
            selected: !root.calendar
            onClicked: { root.calendar = false; root.errorText = ""; delay.forceActiveFocus() }
          }
          Button {
            height: root.rowHeight
            bordered: true
            width: (form.width - root.gap) / 2
            text: strings.t("date")
            selected: root.calendar
            onClicked: { root.calendar = true; root.errorText = ""; day.forceActiveFocus(); day.selectAll() }
          }
        }
        TextField {
          id: delay
          height: root.rowHeight
          onTextEdited: root.errorText = ""
          width: form.width
          visible: !root.task && !root.calendar
          placeholderText: I18n.t("reminders.minutesPrompt")
          validator: RegularExpressionValidator { regularExpression: /[0-9]{0,7}/ }
          onAccepted: message.forceActiveFocus()
          KeyNavigation.tab: message
          Keys.onRightPressed: function(event) {
            if (text.length) { event.accepted = false; return }
            root.calendar = true
            day.forceActiveFocus()
            day.selectAll()
          }
        }
        Row {
          visible: root.calendar && (!root.task || root.dated)
          spacing: root.gap
          TextField {
            id: day
            height: root.rowHeight
            onTextEdited: root.errorText = ""
            width: (form.width - root.gap) * 0.62
            inputMask: "99.99.9999;_"
            onAccepted: { clock.forceActiveFocus(); clock.selectAll() }
            KeyNavigation.tab: clock
          }
          TextField {
            id: clock
            height: root.rowHeight
            onTextEdited: root.errorText = ""
            width: (form.width - root.gap) * 0.38
            inputMask: "99:99;_"
            onAccepted: message.forceActiveFocus()
            KeyNavigation.tab: message
          }
        }
        Row {
          visible: root.calendar && (!root.task || root.dated)
          spacing: root.gap
          Repeater {
            model: [strings.t("today"), strings.t("tomorrow")]
            Button {
              height: root.rowHeight
              bordered: true
              required property int index
              required property string modelData
              text: modelData
              width: (form.width - root.gap) / 2
              onClicked: { root.setDay(index); clock.forceActiveFocus(); clock.selectAll() }
            }
          }
        }
        Option {
          visible: root.task && root.dated
          label: strings.t("notify")
          checked: root.notify
          onChangedByUser: { root.notify = !root.notify; root.errorText = "" }
        }
        TextField {
          id: message
          height: root.rowHeight
          onTextEdited: root.errorText = ""
          width: form.width
          placeholderText: root.task ? strings.t("taskText") : I18n.t("reminders.messagePrompt")
          maximumLength: 1024
          onAccepted: root.submit()
          KeyNavigation.tab: root.calendar ? day : delay
        }
        Text {
          visible: !!root.errorText
          text: root.errorText
          color: root.ink
          font.family: Style.font.menuFamily
          font.pixelSize: Style.font.heading
        }
        Button {
          width: form.width
          height: root.rowHeight
          text: strings.t(root.editing ? "update" : root.task ? "addTask" : "save")
          background: Commons.Color.accent
          foreground: hot ? Commons.Color.foreground :
                      (Util.luminance(background) > 0.179 ? "black" : "white")
          iconText: "󰄬"
          onClicked: root.submit()
        }
      }
    }
  }
}
