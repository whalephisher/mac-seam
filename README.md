# Mac Seam

A small menu bar utility for multi-monitor Macs. Three independent features:

- **Dock locking**: keeps the native Dock on the display you pick.
- **Virtual display boundaries**: lets the cursor cross between displays whose edges don't line up, by extending a display's boundary for cursor purposes only. Resolution and rendering are untouched.
- **Floating Screenshot Fix**: shows the floating screenshot thumbnail on the display where the capture was taken (macOS often pins it to the primary display).

Needs macOS 13+ and the Accessibility permission. Works offline, no dependencies, no network.

## Build and run

Only the Command Line Tools are needed (no Xcode).

```sh
# once: stable self-signed signing identity in its own keychain file
Scripts/make-dev-cert.sh      
# builds "build/Mac Seam.app"
Scripts/build-app.sh          
open "build/Mac Seam.app"
```

Grant access in System Settings > Privacy & Security > Accessibility.

macOS ties that permission to the app's code signature. Without the dev certificate the build is ad-hoc signed, the signature changes on every build, and the permission silently stops applying (the list still shows Mac Seam as on). If that happens, remove Mac Seam from the list and add it again.

## Checks

```sh
swift run MacSeamSelfTest engine   # pure geometry, no permissions
swift run MacSeamSelfTest live     # real event tap against a fake layout; needs Accessibility for your terminal, don't touch the mouse
swift run MacSeamSelfTest dock     # real displays: guard holds the Dock, a push moves it (moves your Dock and puts it back)
swift run MacSeamSelfTest boundaries  # real displays: needs a built-in display with a monitor above-right of it and a monitor to the left of that one. Uses the stretched layout in memory only, saved settings are not changed
```

## How it works

One session event tap (on its own thread) rewrites pointer positions near display edges and warps the cursor when it needs to move it.

- **Dock**: macOS moves the Dock when the pointer touches the Dock edge of another display. The tap keeps the pointer 3 pt away from that edge on every display except the locked one. Where another display touches the edge, the way through stays open. To bring the Dock to the chosen display, Mac Seam pushes the pointer against that display's Dock edge once, then puts the pointer back.
- **Boundaries**: each display gets a virtual rectangle. In the editor you can drag displays to rearrange them and drag edges to extend them, without touching the real macOS arrangement. Displays whose virtual rectangles touch are linked. A layout where displays overlap or some display touches nothing is not applied, so the cursor can't get stranded. Each link between two displays has its own mapping. **Aligned** keeps your position, so displays that really line up behave like one monitor, and where a boundary was stretched past the real display you arrive at the nearest real point. **Proportional** maps the whole edge of one side onto the whole edge of the other by fraction (centre to centre, corner to corner), so a laptop in front of a bigger monitor feels like a scaled copy of it. Several displays along one edge count as one span, so a laptop under two monitors spans both. By default, displays that touch along edges of clearly different lengths (more than 5%) are Proportional, and everything else is Aligned, including links that only exist because a boundary was stretched. Click the label where two displays meet in the editor to override it.
- **Editor controls**: **Span Neighbors** stretches the selected display’s virtual boundary to meet every neighbour it already touches. **Undo** (⌘Z) reverts the last layout edit, including link choices. **Reset** and **Reset All** clear the boundary, position and link choices for one display or for the whole layout, back to the automatic defaults.
- Hold Control and Option to bypass everything.
- **Screenshots**: when Floating Screenshot Fix is on, Mac Seam turns off macOS’s own floating thumbnail (and restores it when you turn the feature off), watches your screenshot save folder, reads `kMDItemScreenCaptureGlobalRect` to find which display was captured, and shows a non-activating preview there. Shortcuts and the save location stay under macOS’s control.

Settings are saved per set of connected displays, so a laptop-only setup and a desk setup don't overwrite each other.

## Licensing notes on prior art

No code from other projects is used. DockPin, DockAnchor and DockLock-yihui (MIT), MousePortal by ai-eks (Apache-2.0) and Teleport (open source) use the same general techniques. `darrenoakey/mac-dock-lock` is CC BY-NC 4.0, which is not suitable for reuse here.
