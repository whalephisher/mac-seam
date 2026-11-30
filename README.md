# Mac Seam

A small menu bar utility for multi-monitor Macs. Two independent features:

- **Dock locking**: keeps the native Dock on the display you pick.
- **Virtual display boundaries**: lets the cursor cross between displays whose edges don't line up, by extending a display's boundary for cursor purposes only. Resolution and rendering are untouched.

Needs macOS 13+ and the Accessibility permission. Works offline, no dependencies, no network.

## Build and run

Only the Command Line Tools are needed (no Xcode).

```sh
Scripts/make-dev-cert.sh      # once: stable self-signed signing identity in its own keychain file
Scripts/build-app.sh          # builds "build/Mac Seam.app"
open "build/Mac Seam.app"
```

Grant access in System Settings > Privacy & Security > Accessibility.

macOS ties that permission to the app's code signature. Without the dev certificate the build is ad-hoc signed, the signature changes on every build, and the permission silently stops applying (the list still shows Mac Seam as on). If that happens, remove Mac Seam from the list and add it again.

## Checks

```sh
swift run MacSeamSelfTest engine   # pure geometry, no permissions
swift run MacSeamSelfTest live     # real event tap against a fake layout; needs Accessibility for your terminal, don't touch the mouse
swift run MacSeamSelfTest dock     # real displays: guard holds the Dock, a push moves it (moves your Dock and puts it back)
swift run MacSeamSelfTest boundaries  # real displays: stretches the built-in display and crosses the seams
```

## How it works

One session event tap (on its own thread) rewrites pointer positions near display edges and warps the cursor when it needs to move it.

- **Dock**: macOS moves the Dock when the pointer touches the Dock edge of another display. The tap keeps the pointer 3 pt away from that edge on every display except the locked one. Where another display touches the edge, the way through stays open. To bring the Dock to the chosen display, Mac Seam pushes the pointer against that display's Dock edge once, then puts the pointer back.
- **Boundaries**: each display gets a virtual rectangle. In the editor you can drag displays to rearrange them and drag edges to extend them, without touching the real macOS arrangement. Displays whose virtual rectangles touch are linked. A layout where displays overlap or some display touches nothing is not applied, so the cursor can't get stranded. Crossing an edge keeps your exact position wherever the two displays really overlap, so aligned monitors behave like one. Where a boundary was stretched past the real display, the cursor slides to the nearest real point. If two displays have no real overlap at all (a laptop linked to a monitor above and beside it), the shared edge is spread linearly across the destination. That last case is one way: the return trip goes to whichever display really sits there.
- Hold Control and Option to bypass everything. Pause from the menu bar for 15 minutes, an hour, or until resumed.

Settings are saved per set of connected displays, so a laptop-only setup and a desk setup don't overwrite each other.

## Licensing notes on prior art

No code from other projects is used. DockPin, DockAnchor and DockLock-yihui (MIT), MousePortal by ai-eks (Apache-2.0) and Teleport (open source) use the same general techniques. `darrenoakey/mac-dock-lock` is CC BY-NC 4.0, which is not suitable for reuse here.
