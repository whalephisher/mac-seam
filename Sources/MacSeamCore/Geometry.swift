import CoreGraphics

// All coordinates are Quartz global display coordinates: origin at the top-left of the primary display, y grows
// downward. These are the same coordinates CGEvent locations and CGDisplayBounds use.

public enum Edge: String, Codable, CaseIterable, Sendable {
    case top, bottom, left, right

    public var opposite: Edge {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        case .left: return .right
        case .right: return .left
        }
    }

    /// A left/right edge is a vertical line, so positions along it are y values.
    public var isVertical: Bool { self == .left || self == .right }

    func along(_ p: CGPoint) -> CGFloat { isVertical ? p.y : p.x }

    func alongRange(_ r: CGRect) -> (lo: CGFloat, hi: CGFloat) {
        isVertical ? (r.minY, r.maxY) : (r.minX, r.maxX)
    }

    func cross(_ r: CGRect) -> CGFloat {
        switch self {
        case .left: return r.minX
        case .right: return r.maxX
        case .top: return r.minY
        case .bottom: return r.maxY
        }
    }
}

public struct DisplayGeometry: Equatable, Sendable {
    public var id: UInt32
    /// The real display bounds.
    public var frame: CGRect
    /// Where the display sits in the user's virtual arrangement, including any extended boundaries.
    public var virtualFrame: CGRect
    /// How far the display itself was moved in the virtual arrangement. `virtualFrame` contains
    /// `frame.offsetBy(virtualOffset)`.
    public var virtualOffset: CGVector

    public init(id: UInt32, frame: CGRect, virtualFrame: CGRect? = nil, virtualOffset: CGVector = .zero) {
        self.id = id
        self.frame = frame
        self.virtualFrame = virtualFrame ?? frame
        self.virtualOffset = virtualOffset
    }
}

public struct DockGuardConfig: Equatable, Sendable {
    public var displayIndex: Int
    public var edge: Edge

    public init(displayIndex: Int, edge: Edge) {
        self.displayIndex = displayIndex
        self.edge = edge
    }
}

/// How the cursor's position along an edge is carried across a link between two displays.
public enum LinkMapping: String, Codable, CaseIterable, Sendable {
    /// Keep the position (in the virtual arrangement) and slide to the nearest real point of the destination.
    /// Displays that really line up behave like one monitor. Where they don't overlap, you arrive at the
    /// nearest corner instead of jumping along the edge.
    case aligned
    /// The whole edge of one display maps onto the whole edge of the other, by fraction. A small display in
    /// front of a big one then feels like a scaled copy of it, wherever the two sit in the arrangement.
    case proportional
}

/// An unordered pair of display indices.
public struct LinkKey: Hashable, Sendable {
    public let a: Int
    public let b: Int
    public init(_ x: Int, _ y: Int) {
        a = min(x, y)
        b = max(x, y)
    }
}

public struct EngineConfig: Sendable {
    public var displays: [DisplayGeometry]
    /// When true the engine decides every display crossing using the virtual frames. When false it leaves crossings
    /// to macOS and only applies the Dock guard.
    public var ownCrossings: Bool
    /// Mapping per linked pair of displays. Pairs not listed are `.aligned`.
    public var links: [LinkKey: LinkMapping]
    /// Display the Dock is locked to, and which screen edge the Dock lives on. nil disables the guard.
    public var dock: DockGuardConfig?
    /// How far (points) the cursor is kept from the Dock edge on displays that must not receive the Dock.
    public var guardBand: CGFloat
    /// Length of edge at each end that is never guarded, so hot corners keep working.
    public var cornerZone: CGFloat

    public init(
        displays: [DisplayGeometry],
        ownCrossings: Bool = false,
        links: [LinkKey: LinkMapping] = [:],
        dock: DockGuardConfig? = nil,
        guardBand: CGFloat = 3,
        cornerZone: CGFloat = 6
    ) {
        self.displays = displays
        self.ownCrossings = ownCrossings
        self.links = links
        self.dock = dock
        self.guardBand = guardBand
        self.cornerZone = cornerZone
    }

    /// Nothing for the tap to do.
    public var isIdle: Bool { !ownCrossings && dock == nil }
}

public enum Placement: Equatable {
    /// Leave the event alone, macOS already did the right thing.
    case native
    /// Put the cursor here, on this display.
    case place(index: Int, point: CGPoint)
}

public struct PointerEngine {
    public let config: EngineConfig
    public var displays: [DisplayGeometry] { config.displays }

    /// macOS clamps the cursor a hair inside the far edges of a display, never exactly on them.
    static let farEdgeInset: CGFloat = 1.0 / 64.0
    static let adjacencyTolerance: CGFloat = 0.5

    public init(config: EngineConfig) {
        self.config = config
    }

    // MARK: Lookup

    public func displayIndex(containing p: CGPoint) -> Int? {
        displays.firstIndex { $0.frame.contains(p) }
    }

    public func nearestDisplayIndex(to p: CGPoint) -> Int? {
        displays.indices.min { distance(from: p, to: displays[$0].frame) < distance(from: p, to: displays[$1].frame) }
    }

    private func distance(from p: CGPoint, to r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    // MARK: Resolution

    /// Decide where the cursor ends up when it started on display `i` and the user's motion proposes `p`.
    public func resolve(from i: Int, proposed p: CGPoint) -> Placement {
        let f = displays[i].frame
        let ax = min(max(p.x, f.minX), f.maxX)
        let ay = min(max(p.y, f.minY), f.maxY)

        var exits: [(edge: Edge, overshoot: CGFloat, guarded: Bool)] = []
        let lL = limit(i, .left, along: ay), lR = limit(i, .right, along: ay)
        let lT = limit(i, .top, along: ax), lB = limit(i, .bottom, along: ax)
        if p.x < lL { exits.append((.left, lL - p.x, isGuarded(i, .left, along: ay))) }
        if p.x > lR { exits.append((.right, p.x - lR, isGuarded(i, .right, along: ay))) }
        if p.y < lT { exits.append((.top, lT - p.y, isGuarded(i, .top, along: ax))) }
        if p.y > lB { exits.append((.bottom, p.y - lB, isGuarded(i, .bottom, along: ax))) }

        if exits.isEmpty { return .native }

        if config.ownCrossings {
            for exit in exits.sorted(by: { $0.overshoot > $1.overshoot }) {
                if let placed = cross(from: i, edge: exit.edge, proposed: p, overshoot: exit.overshoot) {
                    return placed
                }
            }
            return .place(index: i, point: CGPoint(x: min(max(p.x, lL), lR), y: min(max(p.y, lT), lB)))
        }

        // macOS owns crossings. We only step in when every exit is a guarded Dock edge.
        guard exits.allSatisfy(\.guarded) else { return .native }
        return .place(index: i, point: CGPoint(x: min(max(p.x, lL), lR), y: min(max(p.y, lT), lB)))
    }

    private func cross(from i: Int, edge: Edge, proposed p: CGPoint, overshoot: CGFloat) -> Placement? {
        let f = displays[i].frame
        let (lo, hi) = edge.alongRange(f)
        let a = min(max(edge.along(p), lo), hi)
        guard let (j, destAlong) = neighbor(of: i, edge: edge, realAlong: a) else { return nil }

        let entry = edge.opposite
        var q = CGPoint.zero
        if entry.isVertical {
            q.y = destAlong
            q.x = limit(j, entry, along: destAlong) + (entry == .left ? overshoot : -overshoot)
        } else {
            q.x = destAlong
            q.y = limit(j, entry, along: destAlong) + (entry == .top ? overshoot : -overshoot)
        }
        let g = displays[j].frame
        let ax = min(max(q.x, g.minX), g.maxX), ay = min(max(q.y, g.minY), g.maxY)
        q.x = min(max(q.x, limit(j, .left, along: ay)), limit(j, .right, along: ay))
        q.y = min(max(q.y, limit(j, .top, along: ax)), limit(j, .bottom, along: ax))
        return .place(index: j, point: q)
    }

    // MARK: Dock guard

    /// Boundary the cursor may reach on `edge` of display `i`, pulled inward when that stretch of edge is guarded.
    func limit(_ i: Int, _ edge: Edge, along a: CGFloat) -> CGFloat {
        let f = displays[i].frame
        let band = isGuarded(i, edge, along: a) ? config.guardBand : 0
        switch edge {
        case .left: return f.minX + band
        case .top: return f.minY + band
        case .right: return f.maxX - max(band, Self.farEdgeInset)
        case .bottom: return f.maxY - max(band, Self.farEdgeInset)
        }
    }

    func isGuarded(_ i: Int, _ edge: Edge, along a: CGFloat) -> Bool {
        guard let dock = config.dock, dock.edge == edge, dock.displayIndex != i else { return false }
        let (lo, hi) = edge.alongRange(displays[i].frame)
        if a < lo + config.cornerZone || a > hi - config.cornerZone { return false }
        // When macOS owns crossings, a stretch shared with a neighbouring display is the pointer's route
        // through, so it is never guarded. When we own crossings we guard the whole edge and cross early.
        if !config.ownCrossings, neighbor(of: i, edge: edge, realAlong: a) != nil { return false }
        return true
    }

    // MARK: Neighbours

    /// The display on the other side of `edge` at real position `a`, and the real position to land at on it.
    ///
    /// Which display is decided in the virtual arrangement (each display at its real position plus its offset,
    /// extended by its insets). Where you land depends on the link's mapping, see `LinkMapping`.
    func neighbor(of i: Int, edge: Edge, realAlong a: CGFloat) -> (Int, CGFloat)? {
        let tol = Self.adjacencyTolerance
        guard config.ownCrossings else {
            let fi = displays[i].frame
            for j in displays.indices where j != i {
                let fj = displays[j].frame
                guard abs(edge.cross(fi) - edge.opposite.cross(fj)) <= tol else { continue }
                let (lo, hi) = edge.alongRange(fj)
                if a >= lo - tol, a <= hi + tol { return (j, a) }
            }
            return nil
        }

        let vi = displays[i].virtualFrame
        let (vloI, vhiI) = edge.alongRange(vi)
        let v = min(max(a + offset(i, edge), vloI), vhiI)
        var wide: (Int, CGFloat)?

        for j in displays.indices where j != i {
            let vj = displays[j].virtualFrame
            guard abs(edge.cross(vi) - edge.opposite.cross(vj)) <= tol else { continue }
            let (vloJ, vhiJ) = edge.alongRange(vj)
            guard min(vhiI, vhiJ) - max(vloI, vloJ) > tol else { continue }
            let (rloJ, rhiJ) = edge.alongRange(displays[j].frame)
            let covers = v >= vloJ - tol && v <= vhiJ + tol

            switch config.links[LinkKey(i, j)] ?? .aligned {
            case .aligned:
                if covers { return (j, min(max(v - offset(j, edge), rloJ), rhiJ)) }
            case .proportional:
                guard let landing = proportionalLanding(from: i, edge: edge, realAlong: a) else { continue }
                if covers { return landing }
                // The whole edge belongs to a proportional link, even the part not facing the other display.
                if wide == nil { wide = landing }
            }
        }
        return wide
    }

    /// Proportional links across one seam form a group: all displays on one side of the seam, taken together end
    /// to end, map onto all displays on the other side. A laptop under two monitors then spans both of them, and
    /// coming back down from either monitor returns to the same spot on the laptop.
    private func proportionalLanding(from i: Int, edge: Edge, realAlong a: CGFloat) -> (Int, CGFloat)? {
        let tol = Self.adjacencyTolerance
        let line = edge.cross(displays[i].virtualFrame)
        func onLine(_ k: Int, _ e: Edge) -> Bool { abs(e.cross(displays[k].virtualFrame) - line) <= tol }
        func linked(_ k: Int, _ j: Int) -> Bool {
            guard config.links[LinkKey(k, j)] == .proportional else { return false }
            let (lo1, hi1) = edge.alongRange(displays[k].virtualFrame)
            let (lo2, hi2) = edge.alongRange(displays[j].virtualFrame)
            return min(hi1, hi2) - max(lo1, lo2) > tol
        }

        var near = [i], far: [Int] = []
        var changed = true
        while changed {
            changed = false
            for j in displays.indices where !near.contains(j) && !far.contains(j) && onLine(j, edge.opposite) && near.contains(where: { linked($0, j) }) {
                far.append(j)
                changed = true
            }
            for k in displays.indices where !near.contains(k) && !far.contains(k) && onLine(k, edge) && far.contains(where: { linked(k, $0) }) {
                near.append(k)
                changed = true
            }
        }
        guard !far.isEmpty else { return nil }

        // Positions in the virtual arrangement without boundary extensions: where the user put each display.
        func base(_ k: Int) -> (lo: CGFloat, hi: CGFloat) {
            let (lo, hi) = edge.alongRange(displays[k].frame)
            return (lo + offset(k, edge), hi + offset(k, edge))
        }
        func span(_ group: [Int]) -> (lo: CGFloat, hi: CGFloat) {
            (group.map { base($0).lo }.min()!, group.map { base($0).hi }.max()!)
        }
        func distance(_ b: CGFloat, _ k: Int) -> CGFloat { max(base(k).lo - b, 0, b - base(k).hi) }

        let n = span(near), f = span(far)
        let t = n.hi > n.lo ? min(max((a + offset(i, edge) - n.lo) / (n.hi - n.lo), 0), 1) : 0
        let b = f.lo + t * (f.hi - f.lo)
        let j = far.min { distance(b, $0) < distance(b, $1) }!
        let (rlo, rhi) = edge.alongRange(displays[j].frame)
        return (j, min(max(b - offset(j, edge), rlo), rhi))
    }

    private func offset(_ i: Int, _ edge: Edge) -> CGFloat {
        edge.isVertical ? displays[i].virtualOffset.dy : displays[i].virtualOffset.dx
    }
}
