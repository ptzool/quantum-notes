import QuantumNotesCore
import SwiftUI

/// Notes as dots, `[[links]]` as lines. Click selects, double-click opens the note.
struct GraphView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    @LocalState private var localOnly = false
    @LocalState private var highlighted: UUID?
    @LocalState private var zoom = 1.0
    @LocalState private var pan = CGSize.zero
    @LocalState private var dragStart: CGSize?
    @LocalState private var shown = LinkGraph(nodes: [], edges: [])
    @LocalState private var positions: [UUID: GraphLayout.Point] = [:]
    @LocalState private var truncated = false

    private static let maxNodes = 800

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle("Csak a kijelölt jegyzet környéke", isOn: $localOnly)
                    .disabled(app.selectedNoteID == nil)
                Spacer()
                if truncated {
                    Text(L10n.tr("A %lld legkapcsoltabb jegyzet látszik.", Self.maxNodes)).font(.caption).foregroundStyle(.secondary)
                }
                Text(L10n.tr("%lld jegyzet, %lld kapcsolat", shown.nodes.count, shown.edges.count))
                    .font(.caption).foregroundStyle(.secondary)
                Button("Bezárás") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(10)
            Divider()
            GeometryReader { proxy in
                ZStack {
                    canvas(size: proxy.size)
                    if shown.nodes.isEmpty {
                        ContentUnavailableView(L10n.tr("Nincs megjeleníthető jegyzet"), systemImage: "point.3.connected.trianglepath.dotted")
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture()
                    .onChanged { value in
                        if dragStart == nil { dragStart = pan }
                        pan = CGSize(width: (dragStart?.width ?? 0) + value.translation.width,
                                     height: (dragStart?.height ?? 0) + value.translation.height)
                    }
                    .onEnded { _ in dragStart = nil })
                .gesture(MagnifyGesture().onChanged { zoom = min(max($0.magnification, 0.3), 6) })
                .onTapGesture(count: 2, coordinateSpace: .local) { open(at: $0, size: proxy.size) }
                .onTapGesture(count: 1, coordinateSpace: .local) { highlighted = node(at: $0, size: proxy.size)?.id }
            }
            if let id = highlighted, let node = shown.nodes.first(where: { $0.id == id }) {
                Divider()
                Text(node.title).font(.callout).padding(8)
            }
        }
        .frame(minWidth: 640, minHeight: 480)
        .onAppear(perform: rebuild)
        .onChange(of: localOnly) { rebuild() }
    }

    private func rebuild() {
        var graph = LinkGraph.build(Array(app.notes.values))
        if localOnly, let id = app.selectedNoteID { graph = graph.neighbourhood(of: id, depth: 2) }
        truncated = graph.nodes.count > Self.maxNodes
        graph = graph.limited(to: Self.maxNodes)
        shown = graph
        positions = GraphLayout.positions(for: graph)
        zoom = 1
        pan = .zero
    }

    private func screenPoint(_ point: GraphLayout.Point, in size: CGSize) -> CGPoint {
        let margin = 40.0
        let width = max(size.width - 2 * margin, 1), height = max(size.height - 2 * margin, 1)
        let x = margin + point.x * width, y = margin + point.y * height
        return CGPoint(x: (x - size.width / 2) * zoom + size.width / 2 + pan.width,
                       y: (y - size.height / 2) * zoom + size.height / 2 + pan.height)
    }

    private func radius(_ node: LinkGraph.Node) -> Double { 4 + min(Double(node.degree), 12) }

    private func node(at location: CGPoint, size: CGSize) -> LinkGraph.Node? {
        shown.nodes.filter { node in
            guard let point = positions[node.id].map({ screenPoint($0, in: size) }) else { return false }
            return hypot(point.x - location.x, point.y - location.y) <= radius(node) + 4
        }.min { $0.degree > $1.degree }
    }

    private func open(at location: CGPoint, size: CGSize) {
        guard let node = node(at: location, size: size) else { return }
        app.openNote(node.id)
        dismiss()
    }

    private func canvas(size: CGSize) -> some View {
        Canvas { context, _ in
            for edge in shown.edges {
                guard let a = positions[edge.from], let b = positions[edge.to] else { continue }
                var path = Path()
                path.move(to: screenPoint(a, in: size))
                path.addLine(to: screenPoint(b, in: size))
                let linked = highlighted == edge.from || highlighted == edge.to
                context.stroke(path, with: .color(linked ? .accentColor : .secondary.opacity(0.4)), lineWidth: linked ? 1.5 : 0.7)
            }
            for node in shown.nodes {
                guard let position = positions[node.id] else { continue }
                let point = screenPoint(position, in: size)
                let r = radius(node)
                let color = folderColor(node.folderID.flatMap { app.folders[$0]?.color })
                let rect = CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r)
                context.fill(Path(ellipseIn: rect), with: .color(color))
                if node.id == app.selectedNoteID || node.id == highlighted {
                    context.stroke(Path(ellipseIn: rect.insetBy(dx: -3, dy: -3)), with: .color(.primary), lineWidth: 1.5)
                }
                if zoom >= 0.9 && (shown.nodes.count <= 60 || node.degree >= 3 || node.id == highlighted) {
                    context.draw(Text(node.title).font(.caption2), at: CGPoint(x: point.x, y: point.y + r + 8))
                }
            }
        }
    }
}
