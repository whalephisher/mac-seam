# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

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
