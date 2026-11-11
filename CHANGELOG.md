# Changelog

## Unreleased

### Added

- A controller with window records, a stacking order, focus history, workspaces
  and close policies.
- A `null` presenter for batch tests and a `frames` presenter that opens a real
  child frame per window.
- Title-bar layouts for macOS and Windows, derived from the window system and
  overridable with `childframe-wm-title-style`.
- Interactive commands on the `C-c w` prefix: open a file or a buffer, cycle,
  close, minimize and restore.
- Minimized windows keep their record and can be brought back with
  `childframe-wm-cycle` or `childframe-wm-restore-window`.
- Workspaces: `childframe-wm-switch-workspace` hides the windows of the others,
  and a window joins a workspace at open time.
- Geometry commands `childframe-wm-move`, `-resize`, `-maximize`, `-unmaximize`
  and `-toggle-maximize`; geometry the user drags is written back to the record.
- A dock in the tab bar (`childframe-wm-dock-mode`) with one clickable chip per
  window; the real tabs keep their space and the chips give way first.
- Sessions: `childframe-wm-save-session`, `-restore-session` and an automatic
  save of the default controller when Emacs exits.
- `:keys' and `:fit' window policies, plus `childframe-wm-fit'.
- The controller keeps the frame it floats over, so windows opened one after
  another stay siblings instead of nesting inside the previous child frame.
- `childframe-wm-status-line` echoes the focused window's mode line, because a
  child frame has none.
- Layouts: `floating` and `tile` per controller, with the `master`, `grid` and
  `columns` tile styles, `childframe-wm-master-count`, `-master-size`, `-tile-gap`
  and `childframe-wm-swap-master` (`C-c w l`, `C-c w x`).
- A focused window is raised above its siblings, so clicking a window that was
  behind another one brings it to the front.
- Taskbar buttons keep the order the windows were opened in, and a click runs
  through `menu-item`, the same mechanism the tab bar uses for its own buttons.
- Maximizing and tiling stay inside the parent frame's text area, so they never
  cover the tab bar.
- Dismiss policies: a number closes the window after that many seconds, `t`
  closes it when it loses the focus.
- Close policy `bury` now really buries the buffer.
- The title bar follows a resize and repaints its controls on focus changes, and
  reveals the control symbols when the pointer rests on them.
