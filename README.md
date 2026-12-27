# Dragshot

Take a batch of screenshots by dragging. Start a session from the Omarchy bar, and every drag with the left mouse button is a screenshot until you stop. Then paste them all at once.

![The Dragshot panel](preview.png)

![Dragging a selection](preview-selection.png)

## Install

```bash
omarchy plugin add https://github.com/bh808303/omarchy-dragshot.git --enable
```

Everything it needs comes with Omarchy: Hyprland (`hyprctl`), `grim`, Python 3, `gio` for the trash and `xdg-open`. Installing changes nothing in your Hyprland config.

## Use

| | |
|---|---|
| **Right click** the bar icon | Start or stop a session |
| **Left click** the bar icon | Open the panel |
| **Drag** during a session | Take a screenshot of the selection |
| **Esc** while dragging | Cancel the selection |
| **Ctrl or Shift + drag** | Drag normally, without a screenshot |

Clicking and scrolling keep working during a session. When you stop, all screenshots are on the clipboard as files, ready to paste.

In the panel you can:

- name the session, before or during it
- click a screenshot to open it, or drag it into another window
- delete a screenshot with its ×; it goes to the trash
- load an earlier session with **Sessions**
- copy all its screenshots again with **Clipboard**

Capturing waits while the panel is open.

## Files

Each session gets its own folder in your Omarchy screenshot folder, usually `~/Pictures/Screenshots`:

```
Client_A/Client_A-shot001.png        named session
2026-12-26_15-41-48/001.png          session without a name
```

## Keyboard shortcut

There is none by default. Bind this command to start and stop a session:

```bash
omarchy-shell bh808303.dragshot toggle
```

## How it works

During a session Dragshot claims the plain left mouse button in Hyprland, through temporary binds that are never written to your config. A drag becomes a screenshot, taken with `grim`. A plain click is passed on by a small helper that acts as a virtual mouse. Dragshot makes no network connections.

English and Dutch are included. To add a language, copy `i18n/en.json`.

## Good to know

Tested on one machine with two monitors of different resolution and scale. Please open an issue if something is off.

At most three screenshots are taken at once. If you drag again while all three are still busy, no selection appears and nothing is captured.

## Remove

```bash
omarchy plugin remove bh808303.dragshot
```

Stop a running session first. Two things stay behind, and you can delete them yourself:

- your screenshots
- `~/.local/state/dragshot/`, one small file with the path of the last session

## License

MIT
