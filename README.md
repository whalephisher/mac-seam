# Mac Seam

<p align="center">
  <img src="Resources/app-icon.png" alt="Mac Seam icon" width="128" height="128">
</p>

[![CI](https://github.com/whalephisher/mac-seam/actions/workflows/ci.yml/badge.svg)](https://github.com/whalephisher/mac-seam/actions/workflows/ci.yml)

Menu bar utility for multi-monitor Macs. Fixes a few gaps macOS leaves open.

**Requirements:** macOS 13+, Accessibility permission. Offline, no dependencies, no network.

## Features

- **Dock locking** — keeps the native Dock on the display you pick
- **Virtual display boundaries** — lets the cursor cross between displays whose edges don't line up (cursor only; resolution and rendering stay unchanged)
- **Floating screenshot fix** — shows the floating screenshot thumbnail on the display where you took the capture (macOS often pins it to the primary display)

## Install

### Download

1. Download the app zip from the [v0.1.3 release](https://github.com/whalephisher/mac-seam/releases/tag/v0.1.3) (`Mac.Seam.app.zip`).
2. Unzip, move **Mac Seam.app** wherever you like (Applications is fine).
3. Open it. If Gatekeeper blocks it (expected without Apple notarization): right-click the app → **Open** → **Open**.
4. Grant Accessibility in **System Settings → Privacy & Security → Accessibility**.

### Build from source

Command Line Tools only (Xcode app not required):

```sh
git clone https://github.com/whalephisher/mac-seam.git
cd mac-seam

# once: stable self-signed signing identity
Scripts/make-dev-cert.sh

# quit any running copy, rebuild, launch
Scripts/run-app.sh
```

Or build only:

```sh
Scripts/build-app.sh
open "build/Mac Seam.app"
```

### Accessibility

Grant access in **System Settings → Privacy & Security → Accessibility**.

macOS ties that permission to the app's code signature. Without the dev certificate the build is ad-hoc signed, the signature changes every rebuild, and the permission silently stops applying (the list can still show Mac Seam as on). If that happens, remove Mac Seam from the list and add this build again.

## Usage

- Mac Seam lives in the menu bar. Click the icon, or launch the app again, to open Settings.
- **General:** toggle Dock locking and Floating Screenshot Fix; pick which display holds the Dock.
- **Boundaries:** enable virtual boundaries, then drag displays and edges in the arrangement editor. Displays that touch are linked. Click the label where two displays meet to switch **Aligned** vs **Proportional** mapping.
- **Span Neighbors** stretches the selected display's virtual edge to meet every neighbour it already touches. **Undo** (⌘Z) reverts the last edit. **Reset** / **Reset All** restore automatic defaults for one display or the whole layout.
- Hold **Control + Option** to temporarily bypass Dock locking and boundary warping.
- Settings are saved per set of connected displays (laptop-only vs desk don't overwrite each other).

## Development

Build details, self-tests, and how the engine works: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

See [CHANGELOG.md](CHANGELOG.md) for version history. Current version: **0.1.3**.

## License

[MIT](LICENSE) © whalephisher
