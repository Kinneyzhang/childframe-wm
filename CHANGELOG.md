# Changelog

All notable changes to `childframe-wm` are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.0] - 2026-12-07

### Added

- **Per-pane floating**: `childframe-wm-toggle-float`,
  `childframe-wm-set-floating`, and `:floating` option on `childframe-wm-open`
  to float individual panes above the tiled grid with `◇` title/dock badges,
  accented floating borders, independent resize/drag, session persistence, and
  drag-to-dock back into tiling.
- **One-shot arrange presets**: `childframe-wm-arrange` (`master`, `grid`,
  `columns`) builds clean binary split trees directly inside `tiled` layout;
  `childframe-wm-swap-master` now works inside custom locked trees as well.
- **Productized 3-zone top bar**: Standalone 3-zone mode (`workspaces` left,
  optically centred `panes` with clickable `+N ▾` overflow menu middle,
  `平铺 ▾` split button + `主窗` right) when the dock owns `tab-bar-mode`,
  automatic right-aligned coexist mode when user `tab-bar-mode` is active, and
  native right-click context menus across workspaces, panes, layout, and home.

### Changed

- **Unified 2-state layout model**: Merged `tile` and `tree` into a single
  `tiled` layout backed by one binary split tree alongside `floating`, removing
  the duplicate tile-shape geometry engine. Legacy saved sessions with `tile` or
  `tree` upgrade seamlessly to `tiled` on restore.
- **Taskbar interaction & aesthetics**: Replaced mismatched Unicode dots and
  hard box outlines with flat theme-derived pills, moved all dock left clicks to
  `mouse-1` release with `drag-mouse-1` jitter resilience, made clicking an
  already-focused pane toggle-minimize it, and fixed `主窗` highlighting and
  `solo`/`home` synchronization.
- **Four-layer acyclic architecture**: Split the monolithic `childframe-wm.el`
  into strict acyclic layers (`record`/`tree`/`theme` -> `present`/`core`/`undo`/
  `session`/`commands` -> `title`/`minibuffer`/`drag`/`surface`/`dock` -> thin
  root facade), eliminating all 93 backward declarations into `childframe-wm.el`,
  removing dead code and duplicate caches/helpers, and deferring surface hooks
  to active pane lifecycle.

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

[Unreleased]: https://github.com/Kinneyzhang/childframe-wm/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/Kinneyzhang/childframe-wm/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/Kinneyzhang/childframe-wm/releases/tag/v0.1.0
