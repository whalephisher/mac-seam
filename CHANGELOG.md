# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.3] - 2026-12-09

### Fixed

- Screenshot thumbnail drag into Chrome, Electron apps, and Finder delivers a readable temp file instead of a broken Application Support path
- Thumbnail dismisses after drag interaction; linger timer is only for idle reaction time
- Hover pause resumes the remaining linger time instead of restarting the full timer

## [0.1.2] - 2026-12-03

### Changed

- Floating screenshot thumbnail matched to measured native macOS chrome (200×116 envelope, 4pt white border, 12pt corner insets)
- Context menu order and items aligned with native Screenshot UI (Mail/Preview/Photos, Markup/Close; Share removed)
- App drag-drop discards the pending file instead of lingering and saving; new captures replace the previous card

### Fixed

- Thumbnail dismiss timer no longer restarts while the pointer is still over the card after the context menu closes

## [0.1.1] - 2026-12-02

### Fixed

- Floating screenshot Share menu actually presents the system share picker
- Floating screenshot thumbnail sits in the true bottom-right corner (was lifted by Dock height via `visibleFrame`)

## [0.1.0] - 2026-12-02

### Added

- Dock locking: keep the native Dock on a chosen display
- Virtual display boundaries: extend cursor-only edges so displays that don't line up still connect
- Floating screenshot fix: show the screenshot thumbnail on the display where the capture was taken
- Menu bar app with General and Boundaries settings
- Arrangement editor (drag displays/edges, Aligned vs Proportional link mapping, Span Neighbors, Undo, Reset)
- Per-display-set settings so laptop-only and desk layouts stay separate
- Dev signing helper and build/run scripts (Command Line Tools only, no Xcode required)
- Self-test tool for engine, live tap, dock, and boundary checks
- GitHub Actions CI (`swift build` + engine self-test) on `main` pushes and PRs
- MIT license, user README, and contributor development guide
