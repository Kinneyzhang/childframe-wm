# childframe-wm manual

This manual is for people who want to use the window manager: what it does, which
keys it answers, how to configure it and what to do when something looks wrong.
The Commentary in `childframe-wm.el` lists every public function with its
signature and is the authoritative inventory; this file explains how they fit
together.

## 1. What a window is here

A window is a real child frame that shows an ordinary buffer. That is the whole
point: `isearch`, completion, Dired, Magit, your own key bindings and the major
mode all behave as they do in any Emacs window, because they are in one.

```
controller ── windows ── pane ── frame ── buffer
     │            │        └── tabs: buffer, title, id
     │            └── rect, workspace, state (normal or minimized), close policy
     └── workspaces, active workspace, layout, stacking order, focus history
```

Five terms are used throughout:

| Word | Meaning |
| --- | --- |
| controller | the record of what exists and where it is |
| pane | one child frame, holding exactly one Emacs window |
| tab | one buffer shown in a pane; a pane can hold several and shows one at a time |
| workspace | a named group of panes; only the active workspace is on screen |
| layout | how panes are placed: `tiled` (default) or `floating`; individual panes can also float above `tiled` |

## 2. Install and start

Install with Emacs 30+'s built-in `package-vc-install`, or clone the repository
and add only its root directory to `load-path` (`childframe-wm.el` automatically
discovers `lisp/`, including under native compilation):

```elisp
;; Option 1: built-in package-vc-install
(package-vc-install "https://github.com/Kinneyzhang/childframe-wm")

;; Option 2: manual clone
(add-to-list 'load-path "~/src/childframe-wm")
(require 'childframe-wm)

(childframe-wm-mode 1)
```

Enabling `childframe-wm-mode` activates the whole window manager: pane chrome
mouse handling, the on-demand top taskbar (`childframe-wm-dock-style`), special
`display-buffer` popup routing (`childframe-wm-display-buffer-action`), the
fallback mode-line layout indicator, and exit session auto-save
(`childframe-wm-session-file`). Set any of those options to `nil` if you want
to turn off that subsystem individually.

Then open something:

```elisp
(childframe-wm-open-file "~/notes.org")   ; also M-x childframe-wm-open-file
```

Or, from Lisp, with full control:

```elisp
(let* ((controller (childframe-wm-controller))
       (id (childframe-wm-open controller
                               :buffer (get-buffer "*scratch*")
                               :title "scratch"
                               :workspace 'main)))
  (childframe-wm-focus controller id)
  ;; and later
  (childframe-wm-close controller id))
```

Panes are placed by the controller's layout.  A new controller starts in `tiled`
(defaulting to the `master` preset), so opening two buffers with
`M-x childframe-wm-open-buffer` puts them side by side instead of stacking one
over the other.  To change that default:

```elisp
(setq childframe-wm-default-layout 'floating) ; 'tiled or 'floating

(childframe-wm-create :layout 'floating)      ; or just this one controller
```

`childframe-wm-tile-style` picks the default preset (`master`, `grid`, or
`columns`).  Run `M-x childframe-wm-arrange` to reshape tiled panes into a
preset at any time, `M-x childframe-wm-toggle-float` to float or dock a single
pane, or `M-x childframe-wm-toggle-layout` (or click the taskbar/mode-line
pill) to switch between `tiled` and `floating`.

## 3. The first minute

| Step | Command / In-pane standard key | What happens |
| --- | --- | --- |
| open a file | `M-x childframe-wm-open-file` | a pane appears and takes the keyboard |
| split it | `C-x 2` / `C-x 3` (remapped) | a new pane below or to the right |
| move between panes | `C-x o`, or `windmove-*` | the keyboard follows you |
| give one pane everything | `C-x 1` (remapped) | the other panes hide; press again to bring them back |
| add a tab | `C-x t 2` (remapped) | a second tab in the same pane, showing the same buffer |
| close the pane | `C-x 0` (remapped) | the pane goes away, its buffer stays |
| go home | `C-x 5 o` or `M-x childframe-wm-home` | the panes hide and the keyboard returns to the frame; invoke again to bring them back |
| undo / redo | `M-x childframe-wm-undo` / `redo` | reverse or replay the last layout or tab change |

## 4. Keys inside a pane

Every pane carries a minor mode that `remap`s the commands you already know. The
keys keep their own prefix maps, so `C-x C-f` still works inside a pane:
rebinding `C-x 2` in a minor mode map would leave a `C-x` prefix holding only
`2`.

| You press | A normal window would | In a pane |
| --- | --- | --- |
| `C-x 2` | split below | new pane below |
| `C-x 3` | split right | new pane to the right |
| `C-x 0` | delete this window | close this pane |
| `C-x 1` | delete other windows | hide the other panes (press again to restore) |
| `C-x o` | other window | next pane |
| `C-x 5 o` | other frame | back to the parent frame |
| `C-x t 2` | new tab for the frame | new tab in this pane |
| `C-x t o` | next tab | next tab in this pane |
| `C-x t 0` | close this tab | close this pane's tab |
| `C-x t 1` | close other tabs | close this pane's other tabs |
| `M-x windmove-*` | move between windows | move between panes |

## 5. Interactive commands and key bindings

Following Emacs Key Binding Conventions, `childframe-wm-mode` **does not bind
any global keyboard shortcuts by default**. Every operation is a standalone
interactive command; bind individual commands to your preferred keys, or
optionally bind `childframe-wm-command-map` to a prefix key of your choice:

```elisp
;; Option A: bind individual commands directly
(keymap-global-set "s-o" #'childframe-wm-open-file)
(keymap-global-set "s-b" #'childframe-wm-open-buffer)
(keymap-global-set "s-n" #'childframe-wm-cycle)
(keymap-global-set "s-l" #'childframe-wm-toggle-layout)
(keymap-global-set "s-=" #'childframe-wm-balance)
(keymap-global-set "s-u" #'childframe-wm-undo)

;; Option B: optionally bind the ready-made prefix map to any prefix key
(keymap-global-set "C-c w" childframe-wm-command-map)
```

The tables below list every command alongside its key inside the optional
unbound `childframe-wm-command-map`:

### Opening and closing

| Command | Optional map key | Does |
| --- | --- | --- |
| `childframe-wm-open-file` | `f` | open a file in a new pane |
| `childframe-wm-open-buffer` | `b` | open a buffer in a new pane |
| `childframe-wm-open-current-buffer` | `.` | open the current buffer directly in a new pane without prompting |
| `childframe-wm-close-focused` | `c` | close the focused pane |
| `childframe-wm-minimize-focused` | `m` | hide it, keeping its record |
| `childframe-wm-restore-window` | `r` | bring a minimized pane back |
| `childframe-wm-toggle-maximize-focused` | `M` | give it the whole area, or give the others back |

### Moving the keyboard & swapping

| Command | Optional map key | Does |
| --- | --- | --- |
| `childframe-wm-cycle` | `n` | next pane, wrapping |
| `childframe-wm-focus-left` / `down` / `up` / `right` | `h` `j` `k` `l` | focus the nearest pane in that direction |
| `childframe-wm-swap-direction` / `swap-left` / `down` / `up` / `right` | `p` | swap the focused tiled pane with its neighbour |
| `childframe-wm-home` | `o` | hide the panes and go to the parent frame; again to come back |
| `childframe-wm-switch-workspace-interactively` | `w` | pick a workspace by name |
| `childframe-wm-workspace-goto` | `W` | switch directly to the Nth workspace (1-based) |

### Splitting and geometry

| Command | Optional map key | Does |
| --- | --- | --- |
| `childframe-wm-split-below` | `s` | split the focused pane downward |
| `childframe-wm-split-right` | `v` | split it to the right |
| `childframe-wm-nudge` | `<arrow>` / `S-<arrow>` | move (or Shift-resize) by `childframe-wm-nudge-step` pixels; arrows stay transiently repeatable |
| `childframe-wm-swap-master-focused` | `x` | send it to the master slot of a tiled layout |

### Layout and spacing

| Command | Optional map key | Does |
| --- | --- | --- |
| `childframe-wm-toggle-layout` | `L` | toggle between `tiled` and `floating` |
| `childframe-wm-toggle-float` | `F` | float the focused pane above tiled panes, or dock it back |
| `childframe-wm-arrange` | `a` | rearrange tiled panes into `master`, `grid`, or `columns` |
| `childframe-wm-balance` | `=` | rebalance split-tree ratios to equal shares |
| `childframe-wm-set-tile-gap` | `g` | ask for a new gap in pixels and apply it at once |

### Tabs

| Command | Optional map key | Does |
| --- | --- | --- |
| `childframe-wm-tab-new-buffer` | `t` | add a tab and ask for a buffer |
| `childframe-wm-tab-open-file` | `e` | visit a file directly as a new tab of the focused pane |
| `childframe-wm-tab-close-focused` | `T` | close the current tab (the pane closes if it was the last one) |
| `childframe-wm-tab-next-focused` | `]` | next tab |
| `childframe-wm-tab-previous-focused` | `[` | previous tab |
| `childframe-wm-tab-goto` | `1` … `9` | jump to the nth tab (direct when invoked from a digit key) |

### Workspaces

| Command | Optional map key | Does |
| --- | --- | --- |
| `childframe-wm-new-workspace` | `S` | add a workspace and switch to it |
| `childframe-wm-rename-current-workspace` | `R` | rename the active one |
| `childframe-wm-delete-current-workspace` | `D` | delete the active workspace and migrate its panes |
| `childframe-wm-move-focused-to-workspace` | `V` | move the focused pane to another workspace |

### History & Session

| Command | Optional map key | Does |
| --- | --- | --- |
| `childframe-wm-undo` | `u` | reverse the last layout or tab change |
| `childframe-wm-redo` | `U` | replay the last undone layout or tab change |
| `childframe-wm-save-session` / `restore-session` | — | save or restore the active controller session |

## 6. Layouts

Only two workspace layouts exist, paired with per-pane floating:

| Shown | Name | How panes are placed | Dragging a title bar |
| --- | --- | --- | --- |
| `Tiled` | `tiled` (default) | one unified binary split tree starting from `childframe-wm-tile-style` and seamlessly preserving manual splits, drops, and seam drags | drops onto a half of another pane to split/rearrange (floated panes slide freely) |
| `Floating` | `floating` | every pane keeps its own position and size and may overlap | slides the dragged pane without splitting |

### One-shot arrange presets (`childframe-wm-arrange`)

`master`, `grid`, and `columns` are arrange presets inside `tiled` rather than separate top-level modes:

| Preset | Arrangement |
| --- | --- |
| `master` (default) | `childframe-wm-master-count` panes in a column `childframe-wm-master-size` wide, the rest stacked beside it |
| `grid` | a square grid |
| `columns` | equal columns |

After arranging, manual splits (`C-x 2` / `C-x 3`) and seam drags work seamlessly in place (vertical splits rebalance only the vertical axis without squeezing custom column widths). Switching `tiled` → `floating` → `tiled` preserves your split tree; run `M-x childframe-wm-balance` to reset ratios to equal shares. Display labels are customizable via `childframe-wm-layout-labels`.

```elisp
(setq childframe-wm-tile-style 'grid)
(setq childframe-wm-master-size 0.5)
```

### Per-pane floating (`childframe-wm-toggle-float`)

Any individual pane in a `tiled` workspace can be floated above the tiled grid (for reference docs, logs, or scratch notes) without switching the entire workspace to `floating`:

- Run `M-x childframe-wm-toggle-float` (or right-click a pane in the taskbar) to lift the pane onto the floating layer with a `◇` title/taskbar badge and accented border while remaining tiled panes fill the freed space.
- Drag its title bar to move it and drag any edge or corner to resize it independently.
- Run `M-x childframe-wm-toggle-float` again, use its context menu, or drag its title onto a tiled pane's half to dock it back into the split tree.

### The gap between panes

Panes do not leave holes. Each pane paints half of `childframe-wm-tile-gap`
inside its own frame and keeps a one pixel outline, and a mat frame covers the
whole arrangement area in the palette's darkest surface, so nothing behind the
panes can show through a seam.

```elisp
(childframe-wm-set-tile-gap 4)   ; between panes and at the frame edge
```

Measured on a real frame at 4, 8 and 16 pixels: the gap read 4.0, 8.0 and 16.0
points in both directions, and a buffer full of text behind the panes never
appeared in a seam. Setting the gap touches no frame's size, so it is instant and
no pane is reopened.

## 7. Tabs

A pane's title row *is* the tab strip: one chip per tab aligned with the pane's inner padding.

- the focused pane's active tab renders as a solid theme-accent chip with inverted bold ink (paired with a 1 px accent frame border), while unfocused panes stay calm neutral monochrome with subtle borders so focus is unmistakable at a glance
- modified file buffers carry a `*` badge; tooltips show the full file path and modified/read-only state
- each tab remembers its own `point` and `window-start` across switches
- left-click switches to a tab; middle-click closes it; right-clicking anywhere on a pane's title bar opens its native context menu (open file/buffer in new tab, close tab/others, split right/below, minimize, float/dock, solo/maximize, swap master, move workspace, close pane); killing a buffer automatically removes its dead tab (or closes the pane if it was the last tab)

`C-x b` and `C-x C-f` *replace* what the current tab shows rather than adding a
tab: pressing `C-x b` means "show another file in this cell", not "open another
cell". The tab's name, its button in the dock and the title row all follow. A new
tab appears via `childframe-wm-tab-open-file` (visit a file as a tab),
`childframe-wm-tab-new-buffer` (pick a buffer), `C-x t 2` (duplicate the current
tab), right-clicking the title bar, or dragging a tab from another pane.

- a chip takes at most 20 columns and never more than a third of the row, so two
  long names cannot crowd out every other tab; the rest fold into `+N`
- a file name that has to be cut keeps its extension: `notes-from-the-meeting.md`
  becomes `notes-….md`, not `notes-from-the-meet…`
- closing the last tab closes the pane, because a pane with nothing to show has
  nothing to do

Tabs and panes are different things: `C-x t 2` adds a tab (a second view of the
same buffer), `C-x 3` adds a pane.

Every tab is a full pane: after switching to a second tab, title-bar dragging,
edge drags and `C-x 2` work there exactly as they do in the first one. When one
buffer is shown in two panes, its title row follows the pane that has the
keyboard, so clicking a pane shows that pane's tabs.

## 8. Dragging

Drag a pane by its blank title-bar space (or by its chip when the pane has only one tab); in a multi-tab pane, drag a tab chip to reorder or move that tab.

Anywhere in a pane answers by position: a border or left/right fringe resizes, blank title bar or a solo chip drags the whole pane, a multi-tab chip switches to or drags that tab, and the body selects text as usual.  It works the same whatever the buffer holds, including a directory listing or a read-only buffer.

| Grab | Drop on / Action | Result |
| --- | --- | --- |
| blank title bar / solo tab chip | half of another pane | that pane splits; the arrangement re-tiles (in `floating`, moves clamped inside the frame; `ESC`/`C-g` cancels) |
| blank title bar / solo tab chip | empty space | nothing, the pane returns |
| left/right border, fringe, or vertical gutter between panes | drag | move that vertical boundary (`ESC`/`C-g` cancels and reverts) |
| top/bottom border, or horizontal gutter between panes | drag | move that horizontal boundary |
| four corners or 4-way gutter intersection | drag | move both boundaries at once |
| a tab | another pane's title row | the tab is inserted at that position, marked with `▏` |
| a tab | a pane's content (including its own body) | a new pane opens holding that tab (`floating` stays `floating`) |
| a tab | empty space | a new pane opens holding that tab |

While a pane is being dragged, a translucent frame covers the half it would take
and names what would land there.

A pane with a single tab drags the pane when you drag that tab: there is no second
tab to reorder, and carrying the only tab away can only mean carrying the pane.
With two or more tabs a tab drag moves that tab, and dropping it on a body opens a
new pane for it.

A tab shows one of two feedbacks, by where the pointer is: over a title row an
insertion bar, because a tab has an order and the drop lands between two chips;
over a body the same translucent half, because the question there is which half.
One drag never shows both, so the screen never gives two answers.

Measured: dragging `notes.md` onto the right half of the right pane tinted that
half and labelled it `notes.md`, with the preview rectangle matching the half's
pixels exactly.

### Dragging a boundary, per layout

A boundary drag asks the layout what that edge can move, so the arrangement keeps
its promise rather than turning into loose rectangles.

| Layout / Pane | Drag the seam between panes | Drag the pane's own outer edge |
| --- | --- | --- |
| `tiled` (tiled pane) | moves that split's ratio (including outer ancestor splits); neighbours trade space and stay tiled | nothing: an outer edge belongs to the whole arrangement |
| `floating` or floated pane | resizes this pane alone | the same |

`childframe-wm-nudge` (Shift+arrow) or `childframe-wm-resize-edge` is the
keyboard/Lisp equivalent: in `tiled` layout it moves the shared interior seam while
neighbours trade space; in `floating` layout (or on a floated pane) it resizes
only that pane. Dragging a seam updates the active workspace's split tree
directly without mutating `childframe-wm-master-size`; press `ESC` or `C-g`
mid-drag to cancel and revert.

## 9. Workspaces

A workspace is a list of panes that appear together. Switching hides the panes of
the other workspaces; nothing is closed, and switching back restores them,
including which one had the keyboard.

```elisp
(childframe-wm-create :name "*work*" :workspaces '(main docs chat))
(childframe-wm-switch-workspace controller 'docs)
```

Use `childframe-wm-new-workspace` to add one, `childframe-wm-rename-current-workspace`
to rename the active one, `childframe-wm-delete-current-workspace` to delete the
current workspace (migrating its panes to a surviving workspace; the last
workspace cannot be deleted), and `childframe-wm-move-focused-to-workspace` to
move the focused pane into another. Each workspace keeps its own split tree
and `C-x 1` solo state.

## 10. The taskbar

While `childframe-wm-mode` is active and `childframe-wm-dock-style` is non-nil (default `'auto`), `childframe-wm` renders a clean, flat top-bar taskbar **on demand** — enabling `childframe-wm-mode` in your init file leaves `tab-bar-mode` completely untouched (no blank bar) while zero panes are open; it mounts automatically when you open your first pane, stays visible while panes are minimized or parked at `Home`, and unmounts cleanly (turning `tab-bar-mode` back off if `childframe-wm` enabled it itself) once the last pane closes. Set `childframe-wm-dock-style` to `nil` to disable the top bar completely and show the clickable layout indicator in the mode line instead:

- **Standalone 3-zone bar (`auto` default when `tab-bar-mode` was off and no custom `tab-bar-format` widgets are present)**: hides the redundant single native tab and spans three balanced zones:

```text
  1:main  2:docs  +          README.md  notes.org  [ *scratch* ]  ◇ *Help*          ⊞ Tiled ▾   Home
```

- **Coexist mode**: automatically used when native `tab-bar-mode` is already active, when `tab-bar-format` holds custom widgets (such as `tab-bar-format-global`), when multiple native Emacs tabs are open, or whenever `childframe-wm-dock-style` is set to `'coexist`. Preserves all user `tab-bar-format` items on the left and aligns a compact container-to-content hierarchy on the right (`1:main ▾  ›  panes  │  ⊞ Tiled ▾  Home`), avoiding a second `+` next to Emacs's native tab-bar `+`.

Each role uses its own distinct visual grammar so workspaces, panes, and controls never look alike: active workspaces use a solid high-contrast theme-accent badge (`1:main`), focused panes are the only neutral elevated card with a bottom accent underline, and layout/home controls stay transparent with a crisp 1 px inner outline and icon (`⊞ Tiled ▾` / `◇ Floating ▾`).

All left clicks trigger cleanly on `mouse-1` release (eliminating child-frame focus bounce and tolerating slight `drag-mouse-1` pointer jitter), and right clicks open tailored native menus instead of Emacs's tab-bar menu:

| Zone | Visual | Left click | Middle click | Right-click menu |
| --- | --- | --- | --- | --- |
| **Workspaces (standalone)** | numbered solid accent badge (`1:main`) for active, muted text for inactive | switch (or exit home on active) | delete (migrates panes) | rename, new, delete, jump to any pane in workspace |
| **Workspace switcher (coexist)** | compact solid accent dropdown (`1:main ▾`) followed by `›` | open workspace menu (switch, new, rename, delete, restore pane) | cycle to next workspace | same as left |
| **`+` (standalone)** | muted `+` | prompt for name and create | — | same as left |
| **Panes** | neutral elevated card + accent underline for focused; crisp upright + subtle underline for open; dimmed italic (no underline) for minimized; `◇ ` for floated; `·N` for multi-tab | focus/restore (exits solo/home cleanly); minimize if already focused | close pane | new tab (file/buffer), close tab/others, split right/below, focus/minimize, float/tile, solo (or maximize for floated panes), swap master, move workspace, close |
| **Overflow `+N ▾`** | outlined dropdown when panes overflow | dropdown menu of all folded panes | — | same as left |
| **Layout** | transparent 1 px outlined split button `⊞ Tiled ▾` (accent outline for `◇ Floating ▾`) | label toggles `tiled ⇄ floating`; `▾` opens layout & arrange menu | balance ratios | toggle layout, arrange (`master`/`grid`/`columns`), balance, float/tile focused, undo, redo |
| **`Home`** | ghost text (accent outline strictly while parked at home) | park/restore active workspace panes | — | toggle home, open buffer/file in new pane |

While the top taskbar is enabled (`childframe-wm-dock-style` non-nil), the bottom mode-line layout indicator yields automatically so the layout label is never duplicated; setting `childframe-wm-dock-style` to `nil` reveals the clickable mode-line indicator. While panes are open, the parent frame's bottom mode line automatically tracks the focused pane's live `mode-line-format` (and restores the parent window's own mode line at `Home` or once the last pane closes), keeping the echo area clean.

To localize the top-bar labels (or replace them with icons):

```elisp
(setq childframe-wm-layout-labels '((tiled . "平铺") (floating . "浮动"))
      childframe-wm-home-label "主窗")
```

## 11. The prompt

Panes keep the parent frame's own minibuffer for ordinary echo messages
(`message`, ElDoc, `Wrote ...`), so idle prompts never linger behind panes.
When an interactive prompt (`M-x`, `C-x b`, `swiper`, `completing-read`) opens
from inside a pane — or when a taskbar prompt (`+`, workspace rename/delete,
open buffer/file) or `+N` tab overflow picker runs — a centred overlay frame
appears for the duration of the prompt and hides (`make-frame-invisible`) as
soon as it finishes or is cancelled with `C-g`. Repeated clicks while a
minibuffer prompt is already active refocus the current prompt instead of
re-entering the minibuffer.

```elisp
(setq childframe-wm-input-style 'popup)  ; `popup' (default) or `parent'
(setq childframe-wm-input-lines 10)      ; minimum candidate rows
```

Set `childframe-wm-input-style` to `parent` if you prefer using the parent
frame's bottom minibuffer (or another package such as `vertico-posframe` or
`ivy-posframe`).

### Special `display-buffer` popups (`childframe-wm-display-buffer-action`)

When a command inside a pane opens `*Help*`, `*Completions*`, `*grep*`,
`*compilation*`, or `*Warnings*`, Emacs's default `display-buffer` would either
display it on the parent frame behind the tiled mat or split a single-window
pane. `childframe-wm-mode` automatically routes matching buffers according to
`childframe-wm-display-buffer-action`:

```elisp
(setq childframe-wm-display-buffer-action 'floating) ; 'floating (default), 'tab, 'split, or nil
```

In `'floating` mode, popups appear centred above the layout without disturbing
tiled panes and are omitted from saved sessions; press `q` (`quit-window`
remapped to `childframe-wm-quit-popup-window`) to dismiss the popup and return
to the previous pane. Set `childframe-wm-display-buffer-action` to `nil` to
disable routing completely.

## 12. Sessions

While `childframe-wm-mode` is active and `childframe-wm-session-file` is non-nil,
the default controller saves automatically on Emacs exit (and removes any stale
session file if you exit with zero panes). Set `childframe-wm-session-file` to
`nil` to disable exit saving, or run `M-x childframe-wm-save-session` manually:

```elisp
(childframe-wm-restore-session)            ; the default file, the default controller
(childframe-wm-save-session)               ; write default controller now (interactive)
(childframe-wm-restore-session file other) ; a specific file and controller
```

What a session holds: the workspaces, the active one, the layout, the default
arrange preset, the tree lock state, the focused pane, per-workspace split
trees, and per pane its floating state, tabs (including saved `point` and
`window-start`), active tab, workspace, and rectangle. Legacy sessions with
`tile` or `tree` layouts upgrade seamlessly to `tiled`. Restoring closes the
panes that are open first, because a session is the arrangement the user left
rather than a second copy of it. Panes parked via `childframe-wm-home` are
saved as visible so restoring never leaves them permanently minimized.

A tab whose buffer came from an existing file comes back from that file; missing
files or dead non-file buffers are skipped cleanly and pruned from the tree.

The saved form is `:version 2`. Version 1 files carry no tree and no tabs, so a
layout restored from one is a statement of sizes only.

## 13. Configuration

| Variable | Default | Effect |
| --- | --- | --- |
| `childframe-wm-default-layout` | `tiled` | default layout for new controllers: `tiled` or `floating` |
| `childframe-wm-tile-style` | `master` | default preset for `tiled` layout and `childframe-wm-arrange`: `master`, `grid`, or `columns` |
| `childframe-wm-master-count` | 1 | panes in the master column |
| `childframe-wm-master-size` | 0.6 | width share of the master column |
| `childframe-wm-tile-gap` | 8 | visible pixels between two panes and at the frame edge (Customize retiles immediately) |
| `childframe-wm-pane-padding` | 10 | inner left and right fringe padding in pixels (independent of `window-margins`) |
| `childframe-wm-nudge-step` | 10 | pixels per arrow-key nudge |
| `childframe-wm-show-title-bar` | `t` | whether panes draw their `tab-line` title strip (set `nil` to hide) |
| `childframe-wm-dock-style` | `auto` | top taskbar mode: `auto`, `standalone`, `coexist`, or `nil` (disable taskbar) |
| `childframe-wm-layout-labels` | `((tiled . "Tiled") (floating . "Floating"))` | display labels shown in the taskbar and mode line |
| `childframe-wm-home-label` | `"Home"` | display label shown on the taskbar's home toggle button |
| `childframe-wm-input-style` | `popup` | prompt presentation from panes: `popup` (centred overlay) or `parent` |
| `childframe-wm-input-lines` | 10 | minimum candidate rows in the prompt |
| `childframe-wm-display-buffer-action` | `floating` | how `childframe-wm-mode` routes special buffers from a pane: `floating`, `tab`, `split`, or `nil` |
| `childframe-wm-display-buffer-regexp` | regexp matching `*Help*`, `*grep*`, etc. | buffer names handled by special `display-buffer` routing |
| `childframe-wm-session-file` | `~/.emacs.d/childframe-wm-session.el` | exit session file while `childframe-wm-mode` is active, or `nil` to disable auto-save |
| `childframe-wm-default-controller` | nil | the controller interactive commands use when no pane has the keyboard |
| `childframe-wm-command-map` | unbound by default | optional prefix map users may bind to any prefix key |
| `childframe-wm-mode-map` | — | keymap installed by `childframe-wm-mode` (chrome/tab-bar mouse handlers and home-return remap; no global keyboard shortcuts) |

`childframe-wm-show-title-bar` controls whether panes render their native `tab-line` title strip; setting it via Customize refreshes open panes immediately.

To bind the optional prefix map to a prefix of your choice (for example `C-c w`):

```elisp
(keymap-global-set "C-c w" childframe-wm-command-map)
```

## 14. Colours

Every surface — pane body, outline, title strip, tab chips, the desk between
panes, the taskbar and the prompt — reads one palette derived from the frame's
own theme, so a light theme and a dark theme both get surfaces that read.

| Role | What it is |
| --- | --- |
| `:ink` | body text, the theme's own foreground |
| `:surface` | a pane body |
| `:canvas` | the desk the panes sit on, darker than a pane |
| `:bar` | the title strip, between the two |
| `:line` | the one pixel outline |
| `:ink-muted` | a label that is not the current one, still at 4.5:1 on the strip |
| `:chips` | theme-tuned accent swatch list available for custom callers and fallback accents |
| `:accent` | the focus colour, the theme's link colour when it reads |

Contrast invariants are enforced by construction and checked by tests: body text
(`:ink`) on a pane (`:surface`) reaches at least WCAG AA (4.5:1), the outline
(`:line`) stays visually distinct (≥ 1.10:1) from `:surface`, and the focused
pane's `:accent` chip picks high-contrast black or white ink while unfocused
tabs stay calm neutral monochrome at ≥ 4.5:1.

```elisp
(let ((palette (childframe-wm-palette)))
  (plist-get palette :accent))  ; "#3548cf"
```

`childframe-wm-palette` reads the selected frame's theme; pass a frame to read
that one. A theme change repaints every pane, its title bar, borders, taskbar,
and desk automatically.

## 15. Drawing a page in a pane

A pane is a frame showing a buffer, so anything that draws into a buffer draws
inside the pane and needs no cooperation from the window manager. ETAF is the
example worth naming, because an application built with it renders a whole page
into one:

```elisp
(open the buffer in a pane as usual)
(etaf-mount that-buffer (lambda () (etaf-view ...)))
```

The pane never learns what kind of buffer it is showing, so title dragging,
tabs, splits, drops, workspaces and sessions behave the same over a rendered
page as over plain text.

## 16. Batch and tests

Everything except drawing runs without a display. A controller created with
`(childframe-wm-create :presenter 'null)` keeps records and geometry and never
touches a frame, which is how the test suite runs:

```elisp
(let* ((controller (childframe-wm-create :presenter 'null :workspaces '(main)))
       (one (childframe-wm-open controller :buffer (get-buffer "*scratch*") :title "one"))
       (two (childframe-wm-split controller one 'right)))
  (childframe-wm-arrange 'grid controller)
  (mapcar (lambda (pane) (cons (plist-get pane :title) (plist-get pane :rect)))
          (childframe-wm-windows controller)))
```

## 17. Limits and failures

| Situation | What happens |
| --- | --- |
| no graphical display, `frames` presenter | `childframe-wm-error "this display cannot show child frames"`; use `null` in batch |
| a command splits a pane's own frame | the pane is merged back to one window after that command |
| a pane's title row | drawn in the window's native `tab-line` chrome with font height pinned to the parent frame's default font, zero scroll overhead and zero buffer mutation |
| `C-x 1` | hides the other panes of the workspace; it does not close them |
| closing the last tab | closes the pane |
| restoring a session | replaces the panes that are open, it does not add to them |
| gap set to 0 | the panes meet; the one pixel outline still separates them |
| `M-x windmove-*` at the edge | `user-error "No pane to the right"` (and so on), rather than moving somewhere unrelated |
| unknown pane id | `childframe-wm-error` with `"unknown window"` and the id |

## 18. Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| `Wrong type argument: cfwm--window, nil` | a command was given a pane id from another controller | pass the controller and the id together |
| a pane shows the previous theme's colours | the theme was changed without the hooks running | `(puthash ... )` is not needed: enabling or disabling a theme repaints; otherwise reopen the pane |
| two title rows in one pane | a command split the child frame bypassing `[remap ...]` | the single-window merge guard runs automatically on `window-configuration-change-hook`; ensure a pane is open so runtime tracking is active |
| stale pane frame after manual reload | an old pane frame has no backing record in the current controller | panes without a backing record draw no title row and retire themselves automatically; external `delete-frame` calls prune records automatically on `delete-frame-functions` |
| the prompt appears in the parent frame | `childframe-wm-input-style` is set to `parent`, or an external package like `vertico-posframe` is active | set `childframe-wm-input-style` to `'popup` (takes effect immediately without reopening panes) |
| seams show text from behind | the mat frame was deleted (a reload resets it) | any retile recreates it; `M-x childframe-wm-set-tile-gap` forces one |
| `childframe-wm-set-tile-gap` refuses a value | gap must be a whole number of pixels | pass an integer |

## 19. Where the code lives

The package is organized as a four-layer acyclic dependency graph:

| Layer | File | Responsibility |
| --- | --- | --- |
| Layer 0 (Data & Math) | `lisp/childframe-wm-record.el` | structs (`tab`, `window`, `controller`), validation, pure queries, frame geometry primitives |
| Layer 0 (Data & Math) | `lisp/childframe-wm-tree.el` | pure binary split tree, arrange presets, balancing, index serialization |
| Layer 0 (Data & Math) | `lisp/childframe-wm-theme.el` | WCAG-checked theme palette derivation, hex blending, per-frame palette cache |
| Layer 1 (Domain Core) | `lisp/childframe-wm-present.el` | presenter inversion boundary (`frames` vs `null` recorder) and chrome hooks |
| Layer 1 (Domain Core) | `lisp/childframe-wm-core.el` | controller, workspace, window, tab, tiled/floating layout, and boundary resize engine |
| Layer 1 (Domain Core) | `lisp/childframe-wm-undo.el` | per-controller layout snapshot capture, undo, and redo restoration |
| Layer 1 (Domain Core) | `lisp/childframe-wm-session.el` | session serialization, file persistence, and legacy layout migration |
| Layer 1 (Domain Core) | `lisp/childframe-wm-commands.el` | interactive user commands, directional focus/swap, home parking, solo maximize, nudge |
| Layer 2 (UI & Chrome) | `lisp/childframe-wm-title.el` | native `tab-line` title/tab strip layout, focus styling, truncation, and hit-testing |
| Layer 2 (UI & Chrome) | `lisp/childframe-wm-minibuffer.el` | shared centred `minibuffer-only` popup frame lifecycle |
| Layer 2 (UI & Chrome) | `lisp/childframe-wm-drag.el` | pointer drag/drop splitting, tab transfer/detach, title-bar context menu, border/gutter resizing |
| Layer 2 (UI & Chrome) | `lisp/childframe-wm-surface.el` | native child-frame presenter, background mat, pane minor mode, lifecycle hooks |
| Layer 2 (UI & Chrome) | `lisp/childframe-wm-dock.el` | on-demand adaptive three-zone top-bar taskbar and native context menus |
| Layer 3 (Entry Facade) | `childframe-wm.el` | public API inventory, `lisp/` path setup, `display-buffer` routing, mode-line indicator, single global `childframe-wm-mode`, `childframe-wm-command-map` |

`docs/architecture.zh-CN.md` explains why the design is what it is, including the
measurements behind it.

## License

GPL-3.0-or-later.
