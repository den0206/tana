# Changelog

## [Unreleased]

## [0.2.0] - 2026-10-27

### Added

- Inspect and clean up Cursor data in `~/.cursor`, with `~/Library/Application Support/Cursor` as an optional second folder.
- Option to scan every granted agent when tana opens, beside Scan All Agents and in the app menu. Off by default.

### Fixed

- When a conversation's transcript cannot move, its related files stay with it.
- A special file in place of a Codex lock file no longer stops the scan.
- Each agent has its own conversation list limit, so one agent with many conversations no longer hides the others.
- Messages now say when folder access could not be saved, and when an item is no longer in the restore record.

### Changed

- The restore record is kept within 1 MiB. The oldest cleanups are dropped first; their items stay in the Trash.
- Scans release memory after each item.

## [0.1.1] - 2026-10-18

### Fixed

- The agent page review no longer leaves Safe items out of the plan when there are many conversations.
- Moved items can be put back after their agent folder is removed and added again.
- A stale folder bookmark is renewed automatically instead of asking for the folder again.
- Rescanning one agent keeps the items ticked for the others.
- Scanning many conversations and reading a long conversation to the end use far less memory.

## [0.1.0] - 2026-10-17

### Changed

- Release signing and notarization use Xkeys-exported secrets and validate the App Store profile before building.

### Added

- Inspect Claude Code and Codex storage with bounded scans and conversation previews.
- Review cleanup targets, move eligible items to Trash, and restore recently moved items.
- English and Japanese interface.
- macOS checks and release packaging.
