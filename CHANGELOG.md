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
- The title bar follows a resize and repaints its controls on focus changes, and
  reveals the control symbols when the pointer rests on them.
