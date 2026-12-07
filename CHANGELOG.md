# Changelog

All notable changes to `childframe-wm` are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-07

### Added

- **Controller & presenters**: Core controller managing window records, stacking
  order, focus history, workspaces, layouts, undo snapshots, and close/dismiss
  policies, with `frames` (real child frames) and `null` (headless batch/test)
  presenters.
- **Three layouts**: Automatic `tile` (`master`, `grid`, `columns`), manual
  binary split `tree` with orthogonal-axis balancing, and free `floating`
  placement, plus `childframe-wm-balance`, `childframe-wm-set-tile-style`,
  `childframe-wm-set-tile-gap`, `childframe-wm-swap-master-focused`, and
  customizable `childframe-wm-layout-labels`.
- **Native per-pane tabs**: `tab-line`-based tab strips with zero scroll
  overhead, modified `*` badges, full-path tooltips, independent per-tab
  `point`/`window-start` memory, `+N` overflow picker, middle-click close,
  reordering, cross-pane merging, and drag-out splitting.
- **Direct mouse gestures**: Drag title bars to move or split panes; drag edges,
  fringes, corners, or the 8 px mat gutter (including 4-way intersections) to
  resize seams; press `ESC` or `C-g` to cancel and revert.
- **Workspaces & taskbar**: Create, switch, rename, and delete workspaces
  (`childframe-wm-delete-workspace`), move panes across workspaces, and manage
  everything from the tab-bar taskbar (`childframe-wm-dock-mode`) ordered as
  `[active panes] │ [⌂ workspaces +] │ [layout]`.
- **Centred prompt & `display-buffer` popups**: Centred minibuffer overlay
  (`childframe-wm-input-style`) and `childframe-wm-display-buffer-mode` to route
  `*Help*`, `*grep*`, `*compilation*`, and `*Completions*` into transient
  floating popups (or tabs/splits) without disrupting tiled layouts.
- **Sessions & undo**: `:version 2` session save/restore (workspaces, layout,
  tile style, focus, trees, weights, per-tab cursor state) with dead-buffer
  pruning, plus 20-step undo history.
- **Theme-derived palette**: Adaptive light/dark palette enforcing WCAG AA
  contrast (`>= 4.5:1`) on text and all tab chips (active, unfocused, and idle).
- **Packaging & GitHub workflows**: `.eln`-safe automatic `lisp/` loading,
  autoloaded global minor modes, zero-hardcoded-keybindings `childframe-wm-mode`
  with optional unbound `childframe-wm-command-map`, 84 ERT acceptance tests,
  GitHub Actions CI/Release workflows, and YAML issue templates.

### Changed

- Removed the hardcoded `C-c w` prefix binding from `childframe-wm-mode-map` to
  comply with Emacs Key Binding Conventions; all operations are provided as
  interactive commands (`childframe-wm-*`) with `childframe-wm-command-map`
  available as an optional unbound prefix map.
- Moved single-window merging from per-keystroke `post-command-hook` to
  `window-configuration-change-hook`, and isolated solo maximize and home state
  per workspace.

### Fixed

- Rebind shared split buffers to the surviving pane on close instead of retiring
  live frames; clean up dead tabs and panes automatically via `kill-buffer-hook`.
- Preserve existing `tab-bar-format-align-right` when toggling
  `childframe-wm-dock-mode`, and ignore middle-clicks on non-pane dock items.
- Fix directional focus alignment, forward same-pane tab moves, dead-buffer
  session restore pruning, and `tree-drop` undo from `tile` layout.

[Unreleased]: https://github.com/Kinneyzhang/childframe-wm/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/Kinneyzhang/childframe-wm/releases/tag/v0.1.0
