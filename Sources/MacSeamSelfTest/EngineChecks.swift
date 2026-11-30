import CoreGraphics
import MacSeamCore

nonisolated(unsafe) private var failures = 0
nonisolated(unsafe) private var checks = 0
nonisolated(unsafe) private var current = ""

private func check(_ ok: Bool, _ message: @autoclosure () -> String) {
    checks += 1
    if !ok { failures += 1; print("  FAIL [\(current)] \(message())") }
}

private func expectPlace(_ p: Placement, index: Int, x: CGFloat? = nil, y: CGFloat? = nil) {
    guard case let .place(i, pt) = p else { check(false, "expected placement, got \(p)"); return }
    check(i == index, "display \(i) != \(index)")
    if let x { check(abs(pt.x - x) < 0.5, "x \(pt.x) != \(x)") }
    if let y { check(abs(pt.y - y) < 0.5, "y \(pt.y) != \(y)") }
}

private func test(_ name: String, _ body: () -> Void) {
    current = name
    body()
}

// MARK: The author's real layout

//   LG (-1048,-1440 2560x1440)   Odyssey (1512,-1440 2560x1440)
//        MB (0,0 1512x982)
// The MacBook's right edge lines up with the Odyssey's left edge, but the Odyssey sits above it.
// Stretching the Odyssey down to the MacBook's bottom edge makes the two touch.

private let lg = DisplayGeometry(id: 1, frame: CGRect(x: -1048, y: -1440, width: 2560, height: 1440))
private let ody = CGRect(x: 1512, y: -1440, width: 2560, height: 1440)
private let mb = DisplayGeometry(id: 3, frame: CGRect(x: 0, y: 0, width: 1512, height: 982))

private func authorLayout(stretchOdyssey: Bool = true, links: [LinkKey: LinkMapping] = [:], dock: DockGuardConfig? = nil) -> PointerEngine {
    let o = DisplayGeometry(id: 2, frame: ody, virtualFrame: stretchOdyssey ? CGRect(x: 1512, y: -1440, width: 2560, height: 2422) : nil)
    return PointerEngine(config: EngineConfig(displays: [lg, o, mb], ownCrossings: true, links: links, dock: dock))
}

private func authorChecks() {
    // Indices: 0 LG, 1 Odyssey, 2 MacBook.
    test("author: LG and Odyssey stay perfectly aligned even though the Odyssey is stretched") {
        let e = authorLayout()
        for y in stride(from: -1400.0, through: -10.0, by: 130.0) {
            expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 1514, y: y)), index: 1, x: 1514, y: y)
            expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 1510, y: y)), index: 0, x: 1510, y: y)
        }
    }

    test("author: MacBook moves right onto the Odyssey's nearest point, never its menu bar") {
        let e = authorLayout()
        // The MacBook's top is level with the Odyssey's bottom, so every height arrives at the bottom corner.
        for y in [0.0, 100.0, 491.0, 981.0] {
            expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 1514, y: y)), index: 1, x: 1514, y: 0)
        }
    }

    test("author: MacBook and LG proportional, LG and Odyssey aligned, at the same time") {
        let e = authorLayout(links: [LinkKey(0, 2): .proportional])
        // MacBook top edge (x 0...1512) <-> LG bottom edge (x -1048...1512), by fraction.
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 0, y: -2)), index: 0, x: -1048, y: -2)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 756, y: -2)), index: 0, x: 232)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 1511, y: -2)), index: 0, x: -1048 + 1511.0 / 1512 * 2560)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 232, y: 2)), index: 2, x: 756, y: 2)
        // The LG's left part has nothing under it in macOS, but the link still reaches the MacBook.
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: -500, y: 2)), index: 2, x: 548.0 / 2560 * 1512)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: -1048, y: 2)), index: 2, x: 0)
        // Aligned LG <-> Odyssey stays exact.
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 1514, y: -700)), index: 1, x: 1514, y: -700)
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 1510, y: -300)), index: 0, x: 1510, y: -300)
    }

    test("proportional links round trip") {
        let e = authorLayout(links: [LinkKey(0, 2): .proportional])
        for x in stride(from: 10.0, through: 1500.0, by: 245.0) {
            guard case let .place(_, up) = e.resolve(from: 2, proposed: CGPoint(x: x, y: -1)), up.y < 0,
                  case let .place(i, down) = e.resolve(from: 0, proposed: CGPoint(x: up.x, y: 1)) else {
                check(false, "no round trip at x=\(x)"); continue
            }
            check(i == 2 && abs(down.x - x) < 0.5, "x \(x) came back as \(down.x)")
        }
    }

    test("author: unchanged macOS behavior elsewhere") {
        let e = authorLayout()
        // Up from the MacBook where it really sits under the LG.
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 500, y: -2)), index: 0, x: 500, y: -2)
        // Down from the LG back onto the MacBook.
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 500, y: 2)), index: 2, x: 500, y: 2)
        // The Odyssey's bottom edge has nothing below it, and the MacBook's left edge neither.
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 3000, y: 3)), index: 1, y: 0)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: -3, y: 500)), index: 2, x: 0)
    }

    test("author: without the stretch nothing changes from macOS") {
        let e = authorLayout(stretchOdyssey: false)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 1514, y: 500)), index: 2, x: 1512)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 1514, y: -700)), index: 1, y: -700)
    }

    test("author: Dock locked to the MacBook leaves the stretched seams working") {
        let e = authorLayout(dock: DockGuardConfig(displayIndex: 2, edge: .bottom))
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 1514, y: 500)), index: 1, x: 1514, y: 0)
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 3000, y: -3 + 1)), index: 1, y: -3)
    }
}

// MARK: Generic layouts

//   M1 (0,0 2560x1440)   M2 (2560,0 2560x1440)
//      MB (500,1440 1512x982)

private let m1 = DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 2560, height: 1440))
private let m2 = DisplayGeometry(id: 2, frame: CGRect(x: 2560, y: 0, width: 2560, height: 1440))
private let mbFrame = CGRect(x: 500, y: 1440, width: 1512, height: 982)
private let wideMB = CGRect(x: 0, y: 1440, width: 5120, height: 982)

private func layout(mbVirtual: CGRect?, dock: DockGuardConfig? = nil, own: Bool = true) -> PointerEngine {
    let m = DisplayGeometry(id: 3, frame: mbFrame, virtualFrame: mbVirtual)
    return PointerEngine(config: EngineConfig(displays: [m1, m2, m], ownCrossings: own, dock: dock))
}

func runEngineChecks() -> Bool {
    authorChecks()

    test("interior motion is native") {
        check(layout(mbVirtual: wideMB).resolve(from: 0, proposed: CGPoint(x: 1000, y: 700)) == .native, "should be native")
    }

    test("stretched boundary: slides to the nearest real point, exact where displays overlap") {
        let e = layout(mbVirtual: wideMB)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 100, y: 1443)), index: 2, x: 500, y: 1440 + 3)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 900, y: 1441)), index: 2, x: 900)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 2300, y: 1441)), index: 2, x: 2012)
    }

    test("stretched under a display with no real overlap: arrive at the nearest point") {
        let e = layout(mbVirtual: wideMB)
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 4560, y: 1441)), index: 2, x: 2012, y: 1441)
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 2561, y: 1441)), index: 2, x: 2012)
    }

    test("proportional link: whole edge to whole edge") {
        let m = DisplayGeometry(id: 3, frame: mbFrame, virtualFrame: wideMB)
        let e = PointerEngine(config: EngineConfig(displays: [m1, m2, m], ownCrossings: true, links: [LinkKey(1, 2): .proportional]))
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 2560 + 1280, y: 1441)), index: 2, x: 500 + 756, y: 1441)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 500 + 756, y: 1439)), index: 0, x: 1256)  // MacBook to M1 is still aligned
    }

    test("up from the MacBook goes where it really sits") {
        let e = layout(mbVirtual: wideMB)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 1000, y: 1439)), index: 0, x: 1000, y: 1439)
    }

    test("dead ends stay dead ends") {
        let e = layout(mbVirtual: wideMB)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: -5, y: 400)), index: 0, x: 0, y: 400)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 2020, y: 1800)), index: 2, y: 1800)
    }

    test("ordinary left/right crossing between monitors") {
        let e = layout(mbVirtual: wideMB)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 2562, y: 500)), index: 1, x: 2562, y: 500)
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 2558, y: 500)), index: 0, x: 2558, y: 500)
    }

    test("virtual == real reproduces native adjacency") {
        let e = layout(mbVirtual: nil)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 900, y: 1441)), index: 2, x: 900)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 100, y: 1441)), index: 0, x: 100)
    }

    test("boundaries off leaves crossings to macOS") {
        let e = layout(mbVirtual: nil, own: false)
        check(e.resolve(from: 0, proposed: CGPoint(x: 900, y: 1445)) == .native, "overlap should be native")
        check(e.resolve(from: 0, proposed: CGPoint(x: 100, y: 1445)) == .native, "wall should be native")
    }

    // Dock locked to M1 (index 0), at the bottom.
    let dock = DockGuardConfig(displayIndex: 0, edge: .bottom)

    test("dock: free bottom edge of other display is clamped") {
        let e = layout(mbVirtual: nil, dock: dock, own: false)
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 4000, y: 1441)), index: 1, x: 4000, y: 1440 - 3)
    }

    test("dock: MacBook bottom is clamped") {
        let e = layout(mbVirtual: nil, dock: dock, own: false)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 1000, y: 2425)), index: 2, y: 1440 + 982 - 3)
    }

    test("dock: shared edge stays open when macOS owns crossings") {
        let e = layout(mbVirtual: nil, dock: DockGuardConfig(displayIndex: 2, edge: .bottom), own: false)
        check(e.resolve(from: 0, proposed: CGPoint(x: 900, y: 1441)) == .native, "route down should be native")
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 100, y: 1441)), index: 0, y: 1440 - 3)
    }

    test("dock: corners are never guarded") {
        let e = layout(mbVirtual: nil, dock: dock, own: false)
        check(e.resolve(from: 1, proposed: CGPoint(x: 2560 + 2, y: 1441)) == .native, "corner should be native")
    }

    test("dock: seam crossing leaves from the guard band") {
        let e = layout(mbVirtual: wideMB, dock: dock)
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 4000, y: 1440 - 3 + 1)), index: 2, y: 1440 + 1)
    }

    test("dock: locked display is never guarded") {
        let e = layout(mbVirtual: nil, dock: dock, own: false)
        check(e.resolve(from: 0, proposed: CGPoint(x: 100, y: 1441)) == .native, "locked display should be native")
    }

    test("dock: left edge orientation") {
        let e = layout(mbVirtual: nil, dock: DockGuardConfig(displayIndex: 0, edge: .left), own: false)
        check(e.resolve(from: 1, proposed: CGPoint(x: 2559, y: 500)) == .native, "shared left edge is native")
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 499, y: 1900)), index: 2, x: 500 + 3)
    }

    let frames = [m1.frame, m2.frame, mbFrame]
    let zero = [Insets](repeating: .zero, count: 3)

    test("editing: span neighbours stretches the MacBook under both monitors") {
        let r = BoundaryEditing.spanNeighbors(display: 2, frames: frames, insets: zero)
        check(r == Insets(left: 500, top: 0, right: 5120 - 2012, bottom: 0), "got \(r)")
        let m = BoundaryEditing.spanNeighbors(display: 0, frames: frames, insets: zero)
        check(m.bottom == 0 && m.left == 0 && m.top == 0 && m.right == 0, "M1 got \(m)")
    }

    test("editing: drag only grows outward and snaps") {
        let r = BoundaryEditing.dragged(edge: .left, to: 520, display: 2, frames: frames, insets: zero, snap: 8)
        check(r.left == 0, "dragging inward should be a no-op, got \(r.left)")
        let s = BoundaryEditing.dragged(edge: .left, to: 6, display: 2, frames: frames, insets: zero, snap: 8)
        check(s.left == 500, "should snap to x=0, got \(s.left)")
        let t = BoundaryEditing.dragged(edge: .right, to: 9999, display: 2, frames: frames, insets: zero, snap: 8)
        check(t.right == 5120 - 2012, "should stop at the bounding box, got \(t.right)")
    }

    test("editing: drag cannot enter another display's virtual area") {
        let r = BoundaryEditing.dragged(edge: .right, to: 3000, display: 0, frames: frames, insets: zero, snap: 8)
        check(r.right == 0, "M1 cannot grow into M2, got \(r.right)")
    }

    test("editing: stretching the Odyssey down snaps to the MacBook's bottom edge") {
        let f = [lg.frame, ody, mb.frame]
        let r = BoundaryEditing.dragged(edge: .bottom, to: 975, display: 1, frames: f, insets: [.zero, .zero, .zero], snap: 10, bounds: CGRect(x: -2000, y: -2000, width: 7000, height: 4000))
        check(r.bottom == 982, "got \(r.bottom)")
    }

    test("moved display: follows its virtual position") {
        // The MacBook is moved so it sits under M2 instead (virtually), unchanged size.
        let m = DisplayGeometry(id: 3, frame: mbFrame, virtualFrame: CGRect(x: 3000, y: 1440, width: 1512, height: 982),
                                virtualOffset: CGVector(dx: 2500, dy: 0))
        let e = PointerEngine(config: EngineConfig(displays: [m1, m2, m], ownCrossings: true))
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 3756, y: 1441)), index: 2, x: 500 + 756)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 900, y: 1441)), index: 0)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 600, y: 1439)), index: 1, x: 3100)
    }

    test("seams: the editor finds where displays touch") {
        let seams = BoundaryEditing.seams([lg.frame, CGRect(x: 1512, y: -1440, width: 2560, height: 2422), mb.frame])
        check(seams.count == 3, "expected 3 seams, got \(seams.count)")
        let lgMB = seams.first { $0.a == 0 && $0.b == 2 }
        check(lgMB?.isVertical == false && lgMB.map { abs($0.center.x - 756) < 0.5 && $0.center.y == 0 } == true, "LG/MacBook seam \(String(describing: lgMB))")
        let odMB = seams.first { $0.a == 1 && $0.b == 2 }
        check(odMB?.isVertical == true && odMB.map { abs($0.center.y - 491) < 0.5 } == true, "Odyssey/MacBook seam \(String(describing: odMB))")
    }

    test("automatic mapping: proportional only where it helps") {
        let auto = BoundaryEditing.automaticMapping
        check(auto(lg.frame, mb.frame) == .proportional, "14-inch MacBook under the LG")
        check(auto(lg.frame, ody) == .aligned, "two equal monitors side by side")
        check(auto(mb.frame, ody) == .aligned, "corner contact only (link exists through a stretched boundary)")
        let mb16 = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        check(auto(CGRect(x: -832, y: -1440, width: 2560, height: 1440), mb16) == .proportional, "16-inch MacBook under the LG")
        check(auto(CGRect(x: 0, y: 0, width: 2560, height: 1440), CGRect(x: 2560, y: 200, width: 2560, height: 1440)) == .aligned, "equal monitors with a deliberate offset")
        check(auto(CGRect(x: 0, y: 0, width: 2560, height: 1440), CGRect(x: 2560, y: 0, width: 1920, height: 1080)) == .proportional, "different-size monitors side by side")
        check(auto(CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 500, y: 500, width: 100, height: 100)) == .aligned, "not touching")
    }

    test("16-inch MacBook under the LG: centre to centre, corner to corner") {
        let lg16 = DisplayGeometry(id: 1, frame: CGRect(x: -832, y: -1440, width: 2560, height: 1440))
        let m16 = DisplayGeometry(id: 2, frame: CGRect(x: 0, y: 0, width: 1728, height: 1117))
        let e = PointerEngine(config: EngineConfig(displays: [lg16, m16], ownCrossings: true, links: [LinkKey(0, 1): .proportional]))
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 864, y: -1)), index: 0, x: 448)
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 0, y: -1)), index: 0, x: -832)
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 1728, y: -1)), index: 0, x: 1728)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 448, y: 1)), index: 1, x: 864)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: -832, y: 1)), index: 1, x: 0)
    }

    test("laptop centred under two monitors spans both of them") {
        let a = DisplayGeometry(id: 1, frame: CGRect(x: 0, y: 0, width: 2560, height: 1440))
        let b = DisplayGeometry(id: 2, frame: CGRect(x: 2560, y: 0, width: 2560, height: 1440))
        let l = DisplayGeometry(id: 3, frame: CGRect(x: 1804, y: 1440, width: 1512, height: 982))
        let e = PointerEngine(config: EngineConfig(displays: [a, b, l], ownCrossings: true,
                                                   links: [LinkKey(0, 2): .proportional, LinkKey(1, 2): .proportional]))
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 1804 + 378, y: 1439)), index: 0, x: 1280)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 1804 + 1134, y: 1439)), index: 1, x: 3840)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 1280, y: 1441)), index: 2, x: 1804 + 378)
        expectPlace(e.resolve(from: 1, proposed: CGPoint(x: 3840, y: 1441)), index: 2, x: 1804 + 1134)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 10, y: 1441)), index: 2, x: 1804 + 10.0 / 5120 * 1512)
        // The monitors still cross to each other exactly.
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 2562, y: 700)), index: 1, x: 2562, y: 700)
    }

    test("14-inch layout with automatic links behaves as before") {
        let auto: [LinkKey: LinkMapping] = [LinkKey(0, 2): BoundaryEditing.automaticMapping(lg.frame, mb.frame),
                                            LinkKey(0, 1): BoundaryEditing.automaticMapping(lg.frame, ody)]
        let e = authorLayout(links: auto.filter { $0.value != .aligned })
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 756, y: -2)), index: 0, x: 232)
        expectPlace(e.resolve(from: 0, proposed: CGPoint(x: 1514, y: -700)), index: 1, y: -700)
        expectPlace(e.resolve(from: 2, proposed: CGPoint(x: 1514, y: 300)), index: 1, y: 0)
    }

    test("layout validity") {
        check(BoundaryEditing.isValid(frames), "generic layout is valid")
        check(BoundaryEditing.isValid([lg.frame, CGRect(x: 1512, y: -1440, width: 2560, height: 2422), mb.frame]), "author layout is valid")
        check(!BoundaryEditing.isValid([m1.frame, m2.frame, mbFrame.offsetBy(dx: 0, dy: 50)]), "floating MacBook is invalid")
        check(!BoundaryEditing.isValid([m1.frame, m2.frame, mbFrame.offsetBy(dx: 0, dy: -50)]), "overlap is invalid")
        check(!BoundaryEditing.isValid([m1.frame, CGRect(x: 2560, y: 1440, width: 100, height: 100)]), "corner only is invalid")
    }

    test("move snapping") {
        let v = [m1.frame, m2.frame, mbFrame]
        let p = BoundaryEditing.moved(display: 2, to: CGPoint(x: 2566, y: 1447), virtualFrames: v, snap: 10)
        check(p == CGPoint(x: 2560, y: 1440), "should snap under M2's left edge, got \(p)")
    }

    print("engine checks: \(checks - failures)/\(checks) passed")
    return failures == 0
}
