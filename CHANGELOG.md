# Changelog

## [Unreleased]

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
