import QtQuick
import Quickshell
import Quickshell.Io

// Data layer for the notes widget.
//
//   <dir>/notes.md   — the notepad text, verbatim. Watched, so edits from an
//                      editor or a synced copy show up live in the card.
//   <dir>/state.json — pin state, whether the pinned window was showing,
//                      and where it sits (pinX/pinY, monitor-local; absent =
//                      under the bar icon) and its size (pinW/pinH).
//
// Writes are atomic. Each FileView guards its own reload against its own
// in-flight write (pendingSave), otherwise a save can be followed by a load
// of the pre-write contents.
Item {
  id: store

  property string dir: ""

  // ---- notes ----------------------------------------------------------------

  // The current text. The editor writes here on every keystroke; `dirty`
  // means the file doesn't have it yet.
  property string text: ""
  property bool dirty: false
  property bool saving: false
  property bool notesLoaded: false
  // Bumped when the file changed underneath us (external edit) — the editor
  // binds to it to re-sync its contents.
  property int externalRevision: 0

  readonly property string notesPath: dir + "/notes.md"
  readonly property string statePath: dir + "/state.json"

  // Called by the editor. Debounced save; flush() forces it.
  function setText(t) {
    var s = String(t)
    if (s === text) return
    text = s
    dirty = true
    saveTimer.restart()
  }

  function flush() {
    saveTimer.stop()
    if (!dirty) return
    saving = true
    notesView.pendingSave = true
    notesView.setText(text)
    dirty = false
  }

  // Append a line (used by IPC `append`).
  function append(line) {
    var l = String(line || "")
    if (l === "") return
    var t = text
    if (t !== "" && t.charAt(t.length - 1) !== "\n") t += "\n"
    setText(t + l + "\n")
    flush()
  }

  Timer {
    id: saveTimer
    interval: 500
    onTriggered: store.flush()
  }

  FileView {
    id: notesView
    property bool pendingSave: false
    path: store.notesPath
    printErrors: false
    atomicWrites: true
    watchChanges: true
    onLoaded: {
      if (pendingSave) return
      var t = text()
      var first = !store.notesLoaded
      store.notesLoaded = true
      if (t === store.text) return
      // External change wins unless we have unsaved keystrokes — in that
      // case our copy is newer; it gets written on the next flush.
      if (store.dirty && !first) return
      store.text = t
      store.externalRevision++
    }
    onLoadFailed: function(err) {
      // No file yet — empty pad; created on first save.
      store.notesLoaded = true
    }
    onFileChanged: if (!pendingSave) reload()
    onSaved: { pendingSave = false; store.saving = false }
    onSaveFailed: function(err) {
      pendingSave = false
      store.saving = false
      store.dirty = true
      console.warn("rdf.notes: failed to save " + store.notesPath + ": " + FileViewError.toString(err))
    }
  }

  // ---- state.json -------------------------------------------------------------

  property bool pinned: false
  property bool pinnedVisible: false
  // Where the pinned window was moved to, in logical px from its monitor's
  // top-left. hasPinPos false = default spot under the bar icon. pinW/pinH
  // are its size, 0 = default.
  property bool hasPinPos: false
  property real pinX: 0
  property real pinY: 0
  property real pinW: 0
  property real pinH: 0
  property bool stateLoaded: false

  signal ready()

  function saveState() {
    if (!stateLoaded) return
    stateView.pendingSave = true
    var obj = { pinned: pinned, pinnedVisible: pinnedVisible }
    if (hasPinPos) { obj.pinX = Math.round(pinX); obj.pinY = Math.round(pinY) }
    if (pinW > 0 && pinH > 0) { obj.pinW = Math.round(pinW); obj.pinH = Math.round(pinH) }
    stateView.setText(JSON.stringify(obj, null, 2) + "\n")
  }

  function setPinGeometry(x, y, w, h) {
    hasPinPos = true
    pinX = Math.round(x)
    pinY = Math.round(y)
    if (w > 0 && h > 0) { pinW = Math.round(w); pinH = Math.round(h) }
    saveState()
  }

  function resetPinPos() {
    if (!hasPinPos) return
    hasPinPos = false
    saveState()
  }

  function applyState(t) {
    try {
      var obj = JSON.parse(t)
      if (obj && typeof obj === "object") {
        pinned = obj.pinned === true
        pinnedVisible = obj.pinnedVisible === true
        hasPinPos = typeof obj.pinX === "number" && typeof obj.pinY === "number"
                    && isFinite(obj.pinX) && isFinite(obj.pinY)
        if (hasPinPos) { pinX = obj.pinX; pinY = obj.pinY }
        if (typeof obj.pinW === "number" && typeof obj.pinH === "number" && obj.pinW > 0 && obj.pinH > 0) {
          pinW = obj.pinW; pinH = obj.pinH
        }
      }
    } catch (e) {
      // Corrupt — start clean; rewritten on next change.
    }
  }

  FileView {
    id: stateView
    property bool pendingSave: false
    path: store.statePath
    printErrors: false
    atomicWrites: true
    watchChanges: false
    onLoaded: {
      if (pendingSave) return
      store.applyState(text())
      if (!store.stateLoaded) { store.stateLoaded = true; store.ready() }
    }
    onLoadFailed: function(err) {
      if (!store.stateLoaded) { store.stateLoaded = true; store.ready() }
    }
    onSaved: pendingSave = false
    onSaveFailed: pendingSave = false
  }

  // Make sure the data directory exists before anything tries to write.
  Process {
    command: ["mkdir", "-p", store.dir]
    running: store.dir !== ""
  }
}
