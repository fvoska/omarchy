import QtQuick
import Quickshell.Io
import "Model.js" as Model

// The shown display's own controls, read and set over DDC/CI through
// omarchy-monitor-controls. A display doesn't announce a change made with its
// own buttons, so it's read again and again while the panel is open, each read
// starting a moment after the last one ended.
Item {
  id: root
  visible: false

  // The display on screen, or empty while there's none to read.
  property string monitor: ""
  // Read every control, or only the brightness the panel always shows.
  property bool full: false

  // What it offers, kept apart from the levels so a slider moving doesn't
  // rebuild the rows.
  property var controls: []
  property var values: ({})
  // A full read has come back for this display, with or without controls.
  property bool ready: false

  // What each display last answered, by name, so opening the panel again shows
  // it at once and the read behind it only corrects what changed.
  property var known: ({})

  signal brightnessRead(string name, int percent)

  // The input or reset waiting for its second press, as "id:value".
  property string armed: ""

  // Sets waiting their turn, one per control: only the latest value counts.
  property var queue: []
  // The read under way started before the latest change, so it brings old
  // levels.
  property bool stale: false

  onMonitorChanged: restart()
  onFullChanged: restart()

  function restart() {
    armed = ""
    // Closed: the rows stay for the next open.
    if (monitor !== "") {
      var last = full ? known[monitor] : null
      controls = last ? last.controls : []
      values = last ? last.values : ({})
      ready = !!last
    }
    stale = readProc.running
    nextRead.stop()
    settle.stop()
    read()
  }

  function control(id) {
    for (var i = 0; i < controls.length; i++) if (controls[i].id === id) return controls[i]
    return null
  }

  function remember() {
    if (controls.length > 0) known[monitor] = { controls: controls, values: values }
  }

  function read() {
    if (monitor === "" || readProc.running || setProc.running || queue.length > 0 || settle.running) return
    stale = false
    readProc.monitor = monitor
    readProc.command = full ? ["omarchy-monitor-controls", monitor] : ["omarchy-monitor-controls", monitor, "brightness"]
    readProc.running = true
  }

  // Something is being set: leave the display a moment to report it, along
  // with what else it moved, before believing a read again.
  function hold() {
    if (monitor === "") return
    stale = readProc.running
    settle.restart()
  }

  function set(id, value) {
    if (monitor === "") return
    armed = ""
    var next = {}
    for (var key in values) next[key] = values[key]
    next[id] = value
    values = next
    remember()
    hold()
    queue = Model.queueSet(queue, { monitor: monitor, id: id, value: value })
    runNext()
  }

  // Pick a choice, or run an action. The ones that can leave the screen blank
  // or lose a setting take a second press.
  function press(id, value) {
    if (id !== "reset" && values[id] === value) {
      armed = ""
      return
    }
    var key = id + ":" + value
    if (Model.controlNeedsConfirm(id) && armed !== key) {
      armed = key
      disarm.restart()
      return
    }
    set(id, value)
  }

  function runNext() {
    if (setProc.running || queue.length === 0) return
    var next = queue[0]
    queue = queue.slice(1)
    setProc.command = ["omarchy-monitor-controls", next.monitor, next.id, String(next.value)]
    setProc.running = true
  }

  Timer {
    id: disarm
    interval: 4000
    onTriggered: root.armed = ""
  }

  Timer {
    id: settle
    interval: 800
    onTriggered: root.read()
  }

  Timer {
    id: nextRead
    interval: 700
    onTriggered: root.read()
  }

  Process {
    id: setProc
    onRunningChanged: {
      if (running) return
      root.hold()
      Qt.callLater(root.runNext)
    }
  }

  Process {
    id: readProc
    property string monitor: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (root.stale || readProc.monitor !== root.monitor) return
        var parsed = Model.parseControls(text)
        if (parsed.brightness >= 0) root.brightnessRead(root.monitor, parsed.brightness)
        if (!root.full) return

        // A control that misses one answer keeps its row and its level.
        var levels = {}
        for (var key in root.values) levels[key] = root.values[key]
        for (var id in parsed.values) levels[id] = parsed.values[id]
        if (JSON.stringify(levels) !== JSON.stringify(root.values)) root.values = levels
        if (parsed.controls.length > root.controls.length) root.controls = parsed.controls
        root.ready = true
        root.remember()
      }
    }
    onRunningChanged: {
      if (running || root.monitor === "") return
      // One for another display or mode is followed by the right one at once.
      if (root.stale && !settle.running) Qt.callLater(root.read)
      else nextRead.restart()
    }
  }
}
