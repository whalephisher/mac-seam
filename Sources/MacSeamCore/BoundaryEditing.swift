import CoreGraphics

/// How far a display's virtual boundary extends past the real display on each side, in points. Never negative.
public struct Insets: Codable, Equatable, Sendable {
    public var left: Double
    public var top: Double
    public var right: Double
    public var bottom: Double

    public static let zero = Insets(left: 0, top: 0, right: 0, bottom: 0)

    public init(left: Double = 0, top: Double = 0, right: Double = 0, bottom: Double = 0) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var isZero: Bool { left == 0 && top == 0 && right == 0 && bottom == 0 }

    public func outset(_ frame: CGRect) -> CGRect {
        CGRect(
            x: frame.minX - left,
            y: frame.minY - top,
            width: frame.width + left + right,
            height: frame.height + top + bottom
        )
    }

    public subscript(edge: Edge) -> Double {
        get {
            switch edge {
            case .left: return left
            case .top: return top
            case .right: return right
            case .bottom: return bottom
            }
        }
        set {
            switch edge {
            case .left: left = newValue
            case .top: top = newValue
            case .right: right = newValue
            case .bottom: bottom = newValue
            }
        }
    }
}

/// A place where two displays touch in the virtual arrangement.
public struct Seam: Equatable, Sendable {
    public let a: Int
    public let b: Int
    /// Middle of the shared stretch of edge, in virtual coordinates.
    public let center: CGPoint
    /// True when the displays sit side by side (the shared edge is vertical).
    public let isVertical: Bool
}

/// Pure helpers behind the arrangement editor.
public enum BoundaryEditing {
    /// The mapping a link gets unless the user picks one, from where the two displays sit (real frames moved by
    /// their offsets, without boundary extensions).
    ///
    /// Displays that really touch along edges of clearly different lengths, like a laptop under a bigger monitor,
    /// are proportional: centre meets centre and corner meets corner, wherever the laptop sits in the
    /// arrangement. Equal edges stay aligned, which keeps any deliberate offset between two similar monitors.
    /// Links that only exist because a boundary was stretched stay aligned too, so the cursor arrives at the
    /// nearest point instead of jumping along the edge.
    public static func automaticMapping(_ a: CGRect, _ b: CGRect) -> LinkMapping {
        var lengths: (CGFloat, CGFloat)?
        if abs(a.maxX - b.minX) <= tolerance || abs(b.maxX - a.minX) <= tolerance,
           min(a.maxY, b.maxY) - max(a.minY, b.minY) > tolerance {
            lengths = (a.height, b.height)
        } else if abs(a.maxY - b.minY) <= tolerance || abs(b.maxY - a.minY) <= tolerance,
                  min(a.maxX, b.maxX) - max(a.minX, b.minX) > tolerance {
            lengths = (a.width, b.width)
        }
        guard let (la, lb) = lengths else { return .aligned }
        return abs(la - lb) > 0.05 * max(la, lb) ? .proportional : .aligned
    }

    /// Every pair of displays whose virtual rectangles share a stretch of edge.
    public static func seams(_ frames: [CGRect]) -> [Seam] {
        var result: [Seam] = []
        for i in frames.indices {
            for j in frames.indices where j > i {
                let f = frames[i], g = frames[j]
                for (fi, gj) in [(f, g), (g, f)] {
                    // fi is left of or above gj.
                    if abs(fi.maxX - gj.minX) <= tolerance {
                        let lo = max(fi.minY, gj.minY), hi = min(fi.maxY, gj.maxY)
                        if hi - lo > tolerance { result.append(Seam(a: i, b: j, center: CGPoint(x: fi.maxX, y: (lo + hi) / 2), isVertical: true)) }
                    }
                    if abs(fi.maxY - gj.minY) <= tolerance {
                        let lo = max(fi.minX, gj.minX), hi = min(fi.maxX, gj.maxX)
                        if hi - lo > tolerance { result.append(Seam(a: i, b: j, center: CGPoint(x: (lo + hi) / 2, y: fi.maxY), isVertical: false)) }
                    }
                }
            }
        }
        return result
    }

    private static let tolerance: CGFloat = 0.5

    /// Insets after the user drags `edge` of display `i` to the global coordinate `value`.
    ///
    /// `frames` are the displays where they sit in the virtual arrangement. The virtual boundary can only grow
    /// outward, stays within `bounds` (default: the bounding box of `frames`), snaps to edges of other displays
    /// (real or virtual) within `snap` points, and cannot cross into another display's virtual area.
    public static func dragged(
        edge: Edge,
        to value: CGFloat,
        display i: Int,
        frames: [CGRect],
        insets: [Insets],
        snap: CGFloat,
        bounds: CGRect? = nil
    ) -> Insets {
        let f = frames[i]
        let union = bounds ?? frames.dropFirst().reduce(frames[0]) { $0.union($1) }
        var result = insets[i]
        let current = insets[i].outset(f)

        var v = value
        // Outward only, inside the bounding box of the real displays.
        switch edge {
        case .left: v = min(max(v, union.minX), f.minX)
        case .top: v = min(max(v, union.minY), f.minY)
        case .right: v = max(min(v, union.maxX), f.maxX)
        case .bottom: v = max(min(v, union.maxY), f.maxY)
        }

        // Snap to other displays' edges on the same axis.
        var candidates: [CGFloat] = []
        for j in frames.indices where j != i {
            for r in [frames[j], insets[j].outset(frames[j])] {
                candidates.append(edge.isVertical ? r.minX : r.minY)
                candidates.append(edge.isVertical ? r.maxX : r.maxY)
            }
        }
        if let best = candidates.min(by: { abs($0 - v) < abs($1 - v) }), abs(best - v) <= snap {
            v = best
        }

        // Do not grow into another display's virtual area.
        let (alo, ahi) = edge.alongRange(current)
        for j in frames.indices where j != i {
            let other = insets[j].outset(frames[j])
            let (olo, ohi) = edge.alongRange(other)
            guard min(ahi, ohi) - max(alo, olo) > tolerance else { continue }
            switch edge {
            case .right where other.minX >= f.maxX - tolerance: v = min(v, other.minX)
            case .left where other.maxX <= f.minX + tolerance: v = max(v, other.maxX)
            case .bottom where other.minY >= f.maxY - tolerance: v = min(v, other.minY)
            case .top where other.maxY <= f.minY + tolerance: v = max(v, other.maxY)
            default: break
            }
        }

        switch edge {
        case .left: result.left = Double(f.minX - v)
        case .top: result.top = Double(f.minY - v)
        case .right: result.right = Double(v - f.maxX)
        case .bottom: result.bottom = Double(v - f.maxY)
        }
        return result
    }

    /// Where display `i` lands when the user drags it so its virtual area's origin is at `proposed`. Snaps edges
    /// flush against, or aligned with, other displays' virtual areas within `snap` points, like System Settings.
    /// Returns the new virtual-area origin.
    public static func moved(display i: Int, to proposed: CGPoint, virtualFrames: [CGRect], snap: CGFloat) -> CGPoint {
        var r = virtualFrames[i]
        r.origin = proposed
        var bestX: CGFloat?, bestY: CGFloat?
        for j in virtualFrames.indices where j != i {
            let o = virtualFrames[j]
            for d in [o.maxX - r.minX, o.minX - r.maxX, o.minX - r.minX, o.maxX - r.maxX] where abs(d) <= snap {
                if bestX == nil || abs(d) < abs(bestX!) { bestX = d }
            }
            for d in [o.maxY - r.minY, o.minY - r.maxY, o.minY - r.minY, o.maxY - r.maxY] where abs(d) <= snap {
                if bestY == nil || abs(d) < abs(bestY!) { bestY = d }
            }
        }
        return CGPoint(x: proposed.x + (bestX ?? 0), y: proposed.y + (bestY ?? 0))
    }

    public static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        return !i.isNull && i.width > tolerance && i.height > tolerance
    }

    public static func touch(_ a: CGRect, _ b: CGRect) -> Bool {
        let xOverlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let yOverlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        let sideBySide = (abs(a.maxX - b.minX) <= tolerance || abs(b.maxX - a.minX) <= tolerance) && yOverlap > tolerance
        let stacked = (abs(a.maxY - b.minY) <= tolerance || abs(b.maxY - a.minY) <= tolerance) && xOverlap > tolerance
        return sideBySide || stacked
    }

    /// A virtual arrangement is only usable when no two displays overlap and every display can be reached from
    /// every other one. Otherwise the cursor could get stuck on a display with no way out.
    public static func isValid(_ virtualFrames: [CGRect]) -> Bool {
        for a in virtualFrames.indices {
            for b in virtualFrames.indices where b > a {
                if overlaps(virtualFrames[a], virtualFrames[b]) { return false }
            }
        }
        guard !virtualFrames.isEmpty else { return true }
        var reached: Set<Int> = [0]
        var queue = [0]
        while let a = queue.popLast() {
            for b in virtualFrames.indices where !reached.contains(b) && touch(virtualFrames[a], virtualFrames[b]) {
                reached.insert(b)
                queue.append(b)
            }
        }
        return reached.count == virtualFrames.count
    }

    /// Extend display `i` along each side that touches other displays so it spans everything on that side, including
    /// displays lined up beside the touching one. For a MacBook under the left monitor of a two monitor row, this
    /// stretches the MacBook under both monitors.
    public static func spanNeighbors(display i: Int, frames: [CGRect], insets: [Insets]) -> Insets {
        let f = frames[i]
        var result = insets[i]

        for edge in Edge.allCases {
            let line = edge.cross(f)
            let (flo, fhi) = edge.alongRange(f)

            func facesLine(_ j: Int) -> Bool {
                abs(edge.opposite.cross(frames[j]) - line) <= tolerance
            }

            var included = Set(frames.indices.filter { j in
                guard j != i, facesLine(j) else { return false }
                let (lo, hi) = edge.alongRange(frames[j])
                return min(fhi, hi) - max(flo, lo) > tolerance
            })
            guard !included.isEmpty else { continue }

            var lo = flo, hi = fhi
            for j in included {
                let r = edge.alongRange(frames[j])
                lo = min(lo, r.lo)
                hi = max(hi, r.hi)
            }
            var grew = true
            while grew {
                grew = false
                for j in frames.indices where j != i && !included.contains(j) && facesLine(j) {
                    let r = edge.alongRange(frames[j])
                    if r.lo <= hi + tolerance, r.hi >= lo - tolerance {
                        included.insert(j)
                        lo = min(lo, r.lo)
                        hi = max(hi, r.hi)
                        grew = true
                    }
                }
            }

            if edge.isVertical {
                result.top = max(result.top, Double(flo - lo))
                result.bottom = max(result.bottom, Double(hi - fhi))
            } else {
                result.left = max(result.left, Double(flo - lo))
                result.right = max(result.right, Double(hi - fhi))
            }
        }
        return result
    }
}
