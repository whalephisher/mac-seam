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
        let pad: CGFloat = 28
        let usable = CGSize(width: max(size.width - pad * 2, 1), height: max(size.height - pad * 2, 1))
        scale = b.width > 0 && b.height > 0 ? min(usable.width / b.width, usable.height / b.height) : 1
        origin = CGPoint(
            x: (size.width - b.width * scale) / 2,
            y: (size.height - b.height * scale) / 2
        )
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

    /// Half-gap between drawn tiles so neighbouring strokes don't share pixels.
    private let visualHalfGap: CGFloat = 1.5
    private let edgeHit: CGFloat = 10
    private let corner: CGFloat = 5
    private let strokeWidth: CGFloat = 1.5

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

    private var canvasBounds: CGRect {
        let all = displays.map(\.frame) + virtualFrames(saved)
        let u = all.dropFirst().reduce(all[0]) { $0.union($1) }
        let margin = max(u.width, u.height) * 0.08
        return u.insetBy(dx: -margin, dy: -margin)
    }

    private var selectedIndex: Int? {
        displays.firstIndex { $0.uuid == model.selectedDisplayUUID }
    }

    private func drawRect(_ layoutRect: CGRect) -> CGRect {
        layoutRect.insetBy(dx: visualHalfGap, dy: visualHalfGap)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            canvasChrome

            if model.hasCustomLayout && !model.layoutIsValid {
                Label("Displays must touch without overlapping. Until then, Mac Seam uses the macOS arrangement.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            toolbar
        }
        .onAppear {
            if selectedIndex == nil {
                model.selectedDisplayUUID = (displays.first(where: \.isBuiltIn) ?? displays.first)?.uuid
            }
        }
    }

    private var canvasChrome: some View {
        GeometryReader { geo in
            let layout = CanvasLayout(bounds: canvasBounds, size: geo.size)
            let draft = current
            let bases = baseFrames(draft)
            let virtuals = virtualFrames(draft)
            let draws = bases.map { drawRect(layout.rect($0)) }

            ZStack(alignment: .topLeading) {
                // Exact vector drawing — equal frames produce equal tile sizes.
                Canvas { context, _ in
                    drawArrangement(
                        context: context,
                        layout: layout,
                        draft: draft,
                        bases: bases,
                        virtuals: virtuals
                    )
                }
                .allowsHitTesting(false)

                ForEach(Array(displays.enumerated()), id: \.element.uuid) { index, display in
                    tileHitTarget(display, index: index, draw: draws[index], layout: layout)
                }

                if let i = selectedIndex {
                    ForEach(MacSeamCore.Edge.allCases, id: \.self) { edge in
                        edgeHandle(edge, index: i, virtualDraw: drawRect(layout.rect(virtuals[i])), layout: layout)
                    }
                }

                ForEach(Array(BoundaryEditing.seams(virtuals).enumerated()), id: \.offset) { _, seam in
                    seamPill(seam, layout: layout)
                }
            }
            .coordinateSpace(name: "canvas")
            .onAppear { validateEqualSizes(draws) }
            .onChange(of: model.selectedDisplayUUID) { _ in validateEqualSizes(draws) }
        }
        .frame(minHeight: 240)
        .frame(height: 268)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button("Span Neighbors") { spanSelected() }
                .disabled(selectedIndex == nil)
                .help("Extend the selected display’s virtual boundary to meet every neighbouring display it already touches")
            Button("Reset") { resetSelected() }
                .disabled(selectedIndex == nil)
            Button("Undo") { model.undoLayout() }
                .disabled(!model.canUndoLayout)
                .keyboardShortcut("z", modifiers: .command)
            Button("Reset All") { model.resetLayout() }
                .disabled(!model.hasCustomLayout)
            Spacer(minLength: 0)
            Button {
                model.showBoundaryMappingHelp.toggle()
            } label: {
                Image(systemName: "info.circle")
            }
            .help("How Aligned and Proportional links work")
            .popover(isPresented: Binding(
                get: { model.showBoundaryMappingHelp },
                set: { model.showBoundaryMappingHelp = $0 }
            ), arrowEdge: .bottom) {
                mappingHelp
            }
        }
        .controlSize(.small)
        .buttonStyle(.borderless)
    }

    private var mappingHelp: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edge Mapping")
                .font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                Text("Aligned").font(.subheadline.weight(.semibold))
                Text("Keeps pointer position across the edge. Best when touching edges are about the same length.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Proportional").font(.subheadline.weight(.semibold))
                Text("Maps the whole edge onto the whole edge. Best when sizes differ.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Click a seam label to switch. Equal edges default to Aligned.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    // MARK: Drawing

    private func drawArrangement(
        context: GraphicsContext,
        layout: CanvasLayout,
        draft: LayoutDraft,
        bases: [CGRect],
        virtuals: [CGRect]
    ) {
        // Ghost of the real macOS position when a display was moved.
        for (index, display) in displays.enumerated() where draft.offsets[index] != .zero {
            let r = drawRect(layout.rect(display.frame))
            context.stroke(
                Path(roundedRect: r, cornerRadius: corner),
                with: .color(.secondary.opacity(0.4)),
                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
        }

        // Virtual boundary extension halo.
        for index in displays.indices where !draft.insets[index].isZero {
            let virt = drawRect(layout.rect(virtuals[index]))
            let base = drawRect(layout.rect(bases[index]))
            context.fill(
                Path(roundedRect: virt, cornerRadius: corner),
                with: .color(Color.accentColor.opacity(model.settings.boundariesEnabled ? 0.08 : 0.03))
            )
            context.stroke(
                Path(roundedRect: virt, cornerRadius: corner),
                with: .color(Color.accentColor.opacity(0.45)),
                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
            )
            // Clear the solid tile area so the extension reads as a halo.
            context.fill(
                Path(roundedRect: base, cornerRadius: corner),
                with: .color(Color(nsColor: .controlBackgroundColor))
            )
        }

        let draws = bases.map { drawRect(layout.rect($0)) }

        for (index, display) in displays.enumerated() {
            let overlapping = virtuals.indices.contains { $0 != index && BoundaryEditing.overlaps(virtuals[$0], virtuals[index]) }
            let isSelected = display.uuid == model.selectedDisplayUUID
            let tint: Color = overlapping ? .red : .accentColor
            let r = draws[index]

            context.fill(
                Path(roundedRect: r, cornerRadius: corner),
                with: .color(tint.opacity(isSelected ? 0.20 : 0.09))
            )
            context.stroke(
                Path(roundedRect: r, cornerRadius: corner),
                with: .color(tint.opacity(isSelected ? 1 : 0.45)),
                style: StrokeStyle(lineWidth: strokeWidth)
            )

            if model.settings.dockLockEnabled, display.uuid == model.dockTarget?.uuid {
                drawDockGlyph(context: context, in: r)
            }

            drawLabel(context: context, display: display, in: r.insetBy(dx: 10, dy: 10))
        }
    }

    private func drawDockGlyph(context: GraphicsContext, in r: CGRect) {
        let edge = DockController.edge()
        let long = min(r.width, r.height) * 0.35
        let thickness: CGFloat = 3
        let pad: CGFloat = 6
        let glyph: CGRect
        switch edge {
        case .bottom:
            glyph = CGRect(x: r.midX - long / 2, y: r.maxY - pad - thickness, width: long, height: thickness)
        case .left:
            glyph = CGRect(x: r.minX + pad, y: r.midY - long / 2, width: thickness, height: long)
        case .right:
            glyph = CGRect(x: r.maxX - pad - thickness, y: r.midY - long / 2, width: thickness, height: long)
        case .top:
            glyph = CGRect(x: r.midX - long / 2, y: r.minY + pad, width: long, height: thickness)
        }
        context.fill(Path(roundedRect: glyph, cornerRadius: thickness / 2), with: .color(.primary.opacity(0.35)))
    }

    private func drawLabel(context: GraphicsContext, display: DisplayInfo, in r: CGRect) {
        guard r.width > 8, r.height > 8 else { return }
        let nameSize = min(12, max(8, min(r.height * 0.2, r.width * 0.06)))
        let resSize = min(10, max(7, nameSize * 0.85))
        let showResolution = r.height >= 28
        let name: Text = Text(display.name)
            .font(.system(size: nameSize, weight: .semibold))
            .foregroundColor(.primary)
        let nameResolved = context.resolve(name)
        let nameSizeResolved = nameResolved.measure(in: CGSize(width: r.width, height: r.height))

        if !showResolution {
            let y = r.midY - nameSizeResolved.height / 2
            let x = r.midX - nameSizeResolved.width / 2
            context.draw(nameResolved, in: CGRect(x: x, y: y, width: nameSizeResolved.width, height: nameSizeResolved.height))
            return
        }

        let res: Text = Text("\(Int(display.frame.width))×\(Int(display.frame.height))")
            .font(.system(size: resSize).monospacedDigit())
            .foregroundColor(.secondary)
        let resResolved = context.resolve(res)
        let resSizeResolved = resResolved.measure(in: CGSize(width: r.width, height: r.height))
        let spacing: CGFloat = 2
        let totalHeight = nameSizeResolved.height + spacing + resSizeResolved.height
        var y = r.midY - totalHeight / 2
        context.draw(
            nameResolved,
            in: CGRect(x: r.midX - nameSizeResolved.width / 2, y: y, width: nameSizeResolved.width, height: nameSizeResolved.height)
        )
        y += nameSizeResolved.height + spacing
        context.draw(
            resResolved,
            in: CGRect(x: r.midX - resSizeResolved.width / 2, y: y, width: resSizeResolved.width, height: resSizeResolved.height)
        )
    }

    /// Invisible hit target matching the drawn tile exactly.
    private func tileHitTarget(_ display: DisplayInfo, index: Int, draw r: CGRect, layout: CanvasLayout) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .frame(width: max(r.width, 0), height: max(r.height, 0))
            .offset(x: r.minX, y: r.minY)
            .onTapGesture { model.selectedDisplayUUID = display.uuid }
            .accessibilityLabel("\(display.name), \(Int(display.frame.width)) by \(Int(display.frame.height))")
            .accessibilityAddTraits(.isButton)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("canvas"))
                    .onChanged { drag in moveDisplay(index, by: drag.translation, layout: layout) }
                    .onEnded { _ in finishMove(index) }
            )
    }

    private func edgeHandle(_ edge: MacSeamCore.Edge, index: Int, virtualDraw v: CGRect, layout: CanvasLayout) -> some View {
        let strip: CGRect
        switch edge {
        case .left:
            strip = CGRect(x: v.minX - edgeHit / 2, y: v.minY + 14, width: edgeHit, height: max(v.height - 28, 8))
        case .right:
            strip = CGRect(x: v.maxX - edgeHit / 2, y: v.minY + 14, width: edgeHit, height: max(v.height - 28, 8))
        case .top:
            strip = CGRect(x: v.minX + 14, y: v.minY - edgeHit / 2, width: max(v.width - 28, 8), height: edgeHit)
        case .bottom:
            strip = CGRect(x: v.minX + 14, y: v.maxY - edgeHit / 2, width: max(v.width - 28, 8), height: edgeHit)
        }
        return Color.clear
            .contentShape(Rectangle())
            .frame(width: max(strip.width, 0), height: max(strip.height, 0))
            .offset(x: strip.minX, y: strip.minY)
            .accessibilityLabel("\(displays[index].name) \(String(describing: edge)) boundary")
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                    .onChanged { drag in resize(index, edge: edge, to: drag.location, layout: layout) }
                    .onEnded { _ in commitDraft() }
            )
    }

    /// Centred on the shared edge between the two displays.
    private func seamPill(_ seam: Seam, layout: CanvasLayout) -> some View {
        let a = displays[seam.a], b = displays[seam.b]
        let mapping = model.linkMapping(a, b)
        let center = layout.rect(CGRect(origin: seam.center, size: .zero)).origin
        let title = mapping == .aligned ? "Aligned" : "Proportional"
        let automatic = model.linkIsAutomatic(a, b)

        return Button {
            model.setLinkMapping(mapping == .aligned ? .proportional : .aligned, a, b)
        } label: {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background {
                    Capsule(style: .continuous)
                        .fill(mapping == .aligned ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color.accentColor))
                }
                .foregroundStyle(mapping == .aligned ? Color.primary : Color.white)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(Color.primary.opacity(mapping == .aligned ? 0.12 : 0), lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
        .position(center)
        .help((mapping == .aligned
            ? "\(a.name) ↔ \(b.name): keep pointer position. Click for Proportional."
            : "\(a.name) ↔ \(b.name): map whole edge to whole edge. Click for Aligned.")
            + (automatic ? " (Automatic.)" : ""))
        .accessibilityLabel("\(a.name) to \(b.name) link, \(title). Press to switch.")
    }

    /// Logs drawing mistakes: equal frames must get equal tiles; different frames must keep size order.
    private func validateEqualSizes(_ draws: [CGRect]) {
        for i in draws.indices {
            for j in draws.indices where j > i {
                let a = displays[i].frame, b = displays[j].frame
                if abs(a.width - b.width) < 0.5, abs(a.height - b.height) < 0.5 {
                    if abs(draws[i].width - draws[j].width) > 0.5 || abs(draws[i].height - draws[j].height) > 0.5 {
                        NSLog("MacSeam: equal displays drawing unequal tiles \(displays[i].name) \(draws[i].size) vs \(displays[j].name) \(draws[j].size)")
                    }
                } else {
                    // Different real sizes should still compare the same way on the canvas.
                    let widerReal = a.width >= b.width
                    let widerDraw = draws[i].width >= draws[j].width - 0.5
                    let tallerReal = a.height >= b.height
                    let tallerDraw = draws[i].height >= draws[j].height - 0.5
                    if widerReal != widerDraw || tallerReal != tallerDraw {
                        NSLog("MacSeam: size order mismatch \(displays[i].name) \(a.size)/\(draws[i].size) vs \(displays[j].name) \(b.size)/\(draws[j].size)")
                    }
                }
            }
        }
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
