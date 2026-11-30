import MacSeamCore
import SwiftUI

/// The virtual arrangement being edited, in the same order as `AppModel.displays`.
struct LayoutDraft: Equatable {
    var insets: [Insets]
    var offsets: [CGVector]
    /// Offset of the display being moved when the drag started.
    var moveStart: CGVector?
    /// Distance from the pointer to the edge being dragged when the drag started, so the edge doesn't jump.
    var grab: CGFloat?
}

/// Maps between global display coordinates and the editor canvas. The bounds come from the saved arrangement,
/// so the picture doesn't rescale under the cursor while dragging.
private struct CanvasLayout {
    let bounds: CGRect
    let scale: CGFloat
    let origin: CGPoint

    init(bounds b: CGRect, size: CGSize) {
        bounds = b
        scale = b.width > 0 && b.height > 0 ? min(size.width / b.width, size.height / b.height) : 1
        origin = CGPoint(x: (size.width - b.width * scale) / 2, y: (size.height - b.height * scale) / 2)
    }

    func rect(_ r: CGRect) -> CGRect {
        CGRect(
            x: origin.x + (r.minX - bounds.minX) * scale,
            y: origin.y + (r.minY - bounds.minY) * scale,
            width: r.width * scale,
            height: r.height * scale
        )
    }

    func toGlobal(_ p: CGPoint) -> CGPoint {
        CGPoint(x: bounds.minX + (p.x - origin.x) / scale, y: bounds.minY + (p.y - origin.y) / scale)
    }
}

struct ArrangementEditor: View {
    @ObservedObject var model: AppModel

    private var displays: [DisplayInfo] { model.displays }

    private var saved: LayoutDraft {
        LayoutDraft(insets: displays.map { model.insets(for: $0) }, offsets: displays.map { model.offset(for: $0) })
    }

    private var current: LayoutDraft { model.layoutDraft ?? saved }

    private func baseFrames(_ d: LayoutDraft) -> [CGRect] {
        zip(displays, d.offsets).map { $0.frame.offsetBy(dx: $1.dx, dy: $1.dy) }
    }

    private func virtualFrames(_ d: LayoutDraft) -> [CGRect] {
        zip(baseFrames(d), d.insets).map { $1.outset($0) }
    }

    /// Room to move displays around: the real and saved virtual arrangements plus a margin.
    private var canvasBounds: CGRect {
        let all = displays.map(\.frame) + virtualFrames(saved)
        let u = all.dropFirst().reduce(all[0]) { $0.union($1) }
        let margin = max(u.width, u.height) * 0.15
        return u.insetBy(dx: -margin, dy: -margin)
    }

    private var selectedIndex: Int? {
        displays.firstIndex { $0.uuid == model.selectedDisplayUUID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                canvas(CanvasLayout(bounds: canvasBounds, size: geo.size))
            }
            .frame(height: 280)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.25)))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            if model.hasCustomLayout && !model.layoutIsValid {
                Label("Every display has to touch another one, without overlapping, to be reachable. Until then Mac Seam uses the macOS arrangement.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack {
                Button("Span Neighboring Displays") { spanSelected() }
                    .disabled(selectedIndex == nil)
                    .help("Stretch the selected display along every side that touches other displays")
                Button("Reset Selected") { resetSelected() }
                    .disabled(selectedIndex == nil)
                Button("Undo") { model.undoLayout() }
                    .disabled(!model.canUndoLayout)
                    .keyboardShortcut("z", modifiers: .command)
                Spacer()
                Button("Reset All") { model.resetLayout() }
                    .disabled(!model.hasCustomLayout)
            }
            Text("Drag a display to rearrange it. Drag the orange dots of the selected display to extend its virtual boundary. Gray outlines show the macOS arrangement. Click the label where two displays meet to choose how the cursor lines up when it crosses: Aligned keeps your position, Proportional maps the whole edge onto the whole edge. This only changes where the cursor can cross, not your real display settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear {
            if selectedIndex == nil {
                model.selectedDisplayUUID = (displays.first(where: \.isBuiltIn) ?? displays.first)?.uuid
            }
        }
    }

    // MARK: Canvas

    @ViewBuilder
    private func canvas(_ layout: CanvasLayout) -> some View {
        let draft = current
        let bases = baseFrames(draft)
        let virtuals = virtualFrames(draft)
        ZStack(alignment: .topLeading) {
            // Real macOS arrangement, for displays that were moved.
            ForEach(Array(displays.enumerated()), id: \.element.uuid) { index, display in
                if draft.offsets[index] != .zero {
                    let r = layout.rect(display.frame)
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                }
            }

            ForEach(Array(displays.enumerated()), id: \.element.uuid) { index, _ in
                if !draft.insets[index].isZero {
                    let v = layout.rect(virtuals[index])
                    Rectangle()
                        .strokeBorder(Color.orange, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .background(Color.orange.opacity(model.settings.boundariesEnabled ? 0.14 : 0.05))
                        .frame(width: v.width, height: v.height)
                        .offset(x: v.minX, y: v.minY)
                        .allowsHitTesting(false)
                }
            }

            ForEach(Array(displays.enumerated()), id: \.element.uuid) { index, display in
                let overlapping = virtuals.indices.contains { $0 != index && BoundaryEditing.overlaps(virtuals[$0], virtuals[index]) }
                tile(display, index: index, rect: layout.rect(bases[index]), overlapping: overlapping, layout: layout)
            }

            if let i = selectedIndex {
                ForEach(MacSeamCore.Edge.allCases, id: \.self) { edge in
                    handle(edge, index: i, virtual: layout.rect(virtuals[i]), layout: layout)
                }
            }

            ForEach(Array(BoundaryEditing.seams(virtuals).enumerated()), id: \.offset) { _, seam in
                seamPill(seam, virtuals: virtuals, layout: layout)
            }
        }
        .coordinateSpace(name: "canvas")
    }

    private func tile(_ display: DisplayInfo, index: Int, rect r: CGRect, overlapping: Bool, layout: CanvasLayout) -> some View {
        let isSelected = display.uuid == model.selectedDisplayUUID
        let tint = overlapping ? Color.red : Color.accentColor
        return ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(tint.opacity(isSelected ? 0.35 : 0.2))
            RoundedRectangle(cornerRadius: 4)
                .stroke(tint, lineWidth: isSelected ? 2.5 : 1)
            VStack(spacing: 2) {
                Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
                    .font(.system(size: min(r.height * 0.25, 22)))
                Text(display.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Text("\(Int(display.frame.width)) × \(Int(display.frame.height))")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .padding(4)

            if model.settings.dockLockEnabled, display.uuid == model.dockTarget?.uuid {
                dockGlyph(width: r.width, height: r.height)
            }
        }
        .frame(width: r.width, height: r.height)
        .contentShape(Rectangle())
        .offset(x: r.minX, y: r.minY)
        .onTapGesture { model.selectedDisplayUUID = display.uuid }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(display.name), \(Int(display.frame.width)) by \(Int(display.frame.height))\(isSelected ? ", selected" : "")")
        .accessibilityAddTraits(.isButton)
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named("canvas"))
                .onChanged { drag in moveDisplay(index, by: drag.translation, layout: layout) }
                .onEnded { _ in finishMove(index) }
        )
    }

    private func dockGlyph(width: CGFloat, height: CGFloat) -> some View {
        let edge: MacSeamCore.Edge = DockController.edge()
        let long = min(width, height) * 0.4
        return Capsule()
            .fill(Color.primary.opacity(0.55))
            .frame(width: edge == .bottom ? long : 4, height: edge == .bottom ? 4 : long)
            .frame(width: width, height: height, alignment: edge == .left ? .leading : edge == .right ? .trailing : .bottom)
            .padding(3)
            .allowsHitTesting(false)
    }

    private func handle(_ edge: MacSeamCore.Edge, index: Int, virtual v: CGRect, layout: CanvasLayout) -> some View {
        let center: CGPoint
        switch edge {
        case .left: center = CGPoint(x: v.minX, y: v.midY)
        case .right: center = CGPoint(x: v.maxX, y: v.midY)
        case .top: center = CGPoint(x: v.midX, y: v.minY)
        case .bottom: center = CGPoint(x: v.midX, y: v.maxY)
        }
        return Circle()
            .fill(Color.orange)
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .frame(width: 14, height: 14)
            .shadow(radius: 1)
            .contentShape(Circle().inset(by: -6))
            .position(center)
            .accessibilityLabel("\(displays[index].name) \(String(describing: edge)) boundary handle")
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                    .onChanged { drag in resize(index, edge: edge, to: drag.location, layout: layout) }
                    .onEnded { _ in commitDraft() }
            )
    }

    /// The mapping for the link between two displays, shown where they touch. Click to switch.
    private func seamPill(_ seam: Seam, virtuals: [CGRect], layout: CanvasLayout) -> some View {
        let a = displays[seam.a], b = displays[seam.b]
        let mapping = model.linkMapping(a, b)
        var center = layout.rect(CGRect(origin: seam.center, size: .zero)).origin
        // Keep clear of the selected display's drag handles.
        if let i = selectedIndex {
            let v = layout.rect(virtuals[i])
            let handles = [CGPoint(x: v.minX, y: v.midY), CGPoint(x: v.maxX, y: v.midY), CGPoint(x: v.midX, y: v.minY), CGPoint(x: v.midX, y: v.maxY)]
            if handles.contains(where: { hypot($0.x - center.x, $0.y - center.y) < 34 }) {
                if seam.isVertical { center.y += 34 } else { center.x += 34 }
            }
        }
        let title = mapping == .aligned ? "Aligned" : "Proportional"
        return Button {
            model.setLinkMapping(mapping == .aligned ? .proportional : .aligned, a, b)
        } label: {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(mapping == .aligned ? Color(nsColor: .windowBackgroundColor) : Color.accentColor))
                .foregroundStyle(mapping == .aligned ? Color.primary : Color.white)
                .overlay(Capsule().stroke(Color.secondary.opacity(0.5), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .position(center)
        .help((mapping == .aligned
            ? "\(a.name) and \(b.name): keeps your position across the edge and slides to the nearest point. Click for Proportional."
            : "\(a.name) and \(b.name): the whole edge maps onto the whole edge. Click for Aligned.")
            + (model.linkIsAutomatic(a, b) ? " (Chosen automatically.)" : ""))
        .accessibilityLabel("\(a.name) to \(b.name) link, \(title). Press to switch.")
    }

    // MARK: Editing

    private func moveDisplay(_ i: Int, by translation: CGSize, layout: CanvasLayout) {
        model.selectedDisplayUUID = displays[i].uuid
        var draft = current
        if draft.moveStart == nil { draft.moveStart = draft.offsets[i] }
        let start = draft.moveStart!
        var offset = CGVector(dx: start.dx + translation.width / layout.scale, dy: start.dy + translation.height / layout.scale)

        draft.offsets[i] = offset
        let proposed = virtualFrames(draft)[i].origin
        let snapped = BoundaryEditing.moved(display: i, to: proposed, virtualFrames: virtualFrames(draft), snap: 12 / layout.scale)
        offset.dx += snapped.x - proposed.x
        offset.dy += snapped.y - proposed.y
        draft.offsets[i] = offset.rounded
        model.layoutDraft = draft
    }

    private func finishMove(_ i: Int) {
        guard let draft = model.layoutDraft else { return }
        let v = virtualFrames(draft)
        // Dropping onto another display is not allowed: put it back.
        if v.indices.contains(where: { $0 != i && BoundaryEditing.overlaps(v[$0], v[i]) }) {
            model.layoutDraft = nil
            return
        }
        commitDraft()
    }

    private func resize(_ i: Int, edge: MacSeamCore.Edge, to location: CGPoint, layout: CanvasLayout) {
        var draft = current
        let g = layout.toGlobal(location)
        let pointer = edge.isVertical ? g.x : g.y
        if draft.grab == nil {
            let v = virtualFrames(draft)[i]
            let edgeValue: CGFloat
            switch edge {
            case .left: edgeValue = v.minX
            case .right: edgeValue = v.maxX
            case .top: edgeValue = v.minY
            case .bottom: edgeValue = v.maxY
            }
            draft.grab = edgeValue - pointer
        }
        draft.insets[i] = BoundaryEditing.dragged(
            edge: edge,
            to: (pointer + (draft.grab ?? 0)).rounded(),
            display: i,
            frames: baseFrames(draft),
            insets: draft.insets,
            snap: 10 / layout.scale,
            bounds: canvasBounds
        )
        model.layoutDraft = draft
    }

    private func commitDraft() {
        guard let draft = model.layoutDraft else { return }
        save(draft)
        model.layoutDraft = nil
    }

    private func save(_ draft: LayoutDraft) {
        var insets: [String: Insets] = [:]
        var offsets: [String: CGVector] = [:]
        for (i, d) in displays.enumerated() {
            insets[d.uuid] = draft.insets[i]
            offsets[d.uuid] = draft.offsets[i]
        }
        model.setLayout(insets: insets, offsets: offsets)
        if model.hasCustomLayout, !model.settings.boundariesEnabled { model.setBoundaries(true) }
    }

    private func spanSelected() {
        guard let i = selectedIndex else { return }
        var draft = saved
        draft.insets[i] = BoundaryEditing.spanNeighbors(display: i, frames: baseFrames(draft), insets: draft.insets)
        save(draft)
    }

    private func resetSelected() {
        guard let i = selectedIndex else { return }
        model.resetDisplay(displays[i])
    }
}

private extension CGVector {
    var rounded: CGVector { CGVector(dx: dx.rounded(), dy: dy.rounded()) }
}
