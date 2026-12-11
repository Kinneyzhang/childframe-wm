# childframe-wm

English | [简体中文](README.zh-CN.md)

[![CI](https://github.com/Kinneyzhang/childframe-wm/actions/workflows/ci.yml/badge.svg)](https://github.com/Kinneyzhang/childframe-wm/actions/workflows/ci.yml)
[![Repository structure](https://github.com/Kinneyzhang/childframe-wm/actions/workflows/structure.yml/badge.svg)](https://github.com/Kinneyzhang/childframe-wm/actions/workflows/structure.yml)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/License-GPLv3%2B-blue.svg)](LICENSE)
[![Emacs 30.1+](https://img.shields.io/badge/Emacs-30.1%2B-7F5AB6.svg)](https://www.gnu.org/software/emacs/)

A child-frame window manager for Emacs with a unified tiled & floating layout
model, per-pane floating, per-pane tabs, workspaces, a three-zone top taskbar,
centred minibuffer popup, and transient `display-buffer` popups.

Each pane is a real child frame showing an ordinary Emacs buffer, so `isearch`,
completion, major modes, and your own key bindings continue to work natively. A
controller tracks window records, stacking order, focus history, workspaces, and
geometry; child frames are purely its presentation layer.

```text
  main   docs   +          Makefile   *scratch*   ◇ CHANGELOG.md          Tiled ▾   Home
  ┌───────────────────────────────┐  ┌───────────────────────────────────────────────────┐
  │  Makefile                     │  │  README.md   *scratch*                            │
  ├───────────────────────────────┤  ├───────────────────────────────────────────────────┤
  │  all: check                   │  │  ┌───────────────────────────────┐                │
  │  check: structure-check ...   │  │  │ ◇ CHANGELOG.md                │ ← floated pane │
  │                               │  │  ├───────────────────────────────┤                │
  │  ← tiled split tree (8px gap) │  │  │ ## [0.2.0] - 2026-12-07       │                │
  └───────────────────────────────┘  └──┴───────────────────────────────┴────────────────┘
```

## Features

- **Real buffers**: Every pane displays a live buffer with 10 px fringe padding unaffected by `window-margins`.
- **Two simple layouts, full power**: `tiled` (default — one unified binary split tree that starts cleanly from `master`/`grid`/`columns` presets and seamlessly honors manual splits, drops, and seam drags, with one-shot `childframe-wm-arrange` presets) and `floating` (free placement). Any individual pane can also float above the tiled grid (`childframe-wm-toggle-float`) and dock back on demand.
- **Native per-pane tabs**: Rendered in `tab-line` with zero scroll overhead, modified `*` badges, floating `◇` badges, full-path tooltips, independent per-tab `point`/`window-start` memory, `+N` overflow picker, drag-to-reorder, and drag-out to split.
- **Direct mouse manipulation**: Drag title bars to split/dock tiled panes or slide floating panes; drag borders, fringes, corners, or the 8 px gutter (including 4-way intersections) to resize; press `ESC` or `C-g` to cancel.
- **Productized 3-zone top bar & workspaces**: On-demand top bar (stays invisible with zero blank `tab-bar` row when no panes are open, mounts automatically on first pane open, and restores your prior `tab-bar` state when the last pane closes) with three distinct visual roles (`1:main` solid accent workspace badge on the left, neutral raised card + accent underline for the focused pane in the middle, transparent 1 px outlined `⊞ Tiled ▾` / `◇ Floating ▾` split button and ghost `Home` on the right; automatically coexists on the right as `1:main ▾ › panes │ ⊞ Tiled ▾ Home` when native Emacs `tab-bar-mode` or custom `tab-bar-format` widgets are present, controllable via `childframe-wm-dock-style`). Uses a three-tier hierarchy for panes (card + underline for focused, crisp upright + subtle underline for open, dimmed italic for minimized), fires clicks on `mouse-1` release, tracks the focused pane's live mode line on the parent frame's bottom bar, and provides native right-click menus. Top-bar labels (`childframe-wm-layout-labels`, `childframe-wm-home-label`) are customizable for any locale or icon set.
- **Transient popups & centred prompt**: Centred minibuffer overlay (`childframe-wm-input-style`) for prompts opened from both panes and taskbar/overflow controls (with built-in minibuffer re-entry protection), plus optional `childframe-wm-display-buffer-mode` to show `*Help*`, `*grep*`, `*compilation*`, and `*Completions*` without breaking tiled layouts.
- **Emacs-friendly key design**: No global keyboard prefix is bound by default; every action is an interactive command for you to bind as you prefer. Inside a pane, standard Emacs window/tab commands (`split-window-below`, `other-window`, `delete-window`, etc.) are automatically remapped via `[remap ...]`.
- **Sessions & undo**: Up to 20 undo steps across layouts/tabs, plus automatic session save/restore on exit.

## Requirements

- **Emacs 30.1** or newer (zero external Lisp or binary dependencies).
- Graphical display (macOS, Windows, Linux X11/PGTK) or Emacs 31 `tty-child-frames` for the `frames` presenter.
- Headless batch execution is supported everywhere via the `null` presenter.

## Installation

### Emacs 30+ built-in `package-vc-install`

```elisp
(package-vc-install "https://github.com/Kinneyzhang/childframe-wm")
```

### `use-package` with `:vc` (recommended)

`childframe-wm-mode` binds **no global keyboard shortcuts by default**. Bind individual commands to your own keys, or bind the optional `childframe-wm-command-map` to a prefix key of your choice:

```elisp
(use-package childframe-wm
  :vc (:url "https://github.com/Kinneyzhang/childframe-wm"
       :rev :newest)
  :bind
  ;; Option A: bind individual commands directly to your preferred keys
  (("s-o" . childframe-wm-open-file)
   ("s-b" . childframe-wm-open-buffer)
   ("s-n" . childframe-wm-cycle)
   ("s-l" . childframe-wm-toggle-layout)
   ("s-=" . childframe-wm-balance)
   ("s-u" . childframe-wm-undo))
  :config
  ;; Option B: optionally bind the ready-made prefix map to any prefix you choose
  ;; (keymap-global-set "C-c w" childframe-wm-command-map)
  (childframe-wm-mode 1)                 ; pane chrome mouse handling + layout indicator
  (childframe-wm-dock-mode 1)            ; taskbar in the tab bar
  (childframe-wm-display-buffer-mode 1)) ; optional: route *Help*/*grep* popups into panes
```

### `straight.el`

```elisp
(straight-use-package
 '(childframe-wm :type git :host github :repo "Kinneyzhang/childframe-wm"))
```

### Manual installation

```sh
git clone https://github.com/Kinneyzhang/childframe-wm.git ~/src/childframe-wm
```

```elisp
(add-to-list 'load-path "~/src/childframe-wm")
(require 'childframe-wm)
(childframe-wm-mode 1)
(childframe-wm-dock-mode 1)
```

Adding only the repository root to `load-path` is sufficient (the entry file automatically locates `lisp/`, including under native compilation `.eln`).

## Top Bar & Mouse Quick Reference

| Target | Left click / Drag | Middle click | Right click |
| --- | --- | --- | --- |
| **Workspace pill** (top-left) | Switch workspace (or exit home if active) | Delete workspace (migrates panes) | Rename, new, delete, jump to workspace panes |
| **`+` button** (top-left) | Create workspace via centred prompt | — | Same as left click |
| **Pane pill** (top-centre) | Focus/restore (toggle-minimize if already focused) | Close pane | Focus/minimize, float/dock, solo or maximize, swap master, move workspace, close |
| **Overflow `+N ▾`** (top-centre) | Open dropdown of folded panes | — | Same as left click |
| **Layout `Tiled ▾`** (top-right) | Label toggles `tiled ⇄ floating`; `▾` opens layout & preset menu | Balance split ratios | Toggle layout, arrange (`master`/`grid`/`columns`), balance, float/dock focused, undo |
| **`Home`** (top-right) | Park/restore active workspace panes | — | Toggle home, open buffer/file in new pane |
| **Pane title bar / tab chip** | Drag blank bar or solo chip to split/move; drag multi-tab chip to reorder/merge/split | Close tab | — |
| **Pane border / fringe / 8 px gutter** | Drag edge, corner, or 4-way seam to resize (`ESC`/`C-g` cancels) | — | — |

## Interactive Commands

Invoke via `M-x` or bind to your own keys:

| Category | Command | Description |
| --- | --- | --- |
| **Panes** | `childframe-wm-open-file` | Open a file in a new pane |
| | `childframe-wm-open-buffer` | Open a buffer in a new pane |
| | `childframe-wm-close-focused` | Close the focused pane |
| | `childframe-wm-minimize-focused` / `childframe-wm-restore-window` | Minimize or restore a pane |
| | `childframe-wm-toggle-maximize-focused` | Solo-maximize or restore the focused pane |
| | `childframe-wm-home` | Park panes to return to parent frame (toggle) |
| **Navigation** | `childframe-wm-cycle` | Cycle to the next visible pane |
| | `childframe-wm-focus-left` / `down` / `up` / `right` | Move focus directionally |
| **Layout** | `childframe-wm-split-below` / `childframe-wm-split-right` | Split the focused pane vertically or horizontally |
| | `childframe-wm-toggle-layout` | Toggle between `tiled` and `floating` |
| | `childframe-wm-toggle-float` | Float the focused pane above tiled panes, or dock it back |
| | `childframe-wm-arrange` / `childframe-wm-set-tile-style` | Rearrange tiled panes into `master`, `grid`, or `columns` |
| | `childframe-wm-balance` | Rebalance split-tree ratios to equal shares |
| | `childframe-wm-set-tile-gap` | Set the pixel gap between panes |
| | `childframe-wm-swap-master-focused` | Move focused pane to the `master` slot |
| | `childframe-wm-nudge` | Arrow-key move / Shift-arrow resize (repeatable) |
| **Tabs** | `childframe-wm-tab-new-buffer` / `childframe-wm-tab-new` | Add a tab from a buffer or duplicate current tab |
| | `childframe-wm-tab-close-focused` / `childframe-wm-tab-close-others-focused` | Close current or other tabs |
| | `childframe-wm-tab-next-focused` / `childframe-wm-tab-previous-focused` | Cycle tabs in the focused pane |
| | `childframe-wm-tab-goto` | Jump to the Nth tab |
| **Workspaces** | `childframe-wm-switch-workspace-interactively` | Switch workspace |
| | `childframe-wm-new-workspace` / `childframe-wm-rename-current-workspace` | Create or rename workspace |
| | `childframe-wm-delete-current-workspace` | Delete workspace and migrate its panes |
| | `childframe-wm-move-focused-to-workspace` | Move focused pane to another workspace |
| **History & Session** | `childframe-wm-undo` | Undo the last layout or tab change |
| | `childframe-wm-save-session` / `childframe-wm-restore-session` | Save or restore workspace/pane/tab session |

Inside any pane, Emacs's standard window and tab commands (`split-window-below`, `split-window-right`, `delete-window`, `delete-other-windows`, `other-window`, `other-frame`, `windmove-*`, `tab-new`, `tab-next`, `tab-previous`, `tab-close`, `tab-close-other`, and `quit-window` on popups) are automatically remapped to act on panes and tabs regardless of what keys you bind them to.

## Documentation

- [docs/manual.md](docs/manual.md) — Complete English manual (concepts, commands, customization, mouse gestures, sessions, batch usage, and troubleshooting).
- [docs/manual.zh-CN.md](docs/manual.zh-CN.md) — Complete Chinese manual.
- [docs/architecture.zh-CN.md](docs/architecture.zh-CN.md) — Architecture design and GUI measurements.
- [CHANGELOG.md](CHANGELOG.md) — Release history.
- The `Commentary` section in [childframe-wm.el](childframe-wm.el) is the authoritative Public API reference.

## Development, Contributing & Releases

### Local checks

```sh
make setup-hooks  # install repository pre-commit and commit-msg hooks
make check        # structure check (policy 12), zero-warning byte-compile, 97 ERT tests, API check
make compile      # byte-compile with warnings as errors
make test         # run ERT acceptance tests only (uses headless `null` presenter)
```

### Contributing guidelines

1. Keep commits in [Conventional Commits](https://www.conventionalcommits.org/) format (`type(scope): summary`, <= 72 chars) with a descriptive body and a `Validation:` line reporting checks run (validated by [scripts/check-commit-message.py](scripts/check-commit-message.py)).
2. Keep public API changes documented in [childframe-wm.el](childframe-wm.el)'s `Commentary` and covered by public-API ERT tests registered in [tests/acceptance.json](tests/acceptance.json).
3. Run `make check` before opening a pull request; GitHub Actions verifies both [CI](.github/workflows/ci.yml) and [Repository structure](.github/workflows/structure.yml).

### Release process

Releases follow [Semantic Versioning](https://semver.org/):

1. Update `;; Version:` in [childframe-wm.el](childframe-wm.el) and move entries under a dated version heading in [CHANGELOG.md](CHANGELOG.md).
2. Run `make check` and verify clean native/byte compilation.
3. Commit the version bump, push `main`, and push an annotated tag `vX.Y.Z` (matching `;; Version:`).
4. [Release workflow](.github/workflows/release.yml) automatically validates the version match, runs `make check`, builds the tarball and `SHA256SUMS.txt`, and publishes the GitHub Release.

## License

Licensed under the [GNU General Public License v3.0 or later](LICENSE) (`GPL-3.0-or-later`).
