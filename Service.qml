import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

// One session for the whole shell: the bar widgets (one per monitor) show it,
// Hyprland (bin/arm.lua) reports drags, bin/session.sh writes the files.
Item {
  id: root

  property var shell: null
  property var manifest: null

  property bool armed: false
  property bool starting: false
  readonly property bool active: armed || starting
  property string sessionDir: ""
  property var shots: []
  // Earlier sessions, newest first: { path, name, count, time }
  property var sessions: []
  readonly property int count: shots.length
  // The last action failed, for the card to say so.
  property bool failed: false
  // All screenshots were just copied, for the button to say so.
  property bool copied: false
  Timer { id: copiedReset; interval: 2000; onTriggered: root.copied = false }

  // Selection in the compositor's global coordinates.
  property bool dragging: false
  property bool capturing: false
  property real startX: 0
  property real startY: 0
  property real endX: 0
  property real endY: 0
  readonly property real selX: Math.min(startX, endX)
  readonly property real selY: Math.min(startY, endY)
  readonly property real selWidth: Math.abs(endX - startX)
  readonly property real selHeight: Math.abs(endY - startY)
  // The selection being captured. It stays on screen until that is done, also
  // when the next drag has begun.
  property rect frame
  readonly property rect shown: capturing ? frame : Qt.rect(selX, selY, selWidth, selHeight)

  property var cardOwner: null
  property var jobs: []
  property var job: null

  function localPath(name) {
    return decodeURIComponent(Qt.resolvedUrl(name).toString().replace(/^file:\/\//, ""))
  }
  readonly property string armScript: localPath("bin/arm.lua")

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // --- session -------------------------------------------------------------

  // The session is about to stop: last chance to save a name.
  signal stopping()

  function start(name) {
    if (active || refused()) return
    attempts = 0
    starting = true
    failed = false
    enqueue(["start", String(name || "")])
  }

  function stop() {
    if (!active) return
    stopping()
    disarm()
    enqueue(["stop", sessionDir])
  }

  function toggle(name) { if (active) stop(); else start(name) }
  // Loads an earlier session's screenshots; not while one is running.
  function open(path) { if (!active) enqueue(["open", String(path)]) }
  function listSessions() { if (!finder.running) finder.running = true }
  // By file name: a rename still in the queue may move the folder.
  // Ignored while another session loads: the thumbnails are still the old ones.
  function remove(path) {
    if ([job].concat(jobs).some(function(next) { return next && (next[0] === "open" || next[0] === "start") })) return
    enqueue(["delete", sessionDir, String(path).split("/").pop()])
  }
  function rename(name) { if (sessionDir) enqueue(["rename", sessionDir, String(name || "")]) }
  function copyAll() { if (count > 0) enqueue(["copy", sessionDir]) }
  function openFolder() { if (sessionDir) Quickshell.execDetached(["xdg-open", sessionDir]) }
  function openShot(path) { Quickshell.execDetached(["xdg-open", path]) }

  // The card needs a normal mouse, so capturing waits while one is open.
  function cardChanged(owner, open) {
    if (open) cardOwner = owner
    else if (cardOwner === owner) cardOwner = null
    else return
    syncPause()
  }
  function syncPause() {
    if (!armed) return
    if (pauser.running) { pauser.again = true; return }
    pauser.again = false
    pauser.command = ["timeout", "5", "hyprctl", "eval", "if dragshot then dragshot.pause(" + (cardOwner !== null) + ") end"]
    pauser.running = true
  }
  // One at a time, so the last change is also the last to arrive.
  Process {
    id: pauser
    property bool again: false
    onExited: if (again) root.syncPause()
  }

  // --- files, one job at a time so a shot never races a rename -------------

  // There is an end to what can wait, so a slow disk or compositor cannot pile
  // up work and hold back the stop. Captures have a lower limit of their own.
  readonly property int maxJobs: 32
  readonly property int maxShots: 3

  function enqueue(args) {
    var last = jobs.length > 0 ? jobs[jobs.length - 1] : null
    // Only the last of several names in a row counts.
    if (args[0] === "rename" && last && last[0] === "rename") jobs = jobs.slice(0, -1)
    // Stopping always gets through, and so does the name saved just before it.
    else if (args[0] !== "rename" && args[0] !== "stop" && refused()) return
    jobs = jobs.concat([args])
    nextJob()
  }

  function refused() {
    if (jobs.length < maxJobs) return false
    console.warn("dragshot: too much waiting, ignored")
    failed = true
    return true
  }
  function shotsBusy() {
    return [job].concat(jobs).filter(function(next) { return next && next[0] === "shot" }).length >= maxShots
  }

  function nextJob() {
    if (files.running || job || jobs.length === 0) return
    job = jobs[0]
    jobs = jobs.slice(1)
    var args = job.slice()
    // A rename earlier in the queue may have moved the folder.
    if (["start", "last", "open"].indexOf(args[0]) < 0) args[1] = sessionDir
    files.command = ["bash", localPath("bin/session.sh")].concat(args)
    // The screen has to show this selection's frame, not that of the one before.
    if (args[0] === "shot" && !sameFrame(frameOf(args[2]))) {
      frame = frameOf(args[2])
      settle.restart()
    } else {
      files.running = true
    }
  }
  function frameOf(geometry) {
    var n = geometry.split(/[ ,x]/).map(Number)
    return Qt.rect(n[0], n[1], n[2], n[3])
  }
  function sameFrame(other) {
    return frame.x === other.x && frame.y === other.y && frame.width === other.width && frame.height === other.height
  }
  Timer { id: settle; interval: 100; onTriggered: files.running = true }

  Process {
    id: files
    stdout: StdioCollector { id: listing }
    stderr: StdioCollector { id: problems }
    onExited: function(exitCode) { root.finishJob(exitCode) }
  }

  Process {
    id: finder
    command: ["bash", root.localPath("bin/session.sh"), "sessions"]
    stdout: StdioCollector { id: found }
    onExited: root.sessions = found.text.split("\n").filter(function(line) { return line !== "" }).map(function(line) {
      var parts = line.split("\t")
      return { path: parts[2], name: parts[2].split("/").pop(), count: Number(parts[1]), time: Number(parts[0]) * 1000 }
    })
  }

  function finishJob(exitCode) {
    var kind = job ? job[0] : ""
    job = null
    if (kind === "shot") capturing = jobs.some(function(next) { return next[0] === "shot" })
    if (exitCode !== 0) {
      console.warn("dragshot: " + kind + " failed: " + problems.text.trim())
      failed = true
      if (kind === "start") starting = false
    } else {
      var lines = listing.text.split("\n").filter(function(line) { return line !== "" })
      sessionDir = lines.length > 0 ? lines[0] : ""
      shots = lines.slice(1)
      if (kind !== "stop") failed = false
      if (kind === "start") arm()
      copied = kind === "copy"
      if (copied) copiedReset.restart()
      if (kind === "stop" && count > 0) Quickshell.execDetached(["omarchy-notification-send",
        strings.tn("notify.saved", count).arg(Commons.I18n.formatNumber(count)), strings.t("notify.copied")])
    }
    Qt.callLater(nextJob)
  }

  // --- the mouse, by way of Hyprland ---------------------------------------

  function lua(code) { Quickshell.execDetached(["timeout", "5", "hyprctl", "eval", code]) }

  // The click helper connects between prepare and arm; see bin/arm.lua.
  function arm() { prepare.running = true }

  Process {
    id: prepare
    command: ["timeout", "5", "hyprctl", "eval", "dofile(" + JSON.stringify(root.armScript) + ") dragshot_prepare()"]
    stdout: StdioCollector { id: prepared }
    onExited: {
      if (!root.active || rearm.running) return
      if (prepared.text.trim() === "ok") clicker.running = true
      else root.armFailed(prepared.text.trim())
    }
  }

  Process {
    id: clicker
    command: ["python3", "-I", root.localPath("bin/clicker.py")]
    stdinEnabled: true
    stdout: SplitParser {
      onRead: function(line) { if (line === "ready" && root.active && !rearm.running) engage.running = true }
    }
    // Without it plain clicks would be lost, so never stay armed.
    onExited: if (root.active && !rearm.running) root.armFailed("the click helper stopped")
  }

  Process {
    id: engage
    command: ["timeout", "5", "hyprctl", "eval", "dragshot_arm()"]
    stdout: StdioCollector { id: engaged }
    onExited: {
      if (!root.active) return root.disarm()
      if (rearm.running) return
      if (engaged.text.trim() !== "ok") return root.retry(engaged.text.trim())
      root.starting = false
      root.armed = true
      root.syncPause()
    }
  }

  property int attempts: 0
  function retry(reason) {
    if (++attempts > 2) return armFailed(reason)
    rearm.restart()
    clicker.running = false
  }

  function armFailed(reason) {
    console.warn("dragshot: could not arm: " + reason)
    stop()
    failed = true
  }

  function disarm() {
    lua("if dragshot_disarm then dragshot_disarm() end")
    clicker.running = false
    armed = false
    starting = false
    dragging = false
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      // A config reload wipes the binds, also those of a session being armed.
      if (event.name === "configreloaded"
          && (root.armed || (root.starting && (rearm.running || prepare.running || clicker.running || engage.running)))) {
        root.attempts = 0
        rearm.restart()
        clicker.running = false
        root.dragging = false
        root.starting = true
        root.armed = false
      } else if (event.name === "custom" && root.armed && event.data.startsWith("dragshot,")) {
        root.pointer(event.data.split(","))
      }
    }
  }
  Timer { id: rearm; interval: 500; onTriggered: if (root.starting) root.arm() }

  function pointer(parts) {
    var kind = parts[1]
    if (kind === "click") {
      clicker.write("click\n")
    } else if (kind === "start") {
      // No selection appears, so it is clear that this drag does not count.
      if (shotsBusy() || refused()) return
      startX = endX = Number(parts[2]) || 0
      startY = endY = Number(parts[3]) || 0
      dragging = true
    } else if (kind === "move" && dragging) {
      endX = Number(parts[2]) || 0
      endY = Number(parts[3]) || 0
    } else if (kind === "cancel") {
      dragging = false
    } else if (kind === "end" && dragging) {
      dragging = false
      if (selWidth < 2 || selHeight < 2 || refused()) return
      if (!capturing) frame = Qt.rect(selX, selY, selWidth, selHeight)
      capturing = true
      enqueue(["shot", sessionDir, selX + "," + selY + " " + selWidth + "x" + selHeight])
    }
  }

  Component.onCompleted: {
    // Left over if the shell went away while armed.
    lua("if dragshot_disarm then dragshot_disarm() end")
    enqueue(["last"])
  }
  Component.onDestruction: lua("if dragshot_disarm then dragshot_disarm() end")

  // omarchy-shell bh808303.dragshot toggle
  ShellIpc {
    target: "bh808303.dragshot"
    function toggle(): void { root.toggle("") }
    function status(): string {
      return JSON.stringify({ armed: root.armed, count: root.count, folder: root.sessionDir })
    }
  }

  // --- the selection on screen ---------------------------------------------

  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: overlay
      required property var modelData
      screen: modelData
      visible: root.active
      color: "transparent"
      anchors { top: true; bottom: true; left: true; right: true }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "dragshot"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      // Only takes the pointer during a drag, so nothing below reacts to it.
      mask: Region { item: root.dragging ? stage : null }

      Item {
        id: stage
        anchors.fill: parent
        // Everything is drawn this far outside the selection: the screenshot
        // is taken with it still up, and must not catch a rounded edge of it.
        readonly property int gap: 2
        readonly property real edgeLeft: root.shown.x - overlay.modelData.x - gap
        readonly property real edgeTop: root.shown.y - overlay.modelData.y - gap
        readonly property real edgeRight: edgeLeft + root.shown.width + gap * 2
        readonly property real edgeBottom: edgeTop + root.shown.height + gap * 2
        readonly property color shade: Util.alpha("#000000", 0.35)

        visible: root.dragging || root.capturing

        MouseArea { anchors.fill: parent; cursorShape: Qt.CrossCursor }

        Rectangle { color: stage.shade; x: 0; y: 0; width: stage.width; height: Math.max(0, stage.edgeTop) }
        Rectangle { color: stage.shade; x: 0; y: Math.max(0, stage.edgeBottom); width: stage.width; height: Math.max(0, stage.height - y) }
        Rectangle { color: stage.shade; x: 0; y: Math.max(0, stage.edgeTop); width: Math.max(0, stage.edgeLeft); height: Math.max(0, stage.edgeBottom - y) }
        Rectangle { color: stage.shade; x: Math.max(0, stage.edgeRight); y: Math.max(0, stage.edgeTop); width: Math.max(0, stage.width - x); height: Math.max(0, stage.edgeBottom - y) }

        Rectangle {
          x: stage.edgeLeft - border.width
          y: stage.edgeTop - border.width
          width: stage.edgeRight - stage.edgeLeft + border.width * 2
          height: stage.edgeBottom - stage.edgeTop + border.width * 2
          color: "transparent"
          border.width: 2
          border.color: Commons.Color.accent
        }

        // Below the selection, or above it, and left out if neither has room.
        Rectangle {
          readonly property real below: stage.edgeBottom + Style.space(8)
          readonly property real above: stage.edgeTop - Style.space(8) - height
          visible: root.dragging && !root.capturing && (below + height <= stage.height || above >= 0)
          x: Math.max(0, Math.min(stage.edgeRight - width, stage.width - width))
          y: below + height <= stage.height ? below : above
          width: size.implicitWidth + Style.space(12)
          height: size.implicitHeight + Style.space(6)
          radius: Style.cornerRadius
          color: Commons.Color.popups.background
          Text {
            id: size
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: root.selWidth + " × " + root.selHeight
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
          }
        }
      }
    }
  }
}
