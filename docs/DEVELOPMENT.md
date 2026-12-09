# Development

Mac Seam is a Swift Package that builds a menu bar `.app` with shell scripts. Only the Command Line Tools are required (no Xcode app).

## Layout

| Path | Role |
|------|------|
| `Sources/MacSeam/` | AppKit/SwiftUI app: menu bar, settings, dock control, screenshot fix |
| `Sources/MacSeamCore/` | Pure geometry + CGEvent tap (no AppKit); usable from tests |
| `Sources/MacSeamSelfTest/` | Executable checks (`engine`, `live`, `dock`, `boundaries`) |
| `Scripts/` | Dev cert, build `.app`, quit/rebuild/launch |
| `Package.swift` | SPM package (macOS 13+, Swift tools 6.0) |

Bundle id: `com.whalephisher.MacSeam`. Marketing version is set in `Scripts/build-app.sh` (`CFBundleShortVersionString`). Keep that in sync with [CHANGELOG.md](../CHANGELOG.md) and git tags (`v0.1.0`, …).

## Build and run

```sh
# once
Scripts/make-dev-cert.sh

# quit running copy, release build, launch with Settings
Scripts/run-app.sh

# build only → build/Mac Seam.app
Scripts/build-app.sh
```

Signing:

- Default: self-signed **Mac Seam Dev** identity from `Scripts/make-dev-cert.sh` (keychain under `~/Library/Application Support/MacSeam-dev/`)
- Override: `SIGN_IDENTITY="My Cert" Scripts/build-app.sh`
- Fallback: ad-hoc (`codesign -`). Accessibility will reset on every rebuild

`run-app.sh` passes `--args --settings` so Settings opens on launch (LSUIElement apps have no Dock icon).

## Self-tests

XCTest would need a full Xcode install, so checks are a plain executable:

```sh
# pure geometry, no permissions
swift run MacSeamSelfTest engine

# real event tap vs fake layout; Accessibility for your terminal; don't move the mouse
swift run MacSeamSelfTest live

# real displays; moves Dock then restores it
swift run MacSeamSelfTest dock

# real displays; needs a specific multi-monitor layout (see tool output); in-memory only
swift run MacSeamSelfTest boundaries
```

Run `engine` before committing geometry or tap changes. Use `live` / `dock` / `boundaries` when touching those paths on a real machine.

## How it works

One session event tap (own thread) rewrites pointer positions near display edges and warps the cursor when needed.

### Dock

macOS moves the Dock when the pointer touches the Dock edge of another display. The tap keeps the pointer 3 pt away from that edge on every display except the locked one. Where another display touches the edge, the path through stays open. To bring the Dock to the chosen display, Mac Seam pushes the pointer against that display's Dock edge once, then restores the pointer.

### Boundaries

Each display gets a virtual rectangle. In the editor you can drag displays to rearrange them and drag edges to extend them, without changing the real macOS arrangement. Displays whose virtual rectangles touch are linked. Overlapping layouts or layouts with an isolated display are rejected so the cursor can't get stranded.

Each link has its own mapping:

- **Aligned** — keep position; lined-up displays behave like one monitor; stretched regions map to the nearest real point
- **Proportional** — map whole edge to whole edge by fraction (centre↔centre, corner↔corner)

Several displays along one edge count as one span. By default, edges whose lengths differ by more than 5% are Proportional; everything else is Aligned (including links that exist only because a boundary was stretched). Click the meeting label in the editor to override.

**Span Neighbors**, **Undo** (⌘Z), **Reset**, and **Reset All** operate on virtual layout and link choices only.

Hold **Control + Option** to bypass Dock locking and boundary warping.

### Floating screenshot fix

When enabled, Mac Seam turns off macOS's own floating thumbnail (and restores it when the feature is turned off), watches the screenshot save folder, reads `kMDItemScreenCaptureGlobalRect` to find which display was captured, and shows a non-activating preview there. Shortcuts and save location stay under macOS control.

Visual size, border, insets, menu order, and keep/discard rules track measured native Screenshot UI (see local lock-in notes under `.local/screenshot-native-reference/` when present). Click/Markup still opens via Workspace (typically Preview) rather than private Screenshot Markup UI.

## Git workflow

Keep `main` releasable. Do not commit feature or docs work straight onto `main`.

1. Branch from an up-to-date `main`:
   ```sh
   git checkout main && git pull
   git checkout -b docs/short-description   # or feature/…, fix/…
   ```
2. Commit on the branch. Push and open a PR into `main`.
3. Merge the PR, then delete the branch.
4. Tag releases on `main` only (`v0.1.0`, …).

`develop` exists from earlier work. Prefer short-lived feature branches into `main` unless you explicitly want an integration branch again.

CI (`.github/workflows/ci.yml`) runs on pushes and PRs to `main`: `swift build` and `swift run MacSeamSelfTest engine`. Live, dock, and boundary checks stay local.

## Versioning

- Semver, starting at **0.1.0**
- Document changes under `[Unreleased]` in `CHANGELOG.md`, then move them into a version section when tagging
- Tag releases as `vMAJOR.MINOR.PATCH` and bump `CFBundleShortVersionString` in `Scripts/build-app.sh` to match

## License

MIT. See [LICENSE](../LICENSE).
