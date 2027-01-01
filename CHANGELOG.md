# Changelog

## 1.3.3 — 2027-01-01

### Changed

- Make launcher searches faster for names with repeated word prefixes, reuse
  decoded launch history, and skip result updates while the launcher is hidden.
- Limit repeated Accessibility timeouts from an unresponsive application during
  a window scan so its other windows do not each add another delay.
- Keep application paths, selected settings panes, and localized launch errors
  out of diagnostic logs.

### Fixed

- Find Safari in the launcher and search System Settings panes in the preferred
  language while retaining their English search names.
- Learn launcher choices only after successful launches. Preserve the latest
  successful choice when launches finish out of order, respect history resets,
  and discard unused history counts.
- Preserve resize anchors when applications constrain window sizes. Record
  accepted and partially applied frames so undo remains accurate after a failed
  move or resize. Manual window changes start a new group of repeated steps.
- Use the display containing most of a window for placement, resize limits, and
  numbered guides before accounting for the menu bar and Dock.
- Finish animations with very large repeat counts and preserve the fixed
  corner when those resizes stop at display edges.
- Honor counted focus changes when no eligible window is focused. Exclude
  minimized windows that share a visible window's bounds from selection.
- Clear numbered guides when a displayed window closes, the active Space
  changes, or the display layout changes. Remove closed windows from history
  and clear saved display positions after display changes.
- Focus a search result directly without first returning to the original
  window. Discard repeat counts when starting a two-key command.
- Prevent duplicate commands when an older custom shortcut overlaps a new
  default. Preserve both assignments, prioritize fixed keys in command mode,
  and prioritize custom global shortcuts over defaults.
- Stop starting further tmux commands after a lookup has been cancelled.
- Preserve previous release files, website output, and web fonts when a new
  build fails. Validate release sources and binary inspections before tagging.
- Resume the website demo from its paused position, generate social previews
  with Python 3.9, and tolerate temporary IndexNow timeouts and disconnects.

## 1.3.2 — 2026-11-12

### Changed

- Separate global shortcut preferences and the fixed command guide into
  Shortcuts and Commands tabs. Group commands by task and explain modifiers
  and multi-key sequences.
- Check release binaries for build-machine library paths before notarization.

### Fixed

- Preserve undo, redo, and saved display positions while windows are hidden,
  minimized, or moved to another Space.
- Keep the selected launcher result selected when a background catalog refresh
  changes result order.
- Cancel unfinished command sequences and their repeat counts on unbound input.

## [1.3.1](https://github.com/rath/Vimdow/releases/tag/v1.3.1) — 2026-10-11

### Added

- Open Vimdow at login from Settings → General → Startup. The setting follows
  macOS Login Items and is not affected by Restore Defaults.

### Changed

- Reduce dimming work during focus changes by sharing one window-list snapshot
  and batching Accessibility attribute reads. Skip redundant sheet placement
  without postponing the pending window-order correction, and discard stale
  work after rapid switches, display changes, or toggling dimming.

### Fixed

- Command–W now closes the Settings window.

## [1.3.0](https://github.com/rath/Vimdow/releases/tag/v1.3.0) — 2026-10-09

### Added

- A launcher for applications and System Settings panes: type a name, pick a
  row with Up/Down or Control–N/P, and press Return. It indexes /Applications,
  the system application folders, ~/Applications, Finder, and every pane System
  Settings exposes. It ships without a shortcut; record one such as Option–Command–Space
  under Settings → Shortcuts after turning off Spotlight's Show Finder search
  window shortcut.
- The launcher remembers which item you chose for a query and ranks it first the
  next time. General's Restore Defaults clears this history.
- Dim other windows: Control–Option–D covers every window except the focused
  one with a translucent black layer on every display, like HazeOver. Set the
  intensity (10–90 %) under Settings → General → Dimming; the state and the
  intensity persist, and General's Restore Defaults turns it off. Vimdow's own
  panels, the menu bar, and the Dock stay bright, and full-screen Spaces are
  never dimmed.

### Changed

- Updated the four-language website, README, and manual testing checklist for
  the launcher and dimming. The website's cheat sheet now shows
  Control–Option–[ and Control–Option–] for marked-window cycling.

## [1.2.0](https://github.com/rath/Vimdow/releases/tag/v1.2.0) — 2026-10-05

### Added

- Optional tmux pane numbers after a marked switch into a supported terminal.
  Enable it under Settings → General → Terminal integration; it is off by default.
  Requires tmux focus reporting and the default socket; ambiguous or unavailable
  connections are skipped without sending keys. Disabling it cancels pending work.

### Changed

- Cycle marked windows backward with Control–Option–[ and forward with
  Control–Option–], wrapping at both ends of registration order. Each shortcut
  can be changed or cleared independently in Settings.
- Migrate the former Control–Option–Tab default to Control–Option–] once,
  preserving custom shortcuts and cleared bindings.

## [1.1.0](https://github.com/rath/Vimdow/releases/tag/v1.1.0) — 2026-10-03

### Added

- Mark or unmark the focused window with M in command mode. Control–Option–Tab
  cycles only marked windows, in registration order, without moving the pointer.
  The switching shortcut is configurable in Settings.
- Session marks survive minimizing, hiding, and moving windows to another Space.
  Only currently visible windows participate, and closed windows are pruned.
- Brief Marked/Unmarked notices and destination feedback: two 0.18-second pulses
  on a marked switch. Reduce Motion uses one gentle outline fade without tint.
- Homebrew installation through `brew install rath/tap/vimdow`.

### Changed

- Numbered selection now uses 160 × 160-point translucent black badges with large
  white numbers at window centers. Overlapping badges spread into a readable grid.
- Numbered selection cancels after three seconds without keyboard input and
  releases modal shortcuts. Input restarts the timeout while selection is active;
  selecting a window or leaving the mode cancels the timer.
- Updated the four-language website, README demo, and manual testing checklist
  for marked switching, numbered selection, and Homebrew installation.

## [1.0.1](https://github.com/rath/Vimdow/releases/tag/v1.0.1) — 2026-09-29

### Fixed

- Moving and resizing Chrome windows no longer stalls or competes with macOS
  window animations when enhanced Accessibility mode is enabled.

## [1.0.0](https://github.com/rath/Vimdow/releases/tag/v1.0.0) — 2026-09-27

### Added

- First signed and notarized universal binary release of the Swift 6 rewrite.
- Vim-style movement, resizing, counts, snaps, tiling, and per-window undo/redo.
- Numbered window selection, application-name search, and display movement with
  remembered frames.
- Settings for movement and resize steps, animation, display behavior, and
  customizable global shortcuts.
