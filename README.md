# OmarchyNotes

A plain notepad for the Omarchy shell bar (Quickshell / Hyprland). One icon
(󰠮) in the right cluster; click it for a minimal card: a text area that
saves itself and one hint line. Pinnable, movable, IPC-drivable.

![preview](preview.png)

- **The pad** — a free-text editor over `~/.local/share/omarchy-notes/notes.md`.
  Click the icon and the cursor is already in the text. It autosaves ~500 ms
  after the last keystroke (atomic write; also flushed on close, on pin, and
  `Ctrl+S` if you're twitchy). The file is watched, so edits from nvim or a synced copy show up live (your
  unsaved keystrokes win if both happen at once). The pad grows with its
  content up to the card's max height, then scrolls; in the pinned window it
  fills the window.
- **Links** — `Ctrl+click` a URL in the pad (or `Ctrl+O` with the cursor on
  one) opens it with `xdg-open`.
- **Pin** — `Ctrl+P` (or middle-click the bar icon). Unpinned, the card is
  a normal popout: click outside to dismiss.
  Pinned, it becomes an ordinary floating window (title `rdf.notes`), so it
  stacks like one: click another window and that one comes over the note,
  click the note and it comes back. The bar icon brings a buried note (or one
  on another workspace) to the front on this workspace, and closes it only
  when it is already focused. Pin state persists in `state.json`.
- **Move and resize** — pinned, drag the `ctrl+p pin · esc close` hint row
  along the bottom, or move and resize it like any window (`Super`+drag).
  Double-click the hint row to put it back under the bar icon. Position and size are saved in
  `state.json` and clamped to the screen when it opens. On each showing the
  plugin registers a Hyprland float rule for its window through `hyprctl
  eval` and Omarchy's `o.window`, so floating workspaces leave its size and
  spot alone; nothing is written to your Hyprland config.

## Install

```bash
omarchy plugin add https://github.com/Robindfuller/omarchy-notes --enable
```

That's the whole install: the repo root is the plugin. Enable the Notes
widget in the bar settings (or add `{"id":"rdf.notes"}` to `bar.layout.right`
in `~/.config/omarchy/shell.json`) and restart the shell.

### From a checkout

```bash
git clone https://github.com/Robindfuller/omarchy-notes
cd omarchy-notes
./install.sh          # symlinks the repo as the plugin, creates the data dir, adds rdf.notes to bar.layout.right
omarchy restart shell
```

`install.sh` backs up `shell.json` before touching it and won't add a second
entry if one is already there. `uninstall.sh` reverses the layout change and
unlinks the plugin; the notes stay.

## Dependencies

Everything is in the Omarchy base install: `xdg-open` for links, `hyprctl`
for the pinned window's float rule, and `jq` for `install.sh`'s layout edit. License is MIT.

## Config (shell.json, the layout entry)

```json
{ "id": "rdf.notes", "dir": "~/.local/share/omarchy-notes", "maxHeight": 620, "width": 400 }
```

## Keyboard

In the pad: type. `Esc` close · `Ctrl+P` pin/unpin · `Ctrl+S` save now ·
`Ctrl+O` open link under cursor.

## IPC

```bash
omarchy-shell rdf.notes toggle|show|hide
omarchy-shell rdf.notes pin|unpin|togglePin
omarchy-shell rdf.notes moveTo 300 400         # pinned window to x,y (px from monitor top-left)
omarchy-shell rdf.notes resetPosition          # back under the bar icon
omarchy-shell rdf.notes append "a line for the pad"
omarchy-shell rdf.notes text                   # print the pad
omarchy-shell rdf.notes state                  # JSON: opened, pinned, window, lines…
```

## Files

```
Panel.qml   bar icon, the card (popout + pinned window), editor, IPC
Store.qml   notes.md (debounced atomic save, watched), state.json
Links.js    URL detection for ctrl+click / ctrl+o
```
