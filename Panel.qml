import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Commons
import qs.Ui
import "Links.js" as Links

// rdf.notes — a plain notepad in the bar, plus a clip shelf.
//
// One bar icon, one card. The card is a free-text editor over
// ~/.local/share/omarchy-notes/notes.md that saves itself (debounced,
// atomic) and follows external edits. Under it, "Clips": paste the current
// clipboard onto a shelf, copy any clip back with one click.
//
// Unpinned, the card is a normal shell popout (KeyboardPanel: focus grab,
// click-outside dismisses, icon underline). Pinned, the same content lives
// on a small Top-layer surface under the icon that stays put while you
// work; the icon still toggles it. Same skeleton as rdf.todo.
Panel {
  id: root
  moduleName: "rdf.notes"
  ipcTarget: "rdf.notes"
  manageIpc: false

  // ---- theme ------------------------------------------------------------------

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // ---- config -----------------------------------------------------------------

  readonly property string dataDir: {
    var d = String(setting("dir", "~/.local/share/omarchy-notes"))
    var home = Quickshell.env("HOME")
    if (d.indexOf("~/") === 0) d = home + d.slice(1)
    else if (d === "~") d = home
    else if (d.indexOf("$HOME") === 0) d = home + d.slice(5)
    return d.replace(/\/+$/, "")
  }
  readonly property int cardCap: Style.space(Math.max(240, Number(setting("maxHeight", 620)) || 620))
  readonly property int cardWidth: Style.space(Math.max(260, Number(setting("width", 400)) || 400))
  readonly property int maxClips: Math.max(1, Number(setting("maxClips", 30)) || 30)
  readonly property int clipRowsVisible: Math.max(1, Number(setting("clipRows", 5)) || 5)

  // ---- state ------------------------------------------------------------------

  // Keyboard cursor over the clip shelf (the editor owns focus otherwise).
  property bool cursorActive: false
  property int cursorIndex: 0

  // Transient one-liner shown in the hero meta ("Copied", ...).
  property string notice: ""

  readonly property bool pinned: store.pinned
  readonly property var clips: store.clips
  readonly property int lineCount: {
    var t = store.text
    if (t === "") return 0
    var n = t.split("\n").length
    if (t.charAt(t.length - 1) === "\n") n--
    return n
  }
  readonly property string heroMeta: {
    if (notice !== "") return notice
    var status = (store.dirty || store.saving) ? "Saving…" : "Saved"
    return status + " · " + (pinned ? "pinned · drag to move" : "click outside to close")
  }

  // Whichever surface is showing owns the live content item.
  readonly property Item contentItem: pinned ? pinnedLoader.item : kbLoader.item

  // ---- lifecycle --------------------------------------------------------------

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: {
    cursorActive = false
    if (!opened) store.flush()
    if (pinned && store.stateLoaded && store.pinnedVisible !== opened) {
      store.pinnedVisible = opened
      store.saveState()
    }
  }

  Component.onDestruction: store.flush()

  function setPinned(value) {
    var v = !!value
    if (store.pinned === v) return
    store.flush()
    store.pinned = v
    store.pinnedVisible = v && opened
    store.saveState()
    // Re-home keyboard focus in whichever surface just took over.
    Qt.callLater(function() { if (root.opened && root.contentItem) root.contentItem.focusEditor() })
  }

  // ---- focus / cursor -------------------------------------------------------------

  function focusEditor() {
    cursorActive = false
    if (contentItem) contentItem.focusEditor()
  }

  function focusClips(index) {
    if (clips.length === 0) return
    cursorActive = true
    cursorIndex = Math.max(0, Math.min(clips.length - 1, index))
    if (contentItem) { contentItem.focusKeys(); contentItem.scrollToClip(cursorIndex) }
  }

  function setCursor(index) {
    cursorActive = true
    cursorIndex = index
  }

  function moveCursor(dx, dy) {
    var n = clips.length
    if (n === 0) { focusEditor(); return }
    if (!cursorActive) { focusClips(dy < 0 ? n - 1 : 0); return }
    var next = cursorIndex + dy
    if (next < 0) { focusEditor(); return }
    if (next >= n) next = n - 1
    cursorIndex = next
    if (contentItem) contentItem.scrollToClip(cursorIndex)
  }

  // ---- clips ------------------------------------------------------------------------

  function copyText(text, message) {
    var t = String(text || "")
    if (t === "") return
    Quickshell.execDetached(["bash", "-c", "printf %s " + Util.shellQuote(t) + " | wl-copy"])
    flash(message || "Copied to clipboard")
  }

  function copyClip(index) {
    var c = clips[index]
    if (c) copyText(c.text)
  }

  function copyCursor() {
    if (cursorActive) copyClip(cursorIndex)
  }

  function removeClip(index) {
    if (!store.removeClip(index)) return
    var n = clips.length
    if (n === 0) focusEditor()
    else if (cursorActive && cursorIndex >= n) cursorIndex = n - 1
  }

  function removeCursor() {
    if (cursorActive) removeClip(cursorIndex)
  }

  function openCursorLink() {
    if (!cursorActive) return
    var c = clips[cursorIndex]
    var href = c ? Links.firstHref(c.text) : ""
    if (href) Qt.openUrlExternally(href)
  }

  // Pull the current clipboard onto the shelf.
  function clipFromClipboard() {
    if (pasteProc.running) return
    pasteProc.running = true
  }

  function addClip(text) {
    var r = store.addClip(text)
    if (r === "added") { flash("Clipped"); setCursor(0) }
    else if (r === "duplicate") flash("Already on the shelf")
    else flash("Clipboard is empty")
    return r
  }

  // Tagged probe so the card can say what actually happened: "T<text>" when
  // the clipboard has text, "N" when it holds something else (an image, a
  // file), "E" when it's empty.
  Process {
    id: pasteProc
    running: false
    command: ["bash", "-c",
      "out=$(wl-paste --no-newline --type text 2>/dev/null) && printf 'T%s' \"$out\" || { wl-paste --list-types >/dev/null 2>&1 && printf N || printf E; }"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var tag = text.charAt(0)
        if (tag === "T") root.addClip(text.slice(1))
        else if (tag === "N") root.flash("Clipboard holds an image, not text", 2600)
        else root.flash("Clipboard is empty", 2600)
      }
    }
  }

  function flash(text, ms) {
    notice = text
    noticeTimer.interval = ms || 1400
    noticeTimer.restart()
  }

  Timer {
    id: noticeTimer
    interval: 1400
    onTriggered: root.notice = ""
  }

  // ---- data ---------------------------------------------------------------------

  Store {
    id: store
    dir: root.dataDir
    maxClips: root.maxClips
    onReady: if (pinned && pinnedVisible) root.open()
  }

  // ---- IPC ----------------------------------------------------------------------

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function pin(): string { root.setPinned(true); return "ok" }
    function unpin(): string { root.setPinned(false); return "ok" }
    function togglePin(): string { root.setPinned(!root.pinned); return root.pinned ? "pinned" : "unpinned" }
    // Move the pinned card to x,y (screen px from top-left), or back under the icon.
    function moveTo(x: int, y: int): string { var p = root.moveWindowTo(x, y); return p.x + "," + p.y }
    function resetPosition(): string { root.resetPosition(); return "ok" }
    // Append a line to the notepad.
    function append(text: string): string { store.append(text); return "ok" }
    // Put text on the clip shelf; no argument = the current clipboard.
    function clip(text: string): string { return text === "" ? (root.clipFromClipboard(), "ok") : root.addClip(text) }
    function clipClipboard(): string { root.clipFromClipboard(); return "ok" }
    function copyClip(pos: int): string {
      if (!root.clips[pos]) return "no such clip"
      root.copyClip(pos)
      return "ok"
    }
    function removeClip(pos: int): string { return store.removeClip(pos) ? "ok" : "no such clip" }
    function clearClips(): string { store.clearClips(); return "ok" }
    function text(): string { return store.text }
    function state(): string {
      return JSON.stringify({
        opened: root.opened, pinned: root.pinned, dir: root.dataDir,
        window: store.hasPinPos ? { x: store.pinX, y: store.pinY, w: store.pinW, h: store.pinH } : null,
        notes: store.notesPath, lines: root.lineCount, dirty: store.dirty,
        clips: root.clips
      })
    }
  }

  // ---- bar button ---------------------------------------------------------------

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰠮"
    tooltipText: "Notes"
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) root.setPinned(!root.pinned)
      else root.summonOrToggle()
    }
  }

  // ---- unpinned: standard shell popout ---------------------------------------

  KeyboardPanel {
    id: kbPanel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened && !root.pinned
    focusTarget: kbLoader.item ? kbLoader.item.editor : null
    contentWidth: kbPanel.fittedContentWidth(root.cardWidth)
    contentHeight: kbPanel.fittedContentHeight(kbLoader.item ? kbLoader.item.implicitHeight : 0, root.cardCap)

    Loader {
      id: kbLoader
      anchors.fill: parent
      active: kbPanel.visible
      sourceComponent: contentComponent
    }
  }

  // ---- pinned: a real floating window -------------------------------------------
  //
  // Pinned, the card is an ordinary xdg toplevel rather than a layer surface,
  // so Hyprland stacks it like any other floating window: click Chrome and
  // Chrome comes over it, click the note (or its bar icon) and it comes back.
  // A layer surface can only sit above every window (Top) or below all of
  // them (Bottom), never in between.
  //
  // Before each showing, a named Hyprland rule (via `hyprctl eval`) floats it
  // at its saved spot and size. It goes through Omarchy's o.window helper so
  // floating workspaces count it as floating on its own account and leave
  // its size and position alone; plain hl.window_rule is the fallback.

  readonly property string windowTitle: "rdf.notes"
  readonly property var barWindow: button.QsWindow.window
  readonly property var barScreen: barWindow ? barWindow.screen : null
  readonly property int defaultWinWidth: kbPanel.fittedContentWidth(root.cardWidth)
  readonly property int defaultWinHeight: Math.min(root.cardCap, Style.space(520))
  readonly property int minWinWidth: Style.space(260)
  readonly property int minWinHeight: Style.space(240)

  // The rule for this showing is in place; the window maps once it is.
  property bool ruleReady: false
  readonly property bool wantWindow: root.opened && root.pinned

  onWantWindowChanged: {
    if (wantWindow) applyRule()
    else { readGeometry(); ruleReady = false }
  }

  TransformWatcher {
    id: anchorWatcher
    a: root.barWindow ? root.barWindow.contentItem : null
    b: button
  }

  // Default spot: under the bar icon, screen-local logical px.
  function defaultOrigin(w, h) {
    anchorWatcher.transform  // reactive dependency on bar layout
    var win = root.barWindow
    var scr = root.barScreen
    var gap = Style.gapsOut
    if (!win || !scr || !root.bar) return clampBox(gap, gap, w, h)
    var p = button.mapToItem(win.contentItem, 0, 0)
    // Measured from the icon, not the bar window: the bar's layer surface
    // can span the whole screen (its input mask is what keeps it thin).
    var pos = root.bar.position
    var x, y
    if (pos === "bottom") { x = p.x + button.width / 2 - w / 2; y = p.y - h - gap }
    else if (pos === "left") { x = p.x + button.width + gap; y = p.y + button.height / 2 - h / 2 }
    else if (pos === "right") { x = p.x - w - gap; y = p.y + button.height / 2 - h / 2 }
    else { x = p.x + button.width / 2 - w / 2; y = p.y + button.height + gap }
    return clampBox(x, y, w, h)
  }

  // Keep a w×h box fully on the bar's screen.
  function clampBox(x, y, w, h) {
    var scr = root.barScreen
    var m = Style.gapsOut
    if (scr) {
      x = Math.max(m, Math.min(x, scr.width - w - m))
      y = Math.max(m, Math.min(y, scr.height - h - m))
    }
    return Qt.point(Math.round(x), Math.round(y))
  }

  // Where and how big the window opens: the saved geometry if there is one.
  function targetGeometry() {
    var w = store.pinW > 0 ? Math.max(minWinWidth, store.pinW) : defaultWinWidth
    var h = store.pinH > 0 ? Math.max(minWinHeight, store.pinH) : defaultWinHeight
    if (root.barScreen) {
      w = Math.min(w, root.barScreen.width - 2 * Style.gapsOut)
      h = Math.min(h, root.barScreen.height - 2 * Style.gapsOut)
    }
    var p = store.hasPinPos ? clampBox(store.pinX, store.pinY, w, h) : defaultOrigin(w, h)
    return { x: p.x, y: p.y, w: Math.round(w), h: Math.round(h) }
  }

  function ruleLua(g) {
    var title = "^" + root.windowTitle.replace(/\./g, "\\\\.") + "$"
    return 'local m = { class = "^org\\\\.quickshell$", title = "' + title + '" }\n'
      + 'local r = { name = "rdf-notes", float = true, size = { ' + g.w + ', ' + g.h + ' }, move = { ' + g.x + ', ' + g.y + ' } }\n'
      + 'local seen = false\n'
      + 'if o and o.floating_apps then for _, p in ipairs(o.floating_apps.title) do if p == m.title then seen = true end end end\n'
      + 'if o and o.window and not seen then o.window(m, r) else r.match = m; hl.window_rule(r) end\n'
  }

  function applyRule() {
    if (ruleProc.running) return
    ruleProc.command = ["hyprctl", "eval", ruleLua(targetGeometry())]
    ruleProc.running = true
  }

  Process {
    id: ruleProc
    running: false
    // Map even if the rule failed: a window in the wrong spot beats none.
    onExited: function(code) {
      if (code !== 0) console.warn("rdf.notes: hyprctl eval exited " + code)
      root.ruleReady = true
    }
  }

  // ---- the live window, as Hyprland sees it --------------------------------------

  function ourToplevel() {
    var list = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (var i = 0; i < list.length; i++) if (list[i].title === root.windowTitle) return list[i]
    return null
  }

  function addressOf(t) {
    var a = t ? String(t.address || "") : ""
    if (a === "") return ""
    return a.indexOf("0x") === 0 ? a : "0x" + a
  }

  // Read where the window is from Hyprland's last report and save it if it
  // moved or was resized. Positions are kept relative to its monitor.
  function readGeometry() {
    var t = ourToplevel()
    var ipc = t ? t.lastIpcObject : null
    if (!ipc || !ipc.at || !ipc.size || ipc.floating === false) return
    var mon = t.monitor && t.monitor.lastIpcObject ? t.monitor.lastIpcObject : null
    var x = ipc.at[0] - (mon ? mon.x : 0)
    var y = ipc.at[1] - (mon ? mon.y : 0)
    var w = ipc.size[0], h = ipc.size[1]
    if (store.hasPinPos && store.pinX === x && store.pinY === y && store.pinW === w && store.pinH === h) return
    store.setPinGeometry(x, y, w, h)
  }

  // Hyprland reports no event for a finished drag or resize, so poll while
  // the window is up: read the last report, ask for a fresh one.
  Timer {
    interval: 1000
    repeat: true
    running: pinnedWindow.visible
    onTriggered: { root.readGeometry(); Hyprland.refreshToplevels() }
  }

  function dispatchOnWindow(lua) {
    var addr = addressOf(ourToplevel())
    if (!/^0x[0-9a-f]+$/i.test(addr)) return false
    Hyprland.dispatch(lua.replace("%W", 'hl.get_window("address:' + addr + '")'))
    return true
  }

  // Move the live window (if any) and remember the spot. Screen-local px.
  function moveWindowTo(x, y) {
    var g = targetGeometry()
    var p = clampBox(x, y, g.w, g.h)
    store.setPinGeometry(p.x, p.y, g.w, g.h)
    var t = ourToplevel()
    var mon = t && t.monitor && t.monitor.lastIpcObject ? t.monitor.lastIpcObject : null
    dispatchOnWindow('hl.dsp.window.move({ x = ' + (p.x + (mon ? mon.x : 0)) + ', y = ' + (p.y + (mon ? mon.y : 0)) + ', relative = false, window = %W })')
    return p
  }

  function resetPosition() {
    store.resetPinPos()
    var g = targetGeometry()
    moveWindowTo(g.x, g.y)
    store.resetPinPos()
  }

  // Bar icon while pinned: a window that is open but buried (or on another
  // workspace) is brought to this workspace and focused; only an already
  // focused one is closed.
  function summonOrToggle() {
    var t = ourToplevel()
    if (!root.pinned || !pinnedWindow.visible || !t || t.activated) { root.toggle(); return }
    var ws = Hyprland.focusedWorkspace
    if (ws && (!t.workspace || t.workspace.id !== ws.id))
      dispatchOnWindow('hl.dsp.window.move({ workspace = "' + ws.id + '", follow = false, window = %W })')
    dispatchOnWindow('hl.dsp.focus({ window = %W })')
  }

  FloatingWindow {
    id: pinnedWindow
    visible: root.wantWindow && root.ruleReady
    title: root.windowTitle
    color: Color.popups.background
    implicitWidth: root.defaultWinWidth
    implicitHeight: root.defaultWinHeight
    minimumSize: Qt.size(root.minWinWidth, root.minWinHeight)

    // Closed from Hyprland (SUPER+W): treat it as closing the card.
    onVisibleChanged: if (!visible && root.wantWindow && root.ruleReady) root.close()

    Loader {
      id: pinnedLoader
      anchors.fill: parent
      anchors.margins: kbPanel.padding
      active: pinnedWindow.visible
      sourceComponent: contentComponent
      onLoaded: {
        item.fillHeight = true
        Qt.callLater(function() { if (pinnedLoader.item) pinnedLoader.item.focusEditor() })
      }
    }
  }

  // ---- card content (shared by both surfaces) ---------------------------------

  Component {
    id: contentComponent

    Item {
      id: content
      property alias editor: editor
      property alias keyCatcher: keyCatcher
      // In the pinned window the card is as tall as the window, and the pad
      // takes whatever the rest of the card leaves.
      property bool fillHeight: false
      implicitHeight: column.implicitHeight

      // Guards the editor's onTextChanged while we push store text into it.
      property bool syncing: false

      function focusKeys() { keyCatcher.forceActiveFocus() }
      function focusEditor() {
        editor.forceActiveFocus()
      }
      function syncFromStore(toEnd) {
        if (editor.text === store.text) return
        syncing = true
        var pos = editor.cursorPosition
        editor.text = store.text
        editor.cursorPosition = toEnd ? editor.length : Math.min(pos, editor.length)
        syncing = false
      }
      function scrollToClip(i) {
        var item = clipRepeater.itemAt(i)
        if (!item) return
        Qt.callLater(function() {
          if (!item) return
          var top = item.y
          var bottom = top + item.height
          var viewTop = clipsFlick.contentY
          var viewBottom = viewTop + clipsFlick.height
          var maxY = Math.max(0, clipsFlick.contentHeight - clipsFlick.height)
          if (top < viewTop) clipsFlick.contentY = Math.max(0, top)
          else if (bottom > viewBottom) clipsFlick.contentY = Math.min(maxY, bottom - clipsFlick.height)
        })
      }

      Component.onCompleted: syncFromStore(true)

      Connections {
        target: store
        function onExternalRevisionChanged() { content.syncFromStore(false) }
        function onNotesLoadedChanged() { if (store.notesLoaded) content.syncFromStore(true) }
      }

      // Everything but the editor, so the editor can grow to fill what's left.
      readonly property real chromeHeight: hero.height + sep.height
                                           + clipsBlock.height + footer.height
                                           + column.spacing * 4
      readonly property real editorMin: Style.space(150)
      readonly property real editorMax: Math.max(editorMin, root.cardCap - kbPanel.verticalContentInset - chromeHeight)

      PanelKeyCatcher {
        id: keyCatcher
        anchors.fill: parent
        blocked: editor.activeFocus
        onMoveRequested: function(dx, dy) { root.moveCursor(dx, dy) }
        onActivateRequested: root.copyCursor()
        onCloseRequested: root.close()
        onDeleteRequested: root.removeCursor()
        onTabRequested: function(direction) { root.focusEditor() }
        onTextKey: function(t) {
          if (t === "i" || t === "a" || t === "e" || t === "/") root.focusEditor()
          else if (t === "y" || t === "c") root.copyCursor()
          else if (t === "v" || t === "V") root.clipFromClipboard()
          else if (t === "p" || t === "P") root.setPinned(!root.pinned)
          else if (t === "o" || t === "O") root.openCursorLink()
          else if (t === "C") store.clearClips()
        }

        // Pinned only: the header is a drag handle that hands the move to
        // Hyprland (double-click = back under the icon). Declared before the
        // column so the pin button, which sits above it, keeps its own
        // clicks; the hero's labels don't take the mouse, so presses on them
        // fall through to here.
        MouseArea {
          id: dragArea
          enabled: root.pinned
          x: column.x + hero.x
          y: column.y + hero.y
          width: Math.max(0, hero.width - hero.trailingInset)
          height: hero.height
          acceptedButtons: Qt.LeftButton
          hoverEnabled: true
          cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
          property real pressX: 0
          property real pressY: 0

          onPressed: function(mouse) { pressX = mouse.x; pressY = mouse.y }
          // Start the move only once the pointer actually travels, so a
          // double-click still reaches onDoubleClicked.
          onPositionChanged: function(mouse) {
            if (!pressed) return
            if (Math.abs(mouse.x - pressX) + Math.abs(mouse.y - pressY) < Style.space(4)) return
            pinnedWindow.startSystemMove()
          }
          onDoubleClicked: root.resetPosition()

          PanelToolTip {
            visible: dragArea.containsMouse && !dragArea.pressed
            text: "Drag to move · double-click to put it back under the icon"
            fontFamily: root.fontFamily
          }
        }

        Column {
          id: column
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          spacing: Style.space(10)

          PanelHero {
            id: hero
            width: parent.width
            title: "Notes"
            meta: root.heroMeta
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconComponent: Component {
              Text {
                text: "󰠮"
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
            trailingControl: Component {
              PanelActionButton {
                iconText: root.pinned ? "󰐃" : "󰤱"
                bordered: true
                hasCursor: root.pinned
                foreground: root.foreground
                hoverColor: root.foreground
                fontFamily: root.fontFamily
                tooltipText: root.pinned ? "Unpin — closes when you click away (ctrl+p)" : "Pin — stays open while you work (ctrl+p)"
                onClicked: root.setPinned(!root.pinned)
              }
            }
          }

          PanelSeparator { id: sep; foreground: root.foreground }

          // -- the pad --
          BorderSurface {
            id: editorFrame
            width: parent.width
            readonly property bool hot: editorHover.hovered
            readonly property var spec: Border.controlSpec(editor.activeFocus ? "focus" : (hot ? "hover-cursor" : "normal"), root.foreground, Color.accent)
            readonly property real padX: Style.spacing.controlPaddingX
            readonly property real padY: Style.spacing.inputPaddingY
            implicitHeight: content.fillHeight
                            ? Math.max(Style.space(60), content.height - content.chromeHeight)
                            : Math.max(content.editorMin,
                                       Math.min(content.editorMax,
                                                editor.implicitHeight + padY * 2 + Border.top(spec) + Border.bottom(spec)))
            color: Style.controlFill(editor.activeFocus, hot, root.foreground, Color.accent)
            borderSpec: spec
            radius: Style.cornerRadius

            HoverHandler { id: editorHover }

            Flickable {
              id: editorFlick
              anchors.fill: parent
              anchors.topMargin: editorFrame.borderTop + editorFrame.padY
              anchors.bottomMargin: editorFrame.borderBottom + editorFrame.padY
              anchors.leftMargin: editorFrame.borderLeft + editorFrame.padX
              anchors.rightMargin: editorFrame.borderRight + editorFrame.padX
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              flickableDirection: Flickable.VerticalFlick
              interactive: contentHeight > height
              ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

              TextArea.flickable: TextArea {
                id: editor
                wrapMode: TextEdit.Wrap
                textFormat: TextEdit.PlainText
                padding: 0
                background: null
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                color: root.foreground
                selectionColor: Style.selectionFillFor(root.foreground, Color.accent)
                selectedTextColor: root.foreground
                placeholderText: "Type anything — it saves itself."
                placeholderTextColor: Qt.darker(root.foreground, 1.6)
                selectByMouse: true
                persistentSelection: true
                tabStopDistance: Style.space(24)

                onTextChanged: if (!content.syncing) store.setText(text)
                onActiveFocusChanged: if (activeFocus) root.cursorActive = false

                Keys.onPressed: function(event) {
                  var ctrl = event.modifiers & Qt.ControlModifier
                  if (event.key === Qt.Key_Escape) { root.close(); event.accepted = true; return }
                  if (ctrl && (event.key === Qt.Key_P)) { root.setPinned(!root.pinned); event.accepted = true; return }
                  if (ctrl && (event.key === Qt.Key_S)) { store.flush(); root.flash("Saved"); event.accepted = true; return }
                  if (ctrl && event.key === Qt.Key_O) {
                    var href = Links.hrefAt(text, cursorPosition)
                    if (href) Qt.openUrlExternally(href)
                    event.accepted = true
                    return
                  }
                  if (event.key === Qt.Key_Tab && root.clips.length > 0) {
                    root.focusClips(0); event.accepted = true; return
                  }
                }

                // ctrl+click a URL opens it; everything else is the editor's.
                MouseArea {
                  anchors.fill: parent
                  acceptedButtons: Qt.LeftButton
                  cursorShape: Qt.IBeamCursor
                  property bool ctrlDown: false
                  onPressed: function(mouse) {
                    ctrlDown = (mouse.modifiers & Qt.ControlModifier) !== 0
                    if (ctrlDown) {
                      var href = Links.hrefAt(editor.text, editor.positionAt(mouse.x, mouse.y))
                      if (href) { Qt.openUrlExternally(href); mouse.accepted = true; return }
                    }
                    mouse.accepted = false
                  }
                }
              }
            }
          }

          // -- clips --
          Column {
            id: clipsBlock
            width: parent.width
            spacing: Style.space(4)

            Item {
              width: parent.width
              implicitHeight: Math.max(clipsHeader.implicitHeight, pasteLink.implicitHeight)

              PanelSectionHeader {
                id: clipsHeader
                anchors.left: parent.left
                anchors.leftMargin: Style.space(4)
                anchors.verticalCenter: parent.verticalCenter
                text: root.clips.length > 0 ? "Clips · " + root.clips.length : "Clips"
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              Row {
                anchors.right: parent.right
                anchors.rightMargin: Style.space(4)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(14)

                Text {
                  id: clearLink
                  visible: root.clips.length > 0
                  text: "clear"
                  color: clearHover.hovered ? root.urgent : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  HoverHandler { id: clearHover; cursorShape: Qt.PointingHandCursor }
                  TapHandler { onTapped: store.clearClips() }
                  PanelToolTip { visible: clearHover.hovered; text: "Remove every clip (Shift+C)"; fontFamily: root.fontFamily }
                }

                Text {
                  id: pasteLink
                  text: "󰅇 paste"
                  color: pasteHover.hovered ? root.foreground : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  HoverHandler { id: pasteHover; cursorShape: Qt.PointingHandCursor }
                  TapHandler { onTapped: root.clipFromClipboard() }
                  PanelToolTip { visible: pasteHover.hovered; text: "Put the current clipboard on the shelf (v)"; fontFamily: root.fontFamily }
                }
              }
            }

            Flickable {
              id: clipsFlick
              width: parent.width
              implicitHeight: Math.min(clipsList.implicitHeight,
                                       root.clipRowsVisible * (Style.spacing.popupRowHeight + clipsList.spacing))
              contentWidth: width
              contentHeight: clipsList.implicitHeight
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              flickableDirection: Flickable.VerticalFlick
              interactive: contentHeight > height
              ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

              Column {
                id: clipsList
                width: clipsFlick.width
                spacing: Style.space(2)

                Text {
                  visible: root.clips.length === 0
                  width: parent.width
                  text: "Nothing here — copy something, then 󰅇 paste to park it."
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                  topPadding: Style.space(4)
                  bottomPadding: Style.space(4)
                  leftPadding: Style.space(10)
                }

                Repeater {
                  id: clipRepeater
                  model: root.clips
                  ClipRow {
                    required property var modelData
                    required property int index
                    width: clipsList.width
                    clipData: modelData
                    rowIndex: index
                  }
                }
              }
            }
          }

          // -- footer --
          Item {
            id: footer
            width: parent.width
            implicitHeight: Math.max(footLeft.implicitHeight, footRight.implicitHeight)

            Text {
              id: footLeft
              anchors.left: parent.left
              anchors.leftMargin: Style.space(4)
              text: "notes.md · " + root.lineCount + (root.lineCount === 1 ? " line" : " lines")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
              width: parent.width - footRight.implicitWidth - Style.space(16)
            }

            Text {
              id: footRight
              anchors.right: parent.right
              anchors.rightMargin: Style.space(4)
              text: (root.clips.length > 0 ? "tab clips · " : "") + "ctrl+p pin · esc close"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }
        }
      }
    }
  }

  // ---- one clip row -----------------------------------------------------------------

  component ClipRow: CursorSurface {
    id: row
    property var clipData: null
    property int rowIndex: 0
    readonly property string clipText: clipData ? String(clipData.text) : ""
    readonly property var lines: clipText.replace(/\s+$/, "").split("\n")
    readonly property string firstLine: {
      for (var i = 0; i < lines.length; i++) if (lines[i].trim() !== "") return lines[i].trim()
      return lines[0] || ""
    }

    hasCursor: root.cursorActive && root.cursorIndex === rowIndex
    foreground: root.foreground
    implicitHeight: Style.spacing.popupRowHeight
    color: hasCursor ? fill : "transparent"

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: root.setCursor(row.rowIndex)
      onPressed: function(mouse) {
        // Take focus away from the editor so the row keys (y/x/o) work.
        if (root.contentItem) root.contentItem.focusKeys()
        root.setCursor(row.rowIndex)
      }
      onClicked: root.copyClip(row.rowIndex)

      PanelToolTip {
        visible: parent.containsMouse && row.lines.length > 1
        text: row.lines.slice(0, 8).join("\n") + (row.lines.length > 8 ? "\n…" : "")
        fontFamily: root.fontFamily
      }
    }

    RowLayout {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(6)
      spacing: Style.space(8)

      Text {
        Layout.alignment: Qt.AlignVCenter
        text: "󰅇"
        color: row.hasCursor ? root.foreground : root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }

      Text {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignVCenter
        text: row.firstLine
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
        maximumLineCount: 1
      }

      Text {
        visible: row.lines.length > 1
        Layout.alignment: Qt.AlignVCenter
        text: row.lines.length + " lines"
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }

      PanelActionButton {
        Layout.alignment: Qt.AlignVCenter
        iconText: "󰆏"
        foreground: row.hasCursor ? root.foreground : root.dim
        hoverColor: root.foreground
        fontFamily: root.fontFamily
        tooltipText: "Copy back to clipboard (y)"
        onClicked: root.copyClip(row.rowIndex)
      }

      PanelActionButton {
        visible: row.hasCursor
        Layout.alignment: Qt.AlignVCenter
        iconText: "󰅖"
        foreground: root.foreground
        hoverColor: root.urgent
        fontFamily: root.fontFamily
        tooltipText: "Remove (x)"
        onClicked: root.removeClip(row.rowIndex)
      }
    }
  }
}
