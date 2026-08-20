import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// Kimai time tracking on the bar. All talk with the Kimai REST API happens
// in `bin/kimai-panel` (curl + jq) — one process spawn per refresh, same
// pattern as erruviel.docker. The bar shows a timer glyph plus the elapsed
// time of the running timesheet; the panel starts/stops entries by project
// and activity, and restarts recent ones with one click.
//
// Credentials live in ~/.config/omarchy/kimai.conf (URL= / TOKEN=, chmod
// 600) so the token never ends up in shell.json.
Panel {
  id: root
  moduleName: "erruviel.kimai"
  ipcTarget: "erruviel.kimai"

  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property color dim: Qt.darker(barForeground, 1.4)
  readonly property color urgent: bar && bar.urgent !== undefined ? bar.urgent : "#cc6666"
  readonly property color faint: Qt.rgba(barForeground.r, barForeground.g, barForeground.b, 0.25)

  readonly property string panelScript: Qt.resolvedUrl("../bin/kimai-panel").toString().replace(/^file:\/\//, "")

  property var info: ({})
  readonly property string state: info.state || "loading"
  readonly property bool ok: state === "ok"
  readonly property var active: info.active || null
  readonly property bool running: active !== null
  readonly property var projects: info.projects || []
  readonly property var activities: info.activities || []
  readonly property var recent: info.recent || []
  readonly property int todaySeconds: info.todaySeconds || 0

  readonly property bool showTimer: setting("showTimer", "On") !== "Off"
  readonly property int remindIdle: setting("remindIdle", 0)

  // Form state. Project/activity survive a stop so the next start is one
  // click; the description is cleared on start.
  property string selProject: ""
  property string selActivity: ""
  property bool busy: false
  property string lastError: ""
  // Short-lived confirmation after a manual add, so a booked entry is
  // visibly acknowledged instead of the form just resetting.
  property string lastNotice: ""
  property string pendingNotice: ""

  // Manual mode: type the times instead of running a live timer. Date
  // defaults to today; "From" alone starts a timer at that time, "From" +
  // "To" books a finished entry.
  property bool manual: false
  property string manualDate: ""

  // Editing an existing entry reuses the manual form; null = creating.
  property var editing: null
  readonly property bool isEditing: editing !== null
  property var pendingDelete: null

  // Inline month picker under the date button.
  property bool pickerOpen: false
  property int pickerYear: new Date().getFullYear()
  property int pickerMonth: new Date().getMonth()

  readonly property var weekdayNames: ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
  readonly property var pickerCells: {
    var first = new Date(pickerYear, pickerMonth, 1)
    var lead = (first.getDay() + 6) % 7            // Monday-first offset
    var days = new Date(pickerYear, pickerMonth + 1, 0).getDate()
    var cells = []
    for (var i = 0; i < lead; i++) cells.push({ day: 0, iso: "" })
    for (var d = 1; d <= days; d++) {
      var iso = pickerYear + "-" + (pickerMonth < 9 ? "0" : "") + (pickerMonth + 1) + "-" + (d < 10 ? "0" : "") + d
      cells.push({ day: d, iso: iso })
    }
    while (cells.length % 7 !== 0) cells.push({ day: 0, iso: "" })
    return cells
  }

  function togglePicker() {
    if (!pickerOpen) {
      var d = dateOk(manualDate) ? new Date(manualDate + "T00:00:00") : new Date()
      pickerYear = d.getFullYear()
      pickerMonth = d.getMonth()
    }
    pickerOpen = !pickerOpen
  }
  function movePickerMonth(delta) {
    var d = new Date(pickerYear, pickerMonth + delta, 1)
    pickerYear = d.getFullYear()
    pickerMonth = d.getMonth()
  }
  function pickDate(iso) {
    manualDate = iso
    pickerOpen = false
  }
  function dateLabel(iso) {
    if (!dateOk(iso)) return "Pick a date"
    if (iso === todayIso()) return "Today"
    var y = new Date(); y.setDate(y.getDate() - 1)
    if (iso === Qt.formatDate(y, "yyyy-MM-dd")) return "Yesterday"
    return Qt.formatDate(new Date(iso + "T00:00:00"), "ddd d MMM")
  }

  // Connection settings editor. Opens by itself when there is nothing to
  // show otherwise (no config, rejected token); the gear toggles it anytime.
  property bool settingsOpen: false
  property var config: ({})
  property string testResult: ""
  property bool testOk: false
  readonly property bool needsSetup: state === "unconfigured" || state === "unauthorized"
  readonly property bool showSettings: settingsOpen || (needsSetup && state !== "loading")

  function loadConfig() { if (!configProc.running) configProc.running = true }
  function updateConfig(raw) {
    try {
      config = JSON.parse(raw)
      if (!urlField.activeFocus) urlField.text = config.url || ""
    } catch (e) {}
  }
  function toggleSettings() {
    settingsOpen = !settingsOpen
    testResult = ""
    if (settingsOpen) loadConfig()
  }
  function testConnection() {
    if (testProc.running) return
    testResult = "Testing…"; testOk = false
    testProc.command = [panelScript, "config", "test", urlField.text.trim(), tokenField.text.trim()]
    testProc.running = true
  }
  function onTestDone(raw) {
    try {
      var r = JSON.parse(raw)
      testOk = r.ok === true
      testResult = testOk ? "Connected as " + r.user : (r.message || "Failed")
    } catch (e) { testOk = false; testResult = "Failed" }
  }
  function saveConnection() {
    if (saveProc.running) return
    saveProc.command = [panelScript, "config", "set", urlField.text.trim(), tokenField.text.trim()]
    saveProc.running = true
  }
  function onSaveDone(raw, code) {
    try {
      var r = JSON.parse(raw)
      if (r.error) { testOk = false; testResult = r.message || "Save failed"; return }
    } catch (e) {}
    tokenField.text = ""
    settingsOpen = false
    testResult = ""
    info = {}          // force a fresh connect with the new credentials
    loadConfig()
    refreshDetails()
  }

  // Wall clock for the elapsed counter; ticks once a second while running.
  property double nowMs: Date.now()

  // ------------------------------------------------------------- lookups ---
  function projectName(id) {
    for (var i = 0; i < projects.length; i++) if (String(projects[i].id) === String(id)) return projects[i].name
    return ""
  }
  function activityName(id) {
    for (var i = 0; i < activities.length; i++) if (String(activities[i].id) === String(id)) return activities[i].name
    return ""
  }

  readonly property var projectOptions: projects.map(function(p) { return { value: String(p.id), label: p.name } })

  // Activities bound to the chosen project plus global ones (project: null).
  readonly property var activityOptions: {
    var out = []
    for (var i = 0; i < activities.length; i++) {
      var a = activities[i]
      if (a.project === null || String(a.project) === selProject) out.push({ value: String(a.id), label: a.name })
    }
    return out
  }

  readonly property bool manualValid: !manual || (timeOk(fromField.text) && (toField.text.trim() === "" || timeOk(toField.text)))
  readonly property bool canStart: ok && !busy && (!running || isEditing) && selProject !== "" && selActivity !== "" && manualValid

  function timeOk(t) { return /^([01]?\d|2[0-3]):[0-5]\d$/.test(String(t).trim()) }
  function dateOk(t) { return /^\d{4}-\d{2}-\d{2}$/.test(String(t).trim()) }
  function todayIso() { return Qt.formatDate(new Date(), "yyyy-MM-dd") }
  function nowHm() { return Qt.formatTime(new Date(), "HH:mm") }

  function activityValid() {
    for (var i = 0; i < activityOptions.length; i++) if (activityOptions[i].value === selActivity) return true
    return false
  }

  onActivityOptionsChanged: {
    if (activityValid()) return
    selActivity = activityOptions.length === 1 ? activityOptions[0].value : ""
  }

  // ---------------------------------------------------------------- time ---
  readonly property int elapsedSeconds: {
    if (!running) return 0
    var begin = Date.parse(active.begin)
    if (isNaN(begin)) return 0
    return Math.max(0, Math.floor((nowMs - begin) / 1000))
  }

  function hm(seconds) {
    var h = Math.floor(seconds / 3600)
    var m = Math.floor((seconds % 3600) / 60)
    return h + ":" + (m < 10 ? "0" : "") + m
  }
  function hms(seconds) {
    var s = seconds % 60
    return hm(seconds) + ":" + (s < 10 ? "0" : "") + s
  }

  function whenLabel(iso) {
    var d = new Date(iso)
    if (isNaN(d.getTime())) return ""
    var today = new Date(); today.setHours(0, 0, 0, 0)
    var diff = Math.floor((today.getTime() - new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime()) / 86400000)
    var t = Qt.formatTime(d, "HH:mm")
    if (diff === 0) return "today " + t
    if (diff === 1) return "yesterday " + t
    return Qt.formatDate(d, "ddd d MMM") + " " + t
  }

  readonly property string statusText: {
    if (state === "loading") return "Connecting…"
    if (state === "unconfigured") return "Not configured"
    if (state === "unauthorized") return "API token rejected"
    if (state === "offline") return "Kimai unreachable"
    if (busy) return running ? "Stopping…" : "Starting…"
    if (running) return projectName(active.project) + " · " + activityName(active.activity)
    return "No timer running"
  }

  // -------------------------------------------------------------- refresh ---
  function refresh() {
    if (!statusProc.running) statusProc.running = true
  }
  function refreshDetails() {
    if (!detailsProc.running) detailsProc.running = true
  }

  function updateInfo(raw) {
    try {
      var next = JSON.parse(raw)
      if (next && typeof next === "object") {
        // The quick feed omits recent entries; keep the last known list.
        if (!next.recent || next.recent.length === 0) next.recent = info.recent || []
        info = next
        nowMs = Date.now()
        if (isEditing) {
          // leave the form alone
        } else if (running) {
          selProject = String(active.project)
          selActivity = String(active.activity)
        } else if (selProject === "" && next.recent.length > 0) {
          selProject = String(next.recent[0].project)
          selActivity = String(next.recent[0].activity)
        }
      }
    } catch (e) {}
  }

  // -------------------------------------------------------------- actions ---
  function runAction(args) {
    if (busy) return
    busy = true
    lastError = ""
    actionProc.command = [panelScript].concat(args)
    actionProc.running = true
  }

  function start() {
    if (!canStart) return
    if (isEditing) { saveEdit(); return }
    var args = ["start", selProject, selActivity, descField.text.trim()]
    if (manual) {
      var day = dateOk(manualDate) ? manualDate : todayIso()
      var from = fromField.text.trim(), to = toField.text.trim()
      args.push(day + " " + from)
      args.push(to === "" ? "" : day + " " + to)
      pendingNotice = (to === "" ? "Timer started at " + from : "Added " + from + "–" + to)
        + " · " + dateLabel(day) + " · " + projectName(selProject) + " · " + activityName(selActivity)
    }
    runAction(args)
  }

  function isoDate(iso) { return Qt.formatDate(new Date(iso), "yyyy-MM-dd") }
  function isoTime(iso) { return Qt.formatTime(new Date(iso), "HH:mm") }

  function beginEdit(entry) {
    if (busy) return
    editing = entry
    manual = true
    pickerOpen = false
    selProject = String(entry.project)
    Qt.callLater(function() { selActivity = String(entry.activity) })
    manualDate = isoDate(entry.begin)
    fromField.text = isoTime(entry.begin)
    toField.text = entry.end ? isoTime(entry.end) : ""
    descField.text = entry.description || ""
    lastError = ""
  }

  function cancelEdit() {
    editing = null
    manual = false
    pickerOpen = false
    fromField.text = ""
    toField.text = ""
    descField.text = ""
    if (running) { selProject = String(active.project); selActivity = String(active.activity) }
  }

  function saveEdit() {
    var day = dateOk(manualDate) ? manualDate : todayIso()
    var from = fromField.text.trim(), to = toField.text.trim()
    pendingNotice = "Saved #" + editing.id + " · " + dateLabel(day) + " " + from + (to ? "–" + to : "")
      + " · " + projectName(selProject) + " · " + activityName(selActivity)
    runAction(["update", String(editing.id), selProject, selActivity, descField.text.trim(),
               day + " " + from, to === "" ? "" : day + " " + to])
  }

  function requestDelete(entry) {
    if (busy) return
    pendingDelete = entry
  }

  function acceptDelete() {
    if (!pendingDelete) return
    var e = pendingDelete
    pendingDelete = null
    if (isEditing && editing.id === e.id) cancelEdit()
    pendingNotice = "Deleted #" + e.id + " · " + projectName(e.project) + " · " + activityName(e.activity)
    runAction(["delete", String(e.id)])
  }

  function toggleManual() {
    manual = !manual
    if (manual) {
      if (!dateOk(manualDate)) manualDate = todayIso()
      if (fromField.text === "") fromField.text = nowHm()
    }
  }
  function stop() {
    if (!running || busy) return
    runAction(["stop", String(active.id)])
  }
  function restart(entry) {
    if (busy || running) return
    runAction(["restart", String(entry.id)])
  }
  function toggleTimer() { running ? stop() : start() }

  function openKimai() {
    root.close()
    Quickshell.execDetached([panelScript, "open"])
  }

  function onActionDone(raw, code) {
    busy = false
    if (code !== 0) {
      var msg = "Kimai request failed"
      try { var r = JSON.parse(raw); if (r.message) msg = "HTTP " + r.code + ": " + String(r.message).slice(0, 160) } catch (e) {}
      lastError = msg
      pendingNotice = ""
    } else {
      lastNotice = pendingNotice
      pendingNotice = ""
      editing = null
      if (lastNotice !== "") noticeTimer.restart()
      descField.text = ""
      toField.text = ""
      fromField.text = ""
      manual = false
      pickerOpen = false
    }
    opened ? refreshDetails() : refresh()
  }

  Timer {
    id: noticeTimer
    interval: 8000
    onTriggered: root.lastNotice = ""
  }

  onOpenedChanged: {
    if (opened) { lastError = ""; lastNotice = ""; loadConfig() }
    else { pickerOpen = false; settingsOpen = false; testResult = ""; tokenField.text = ""; pendingDelete = null; if (isEditing) cancelEdit() }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    id: statusProc
    command: [root.panelScript]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.updateInfo(text) }
  }

  Process {
    id: detailsProc
    command: [root.panelScript, "--verbose"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.updateInfo(text) }
  }

  Process {
    id: configProc
    command: [root.panelScript, "config"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.updateConfig(text) }
  }

  Process {
    id: testProc
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.onTestDone(text) }
  }

  Process {
    id: saveProc
    property string output: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: saveProc.output = text }
    onExited: function(code) { root.onSaveDone(saveProc.output, code) }
  }

  Process {
    id: actionProc
    property string output: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: actionProc.output = text }
    onExited: function(code) { root.onActionDone(actionProc.output, code) }
  }

  Timer {
    interval: Math.max(15, root.setting("interval", 60)) * 1000
    running: !root.opened
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  Timer {
    interval: 10000
    running: root.opened
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refreshDetails()
  }

  Timer {
    interval: 1000
    running: root.running && (root.opened || root.showTimer)
    repeat: true
    onTriggered: root.nowMs = Date.now()
  }

  // Optional nag: no timer running for N minutes → one notification per
  // idle stretch, so a lunch break doesn't turn into a notification storm.
  Timer {
    interval: Math.max(1, root.remindIdle) * 60000
    running: root.remindIdle > 0 && root.ok && !root.running
    repeat: false
    onTriggered: Quickshell.execDetached(["notify-send", "-a", "Kimai", "No timer running",
                                          "Nothing tracked for " + root.remindIdle + " minutes"])
  }

  // ------------------------------------------------------------------ bar ---
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.running && root.showTimer ? "󱎫 " + root.hm(root.elapsedSeconds) : "󱎫"
    opacity: root.running ? 1 : 0.5
    slotSize: root.running && root.showTimer ? -1 : Style.bar.statusSlot
    tooltipText: ""
    onPressed: function(b) {
      if (b === Qt.MiddleButton) root.refresh()
      else if (b === Qt.RightButton) root.toggleTimer()
      else root.toggle()
    }

    Rectangle {
      visible: root.state === "offline" || root.state === "unauthorized"
      width: Style.space(6)
      height: width
      radius: width / 2
      color: root.urgent
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.rightMargin: Style.space(4)
      anchors.topMargin: Style.space(4)
    }
  }

  // ---------------------------------------------------------------- panel ---
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(470))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: descField.activeFocus || urlField.activeFocus || tokenField.activeFocus || fromField.activeFocus || toField.activeFocus
               || projectDrop.popupOpen || activityDrop.popupOpen
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "r") root.refreshDetails()
        else if (t === "o") root.openKimai()
      }

      ConfirmDialog {
        anchors.fill: parent
        z: 10
        opened: root.pendingDelete !== null
        message: root.pendingDelete
          ? "Delete entry #" + root.pendingDelete.id + " (" + root.projectName(root.pendingDelete.project) + " · "
            + root.whenLabel(root.pendingDelete.begin) + ")? This cannot be undone."
          : ""
        confirmText: "Delete"
        fontFamily: root.fontFamily
        onConfirmed: root.acceptDelete()
        onCanceled: root.pendingDelete = null
      }

      Flickable {
        id: scroller
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        Column {
          id: column
          width: scroller.width
          spacing: Style.space(14)

          // ---------- Hero: timer · status · stop/start ----------
          PanelHero {
            width: parent.width
            title: root.running ? root.hms(root.elapsedSeconds) : "OmiKimai"
            meta: root.statusText
            detail: root.running && root.active.description ? root.active.description : ""
            foreground: root.barForeground
            fontFamily: root.fontFamily
            iconOpacity: root.running ? 1.0 : 0.5
            iconComponent: Component {
              Text {
                text: "󱎫"
                color: root.barForeground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
            trailingControl: Component {
              Row {
                spacing: Style.space(4)
                Button {
                  visible: root.running
                  iconText: "󰓛"
                  text: "Stop"
                  bordered: true
                  enabled: !root.busy
                  foreground: root.barForeground
                  fontFamily: root.fontFamily
                  onClicked: root.stop()
                }
                Button {
                  iconText: "󰒓"
                  tooltipText: "Connection settings"
                  selected: root.settingsOpen
                  foreground: root.barForeground
                  fontFamily: root.fontFamily
                  onClicked: root.toggleSettings()
                }
              }
            }
          }

          // ---------- Problems ----------
          Text {
            visible: !root.ok && root.state !== "loading" && !root.showSettings
            width: parent.width
            wrapMode: Text.WordWrap
            text: {
              if (root.state === "unconfigured")
                return "Create ~/.config/omarchy/kimai.conf with two lines:\nURL=https://kimai.example.com/api\nTOKEN=<your API token>\nthen chmod 600 it."
              if (root.state === "unauthorized")
                return "Kimai rejected the token in ~/.config/omarchy/kimai.conf. Create a new one under Profile → API Access."
              return root.info.message || "Kimai is unreachable."
            }
            color: root.state === "unconfigured" ? root.dim : root.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
          }

          // ---------- Connection ----------
          PanelSeparator { visible: root.showSettings; foreground: root.barForeground }

          Column {
            visible: root.showSettings
            width: parent.width
            spacing: Style.space(8)

            PanelSectionHeader {
              text: "CONNECTION"
              foreground: root.barForeground
              fontFamily: root.fontFamily
            }

            Text {
              width: parent.width
              wrapMode: Text.WordWrap
              text: root.state === "unauthorized"
                ? "Kimai rejected the saved token. Paste a new one (Kimai → profile → API Access)."
                : root.state === "unconfigured"
                  ? "Enter your Kimai address and an API token (Kimai → profile → API Access)."
                  : "Saved in " + (root.config.path || "~/.config/omarchy/kimai.conf") + " (chmod 600)."
              color: root.state === "unauthorized" ? root.urgent : root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            TextField {
              id: urlField
              width: parent.width
              placeholderText: "https://kimai.example.com/api"
              foreground: root.barForeground
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            TextField {
              id: tokenField
              width: parent.width
              password: true
              placeholderText: root.config.hasToken ? "API token (leave empty to keep the saved one)" : "API token"
              foreground: root.barForeground
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              onAccepted: root.saveConnection()
            }

            Item {
              width: parent.width
              implicitHeight: Math.max(testText.implicitHeight, connButtons.implicitHeight)

              Text {
                id: testText
                anchors.left: parent.left
                anchors.right: connButtons.left
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideRight
                text: root.testResult
                color: root.testOk || root.testResult === "Testing…" ? root.dim : root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }

              Row {
                id: connButtons
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(6)

                Button {
                  iconText: "󰚥"
                  text: "Test"
                  fontSize: Style.font.caption
                  bordered: true
                  enabled: urlField.text.trim() !== "" && (tokenField.text.trim() !== "" || root.config.hasToken === true) && !testProc.running
                  foreground: root.barForeground
                  fontFamily: root.fontFamily
                  onClicked: root.testConnection()
                }
                Button {
                  iconText: "󰆓"
                  text: "Save"
                  fontSize: Style.font.caption
                  bordered: true
                  enabled: urlField.text.trim() !== "" && (tokenField.text.trim() !== "" || root.config.hasToken === true) && !saveProc.running
                  foreground: root.barForeground
                  fontFamily: root.fontFamily
                  onClicked: root.saveConnection()
                }
              }
            }
          }

          Text {
            visible: root.lastNotice !== ""
            width: parent.width
            wrapMode: Text.WordWrap
            text: "󰄬 " + root.lastNotice
            color: root.barForeground
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          Text {
            visible: root.lastError !== ""
            width: parent.width
            wrapMode: Text.WordWrap
            text: "󰀦 " + root.lastError
            color: root.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          // ---------- New entry ----------
          PanelSeparator { visible: root.ok && (!root.running || root.isEditing); foreground: root.barForeground }

          Column {
            visible: root.ok && (!root.running || root.isEditing)
            width: parent.width
            spacing: Style.space(8)

            Item {
              width: parent.width
              implicitHeight: Math.max(startHeader.implicitHeight, manualButton.implicitHeight)

              PanelSectionHeader {
                id: startHeader
                text: root.isEditing ? "EDIT ENTRY" : (root.manual ? "ADD ENTRY" : "START TIMER")
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                foreground: root.barForeground
                fontFamily: root.fontFamily
              }

              Button {
                id: manualButton
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                iconText: root.isEditing ? "󰅖" : "󰃰"
                text: root.isEditing ? "Cancel" : (root.manual ? "Timer" : "Manual times")
                tooltipText: root.isEditing ? "Discard changes" : (root.manual ? "Back to a live timer" : "Type begin and end times yourself")
                fontSize: Style.font.caption
                foreground: root.barForeground
                fontFamily: root.fontFamily
                onClicked: root.isEditing ? root.cancelEdit() : root.toggleManual()
              }
            }

            Dropdown {
              id: projectDrop
              width: parent.width
              label: "Project"
              options: root.projectOptions
              value: root.selProject
              foreground: root.barForeground
              fontFamily: root.fontFamily
              onChanged: function(v) { root.selProject = v }
            }

            Dropdown {
              id: activityDrop
              width: parent.width
              label: "Activity"
              options: root.activityOptions
              value: root.selActivity
              enabled: root.selProject !== ""
              opacity: enabled ? 1 : 0.5
              foreground: root.barForeground
              fontFamily: root.fontFamily
              onChanged: function(v) { root.selActivity = v }
            }

            Row {
              visible: root.manual
              width: parent.width
              spacing: Style.space(8)

              Button {
                id: dateField
                width: Style.space(130)
                iconText: "󰃭"
                text: root.dateLabel(root.manualDate)
                bordered: true
                selected: root.pickerOpen
                fontSize: Style.font.bodySmall
                foreground: root.barForeground
                fontFamily: root.fontFamily
                onClicked: root.togglePicker()
              }
              TextField {
                id: fromField
                width: (parent.width - dateField.width - Style.space(16)) / 2
                placeholderText: "From HH:MM"
                foreground: root.timeOk(text) || text === "" ? root.barForeground : root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                onAccepted: root.start()
              }
              TextField {
                id: toField
                width: fromField.width
                placeholderText: root.isEditing && root.running && root.active.id === root.editing.id ? "To (running)" : "To HH:MM"
                foreground: root.timeOk(text) || text === "" ? root.barForeground : root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                onAccepted: root.start()
              }
            }

            // ---------- Date picker ----------
            Column {
              visible: root.manual && root.pickerOpen
              width: parent.width
              spacing: Style.space(4)

              Item {
                width: parent.width
                implicitHeight: monthLabel.implicitHeight + Style.space(8)

                Button {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "󰅁"
                  fontSize: Style.font.caption
                  foreground: root.barForeground
                  fontFamily: root.fontFamily
                  onClicked: root.movePickerMonth(-1)
                }
                Text {
                  id: monthLabel
                  anchors.centerIn: parent
                  text: Qt.formatDate(new Date(root.pickerYear, root.pickerMonth, 1), "MMMM yyyy")
                  color: root.barForeground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true

                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.pickDate(root.todayIso())
                  }
                }
                Button {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "󰅂"
                  fontSize: Style.font.caption
                  foreground: root.barForeground
                  fontFamily: root.fontFamily
                  onClicked: root.movePickerMonth(1)
                }
              }

              Grid {
                id: dayGrid
                columns: 7
                width: parent.width
                readonly property real cell: Math.floor(width / 7)

                Repeater {
                  model: root.weekdayNames
                  Text {
                    required property string modelData
                    width: dayGrid.cell
                    horizontalAlignment: Text.AlignHCenter
                    text: modelData
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }

                Repeater {
                  model: root.pickerCells
                  Rectangle {
                    id: dayCell
                    required property var modelData
                    readonly property bool isToday: modelData.iso === root.todayIso()
                    readonly property bool isSelected: modelData.iso !== "" && modelData.iso === root.manualDate
                    readonly property bool future: modelData.iso > root.todayIso()
                    width: dayGrid.cell
                    height: Style.space(26)
                    radius: Style.space(4)
                    color: isSelected ? root.barForeground
                         : (dayArea.containsMouse && modelData.day > 0 ? root.faint : "transparent")
                    border.width: isToday && !isSelected ? 1 : 0
                    border.color: root.barForeground

                    Text {
                      anchors.centerIn: parent
                      text: dayCell.modelData.day > 0 ? dayCell.modelData.day : ""
                      color: dayCell.isSelected ? Color.popups.background : (dayCell.future ? root.dim : root.barForeground)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.bold: dayCell.isToday
                    }

                    MouseArea {
                      id: dayArea
                      anchors.fill: parent
                      enabled: dayCell.modelData.day > 0
                      hoverEnabled: true
                      cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                      onClicked: root.pickDate(dayCell.modelData.iso)
                    }
                  }
                }
              }
            }

            Item {
              width: parent.width
              implicitHeight: Math.max(descField.implicitHeight, startButton.implicitHeight)

              TextField {
                id: descField
                anchors.left: parent.left
                anchors.right: startButton.left
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                placeholderText: "Description (optional)"
                foreground: root.barForeground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                onAccepted: root.start()
              }

              Button {
                id: startButton
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                iconText: root.isEditing ? "󰆓" : (root.manual && toField.text.trim() !== "" ? "󰄬" : "󰐊")
                text: root.isEditing ? "Save" : (root.manual && toField.text.trim() !== "" ? "Add" : "Start")
                bordered: true
                enabled: root.canStart
                opacity: root.busy ? 0.5 : 1
                foreground: root.barForeground
                fontFamily: root.fontFamily
                onClicked: root.start()
              }
            }
          }

          // ---------- Recent ----------
          PanelSeparator { visible: root.ok && root.recent.length > 0; foreground: root.barForeground }

          Column {
            visible: root.ok && root.recent.length > 0
            width: parent.width
            spacing: Style.space(6)

            PanelSectionHeader {
              text: "ENTRIES"
              foreground: root.barForeground
              fontFamily: root.fontFamily
            }

            Repeater {
              model: root.recent

              Item {
                id: row
                required property var modelData
                readonly property bool isActive: root.running && root.active.id === modelData.id
                readonly property bool beingEdited: root.isEditing && root.editing.id === modelData.id
                width: parent.width
                implicitHeight: Math.max(rowText.implicitHeight, rowActions.implicitHeight)
                opacity: root.busy ? 0.5 : 1

                Rectangle {
                  anchors.fill: parent
                  anchors.margins: -Style.space(3)
                  radius: Style.space(4)
                  color: row.beingEdited ? root.faint : "transparent"
                }

                Column {
                  id: rowText
                  anchors.left: parent.left
                  anchors.right: rowActions.left
                  anchors.rightMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: 0

                  Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: root.projectName(row.modelData.project) + " · " + root.activityName(row.modelData.activity)
                    color: root.barForeground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }
                  Text {
                    width: parent.width
                    elide: Text.ElideRight
                    text: root.whenLabel(row.modelData.begin)
                          + (row.modelData.end ? "–" + root.isoTime(row.modelData.end) + "  ·  " + root.hm(row.modelData.duration || 0) : "  ·  running")
                          + (row.modelData.description ? "  ·  " + row.modelData.description : "")
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }

                Row {
                  id: rowActions
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(4)

                  Button {
                    iconText: "󰏫"
                    tooltipText: "Edit"
                    fontSize: Style.font.caption
                    enabled: !root.busy
                    selected: row.beingEdited
                    foreground: root.barForeground
                    fontFamily: root.fontFamily
                    onClicked: row.beingEdited ? root.cancelEdit() : root.beginEdit(row.modelData)
                  }
                  Button {
                    iconText: "󰩺"
                    tooltipText: "Delete"
                    fontSize: Style.font.caption
                    enabled: !root.busy
                    foreground: root.barForeground
                    fontFamily: root.fontFamily
                    onClicked: root.requestDelete(row.modelData)
                  }
                  Button {
                    iconText: row.isActive ? "󰓛" : "󰜉"
                    tooltipText: row.isActive ? "Stop" : "Start again"
                    fontSize: Style.font.caption
                    bordered: true
                    enabled: !root.busy && (row.isActive || !root.running) && !root.isEditing
                    opacity: enabled ? 1 : 0.4
                    foreground: root.barForeground
                    fontFamily: root.fontFamily
                    onClicked: row.isActive ? root.stop() : root.restart(row.modelData)
                  }
                }
              }
            }
          }

          // ---------- Footer: today · open ----------
          PanelSeparator { visible: root.ok; foreground: root.barForeground }

          Item {
            visible: root.ok
            width: parent.width
            implicitHeight: Math.max(todayText.implicitHeight, openButton.implicitHeight)

            Text {
              id: todayText
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: "Today: " + root.hm(root.todaySeconds + (root.running ? root.elapsedSeconds : 0))
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Button {
              id: openButton
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰖟"
              text: "Open Kimai"
              fontSize: Style.font.caption
              foreground: root.barForeground
              fontFamily: root.fontFamily
              onClicked: root.openKimai()
            }
          }
        }
      }
    }
  }
}
