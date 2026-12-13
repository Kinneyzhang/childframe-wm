# Changelog

All notable changes to `childframe-wm` are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] - 2026-12-13

### Added

- **Layout redo (`childframe-wm-redo`)**: Paired per-controller redo stack with
  `childframe-wm-undo` (cleared on new mutations), bound to `U` in
  `childframe-wm-command-map` and exposed in the top-bar layout context menu.
- **Directional & explicit pane swapping**: Added `childframe-wm-swap`,
  `childframe-wm-swap-direction`, and `childframe-wm-swap-left` / `right` /
  `up` / `down` (works seamlessly in both unlocked presets and locked split
  trees, bound to `p` in `childframe-wm-command-map`).
- **Everyday workflow commands**: Added `childframe-wm-open-current-buffer`
  (zero-prompt open current buffer as new pane, `.`),
  `childframe-wm-tab-open-file` (open a file directly as a new tab in the
  focused pane, `e`), `childframe-wm-workspace-goto` (1-based workspace jump
  matching `1:main` numbering, `W`), and made `childframe-wm-save-session` an
  interactive command with optional arguments.
- **Pane title-bar right-click context menu**: Right-clicking any pane's
  `tab-line` title strip (or top-bar pane pill) now opens a native menu with
  tab actions (`Open File in New Tab...`, `Open Buffer in New Tab...`,
  `Close Tab`, `Close Other Tabs`), splits (`Split Right`, `Split Below`), and
  pane/workspace actions.

### Changed

- **Single global entry mode (`childframe-wm-mode`)**: Consolidated
  `childframe-wm-mode`, `childframe-wm-dock-mode`, and
  `childframe-wm-display-buffer-mode` into one global `childframe-wm-mode`.
  Disable the top bar via `childframe-wm-dock-style` `nil` and special-buffer
  routing via `childframe-wm-display-buffer-action` `nil`.
- **Calm focus hierarchy on pane title bars & borders**: Replaced per-filename
  rainbow hash tab chips with a crisp focus hierarchy: the focused pane's
  active tab uses the theme's solid `:accent` chip with inverted bold ink and a
  1 px accent border, while unfocused panes stay calm neutral monochrome with
  subtle `:line` borders.
- **Lean, clean Public API & customization surface**:
  - Replaced `childframe-wm-title-style` with boolean
    `childframe-wm-show-title-bar` (default `t`, refreshes open panes live via
    Customize `:set`).
  - Converted `childframe-wm-nudge-step` to a `defcustom` and added an
    immediate `:set` retile handler to `childframe-wm-tile-gap`.
  - Consolidated minibuffer `defcustom`s to `childframe-wm-input-style` and
    `childframe-wm-input-lines` (demoting width-share/min/max to internal
    constants).
  - Removed duplicate and obsolete commands/variables
    (`childframe-wm-layout-cycle`, `childframe-wm-set-tile-style`,
    `childframe-wm-tab-select-focused`, `childframe-wm-focus-main-frame`,
    `childframe-wm-status-line`) and internalized low-level helpers (`cfwm-*`,
    palette internals, and presenter/input internals) so every Public API
    symbol is cleanly `childframe-wm-*` (110 verified declarations).

### Fixed

- **Session auto-save lifecycle**: `kill-emacs-hook` is now registered only
  while `childframe-wm-mode` is enabled; setting `childframe-wm-session-file`
  to `nil` disables exit saving; exiting with zero panes deletes any stale
  session file instead of restoring outdated windows on the next launch.
- **Multi-frame `Home` state isolation**: Moved `Home` parking state from a
  single global variable into each `cfwm--controller` struct so multiple
  top-level Emacs frames (`C-x 5 2`) never overwrite each other's parked panes.

## [0.2.3] - 2026-12-12

### Fixed

- **On-demand top bar (no empty `tab-bar` row with zero panes)**: Enabling
  `childframe-wm-dock-mode` in user init no longer turns on `tab-bar-mode` or
  shows a blank grey `tab-bar` strip when zero panes exist. The dock mounts
  automatically before the first pane is placed, stays visible while panes are
  minimized or parked at `Home`, and unmounts cleanly once the last pane closes
  (turning `tab-bar-mode` back off only when the dock itself enabled it and no
  extra native tabs were created). Also hides the mode-line layout indicator
  when zero panes are open.

## [0.2.2] - 2026-12-08

### Changed

- **Distinct top-bar visual grammar & hierarchical coexist switcher**:
  Separated the three top-bar roles with mutually exclusive backgrounds and
  chrome: active workspaces render as solid high-contrast theme-accent badges
  with 1-based numbering (`1:main`), focused panes are the sole neutral
  elevated card with a bottom accent underline, and layout/home controls stay
  transparent with a 1 px inner outline and geometric icon (`⊞ Tiled ▾` /
  `◇ Floating ▾`). In coexist mode, workspaces collapse into a single clickable
  dropdown switcher arranged in container-to-content order
  (`1:main ▾ › panes │ ⊞ Tiled ▾ Home`), eliminating the duplicate `+` next to
  Emacs's native tab bar and giving panes more breathing room.
- **Unified live bottom mode line & clean echo area**: The parent frame's
  bottom mode line now directly proxies the focused pane's live
  `mode-line-format` (updating live as point, buffer state, or focus moves, and
  restoring the parent window's own mode line at `Home` or after the last pane
  closes). `childframe-wm-status-line` now defaults to `nil` so the echo area
  stays quiet without stacking a duplicate text status bar or writing to
  `*Messages*`; when explicitly opted in, it binds `message-log-max` to `nil`
  and omits redundant title prefixes.

### Fixed

- **Coexist re-entry preserving native tabs**: Re-enabling
  `childframe-wm-dock-mode` while transitioning from standalone 3-zone mode to
  coexist mode now restores the saved original `tab-bar-format` before
  appending `childframe-wm-dock-tabs`, preventing native tabs on the left from
  disappearing.

## [0.2.1] - 2026-12-07

### Added

- **Customizable top-bar labels & integration style**: Added
  `childframe-wm-home-label` (default `"Home"`) alongside
  `childframe-wm-layout-labels`, and `childframe-wm-dock-style` (`auto`,
  `standalone`, `coexist`) so users can force right-aligned coexistence
  independent of load order while `auto` automatically preserves custom
  `tab-bar-format` widgets (such as `tab-bar-format-global`) and evaluates all
  saved user items whenever yielding to multiple native tabs.

### Changed

- **Three-tier taskbar pane hierarchy**: Removed the `− ` prefix on minimized
  panes in favor of a clean typographic hierarchy: elevated card + accent
  underline for focused panes, crisp upright text + subtle muted underline for
  open panes, and dimmed italic text without underline for minimized panes
  (plain-text popup menus label them `<title> (minimized)`).

- **Standard English UI by default**: Standardized all top-bar labels
  (`Tiled`, `Floating`, `Home`), context menus, tooltips, minibuffer prompts,
  and status/error messages to concise English following Emacs package
  conventions, eliminating mixed-language prompts while keeping top-bar labels
  customizable.
- **Centred dock & overflow prompts**: Prompts opened from the top bar (`+`,
  workspace rename/delete, open buffer/file) and pane tab `+N` overflow now
  also open in the centred popup frame when `childframe-wm-input-style` is
  `popup`, keeping prompts directly in the user's line of sight.
- **No duplicate mode-line indicator**: Automatically hides the redundant
  mode-line layout label while `childframe-wm-dock-mode` already displays the
  `Tiled ▾` / `Floating ▾` split button in the top bar; reappears automatically
  when the dock is turned off.

### Fixed

- **Prevent `tab-bar-mode` leaking onto child frames**: Added a
  `tab-bar-mode-hook` guard and stripped `tab-bar-lines` on all
  `childframe-wm` child frames (`pane`, `mat`, `input`, `preview`) so enabling
  `tab-bar-mode` or switching `childframe-wm-dock-style` while panes are open
  never renders duplicate tab bars on child frames.
- **Minibuffer re-entry & timer error leak**: Guarded all dock and overflow
  prompt launchers against re-entering an already-active minibuffer (fixing
  `Error running timer ... Command attempted to use minibuffer while in
  minibuffer`), deduplicated rapid click timers, and handled `C-g` (`quit`) and
  `user-error` cleanly without printing timer errors.
- **External `delete-frame` pruning**: `cfwm-surface--prune` now receives the
  frame passed to `delete-frame-functions` and prunes externally deleted child
  frames (and stops tracking when the last pane is deleted externally) instead
  of missing them while `frame-live-p` is still `t`.
- **`childframe-wm-balance` on unlocked `master` preset**: Locks the balanced
  50/50 split tree so retiling no longer immediately overwrites it back to
  `childframe-wm-master-size`.
- **`childframe-wm-split` from `floating` layout**: Transitions to `tiled`
  before capturing the base split tree so the requested split side is honored.
- **Last-tab `kill-buffer` sync on visible GUI panes**: Schedules an immediate
  title/buffer adoption pass when the sole buffer of a visible pane is killed
  so its tab never stays pointing at a dead buffer.
- **Context menu & zero-pane polish**: Floated pane right-click menus now offer
  `Maximize Pane` / `Unmaximize Pane` instead of `Solo Pane`; right-click restore
  exits solo/home cleanly; workspace-menu cross-workspace restore switches
  workspaces before showing frames; layout-menu undo reports empty-stack
  messages; zero-pane `childframe-wm-nudge`, `childframe-wm-tab-new-buffer`,
  `childframe-wm-move-focused-to-workspace`, and `childframe-wm-split-focused`
  fail fast before prompting or installing transient maps.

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

[Unreleased]: https://github.com/Kinneyzhang/childframe-wm/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/Kinneyzhang/childframe-wm/compare/v0.2.3...v0.3.0
[0.2.3]: https://github.com/Kinneyzhang/childframe-wm/compare/v0.2.2...v0.2.3
[0.2.2]: https://github.com/Kinneyzhang/childframe-wm/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/Kinneyzhang/childframe-wm/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/Kinneyzhang/childframe-wm/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/Kinneyzhang/childframe-wm/releases/tag/v0.1.0
