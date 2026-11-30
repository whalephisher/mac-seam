import CoreGraphics
import Foundation
import MacSeamCore

// Real-hardware boundary test. Finds the display that sits above and to the right of the built-in display, with
// its left edge lined up with the built-in display's right edge (the Odyssey in the author's setup), stretches
// it down to the built-in display's bottom edge, and checks that
//   1. the display beside it (the LG) still lines up with it exactly, and
//   2. the built-in display can move right onto it.
// Needs Accessibility for the terminal and a hands-off mouse.

func runRealBoundaryChecks() -> Bool {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    CGGetActiveDisplayList(16, &ids, &count)
    let list = Array(ids.prefix(Int(count)))
    let frames = list.map { CGDisplayBounds($0) }
    guard let mb = list.firstIndex(where: { CGDisplayIsBuiltin($0) != 0 }),
          let od = frames.indices.first(where: { abs(frames[$0].minX - frames[mb].maxX) < 1 && frames[$0].maxY <= frames[mb].minY + 1 }),
          let lg = frames.indices.first(where: { $0 != od && $0 != mb && abs(frames[$0].maxX - frames[od].minX) < 1 }),
          let hid = HIDPointer() else {
        print("needs: built-in display with a monitor above-right whose left edge lines up with the built-in's right edge, and a monitor to that monitor's left")
        return false
    }
    let mbF = frames[mb], odF = frames[od], lgF = frames[lg]
    var odVirtual = odF
    odVirtual.size.height = mbF.maxY - odF.minY
    print("built-in \(mbF)\nright monitor \(odF) stretched to \(odVirtual)\nleft monitor \(lgF)")

    // As saved in the author's layout: the built-in display is also stretched left under the whole LG.
    let mbVirtual = CGRect(x: lgF.minX, y: mbF.minY, width: mbF.maxX - lgF.minX, height: mbF.height)
    let geometries = frames.indices.map { i in
        DisplayGeometry(id: UInt32(i), frame: frames[i], virtualFrame: i == od ? odVirtual : i == mb ? mbVirtual : nil)
    }
    guard BoundaryEditing.isValid(geometries.map(\.virtualFrame)) else { print("layout not valid"); return false }

    let tap = PointerTap()
    guard tap.start() else { print("cannot create event tap"); return false }
    defer { tap.stop() }
    // Links as the app picks them when the user hasn't chosen: this should make built-in and LG proportional.
    var links: [LinkKey: LinkMapping] = [:]
    for i in frames.indices {
        for j in frames.indices where j > i && BoundaryEditing.automaticMapping(frames[i], frames[j]) == .proportional {
            links[LinkKey(i, j)] = .proportional
        }
    }
    print("automatic proportional links: \(links.keys.map { "\($0.a)-\($0.b)" })")
    let live = TapConfig(engine: EngineConfig(displays: geometries, ownCrossings: true, links: links))
    tap.setConfig(live)

    let saved = CGEvent(source: nil)!.location
    defer { CGWarpMouseCursorPosition(saved) }

    func cursor() -> CGPoint { CGEvent(source: nil)!.location }
    // Reposition with the tap off, so the test cursor jump is not read as user motion, then let it re-sync.
    func place(_ p: CGPoint) {
        tap.setConfig(nil)
        CGWarpMouseCursorPosition(p); usleep(150_000); hid.move(dx: 0, dy: 0); usleep(40_000)
        tap.setConfig(live)
        hid.move(dx: 0, dy: 0); usleep(60_000)
    }
    func push(_ dx: Int32, _ dy: Int32, _ n: Int) { for _ in 0..<n { hid.move(dx: dx, dy: dy); usleep(8_000) }; usleep(80_000) }

    var ok = true
    func expect(_ cond: Bool, _ what: String) { ok = ok && cond; print("  \(cond ? "ok  " : "FAIL") \(what)") }

    print("LG and the right monitor stay aligned (same height on both sides):")
    for t in [0.1, 0.35, 0.6, 0.9] {
        let y = odF.minY + odF.height * t
        place(CGPoint(x: lgF.maxX - 30, y: y))
        push(4, 0, 15)
        let c = cursor()
        expect(odF.contains(c) && abs(c.y - y) < 3, "LG → right monitor at y=\(Int(y)) landed at y=\(Int(c.y))")
        push(-4, 0, 25)
        let b = cursor()
        expect(lgF.contains(b) && abs(b.y - y) < 3, "right monitor → LG came back at y=\(Int(b.y))")
    }

    print("Built-in display moves right onto the right monitor, arriving at its nearest point (never the menu bar):")
    for t in [0.02, 0.5, 0.9] {
        let y = mbF.minY + mbF.height * t
        place(CGPoint(x: mbF.maxX - 30, y: y))
        push(4, 0, 15)
        let c = cursor()
        expect(odF.contains(c) && c.y > odF.maxY - 4, "built-in y=\(Int(y)) → right monitor bottom corner (got \(Int(c.x)),\(Int(c.y)))")
    }

    print("Built-in display and the LG, proportional:")
    for t in [0.01, 0.25, 0.5, 0.75, 0.99] {
        let x = mbF.minX + mbF.width * t
        let expectedX = lgF.minX + lgF.width * t
        place(CGPoint(x: x, y: mbF.minY + 25))
        push(0, -3, 20)
        var c = cursor()
        expect(lgF.contains(c) && abs(c.x - expectedX) < 4, "built-in x=\(Int(x)) up → LG x≈\(Int(expectedX)) (got \(Int(c.x)))")
        push(0, 3, 20)
        c = cursor()
        expect(mbF.contains(c) && abs(c.x - x) < 6, "and back down → built-in x≈\(Int(x)) (got \(Int(c.x)))")
    }
    print("LG's far left, which has nothing below it in macOS, still reaches the built-in:")
    place(CGPoint(x: lgF.minX + 100, y: lgF.maxY - 25))
    push(0, 3, 20)
    let c = cursor()
    expect(mbF.contains(c) && c.x < 150, "LG left edge down → built-in left (x=\(Int(c.x)))")
    return ok
}
