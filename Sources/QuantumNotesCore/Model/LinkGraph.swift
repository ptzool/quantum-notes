import Foundation

/// The notes and the links between them, for the graph view.
public struct LinkGraph: Equatable, Sendable {
    public struct Node: Equatable, Sendable {
        public let id: UUID
        public let title: String
        public let folderID: UUID?
        /// Number of links in and out.
        public let degree: Int
    }

    public struct Edge: Hashable, Sendable {
        public let from: UUID
        public let to: UUID
    }

    public let nodes: [Node]
    public let edges: [Edge]

    public init(nodes: [Node], edges: [Edge]) {
        self.nodes = nodes
        self.edges = edges
    }

    /// Graph of the live notes. Self-links are dropped and a pair is connected once per direction.
    public static func build(_ notes: [Note]) -> LinkGraph {
        let live = notes.filter { !$0.isTrashed }.sorted { $0.id.uuidString < $1.id.uuidString }
        let index = NoteLinkIndex(notes: live)
        var edgeSet = Set<Edge>()
        for note in live {
            for target in index.outgoing(from: note.id) where target != note.id { edgeSet.insert(Edge(from: note.id, to: target)) }
        }
        var degree: [UUID: Int] = [:]
        for edge in edgeSet {
            degree[edge.from, default: 0] += 1
            degree[edge.to, default: 0] += 1
        }
        let nodes = live.map { Node(id: $0.id, title: $0.displayTitle, folderID: $0.folderID, degree: degree[$0.id] ?? 0) }
        let edges = edgeSet.sorted { ($0.from.uuidString, $0.to.uuidString) < ($1.from.uuidString, $1.to.uuidString) }
        return LinkGraph(nodes: nodes, edges: edges)
    }

    /// Only the notes within `depth` links of `center` (links followed in both directions).
    public func neighbourhood(of center: UUID, depth: Int) -> LinkGraph {
        guard nodes.contains(where: { $0.id == center }) else { return LinkGraph(nodes: [], edges: []) }
        var neighbours: [UUID: Set<UUID>] = [:]
        for edge in edges {
            neighbours[edge.from, default: []].insert(edge.to)
            neighbours[edge.to, default: []].insert(edge.from)
        }
        var seen: Set<UUID> = [center]
        var frontier: Set<UUID> = [center]
        for _ in 0..<max(depth, 0) {
            frontier = frontier.flatMap { neighbours[$0] ?? [] }.reduce(into: Set<UUID>()) { $0.insert($1) }.subtracting(seen)
            seen.formUnion(frontier)
        }
        return LinkGraph(
            nodes: nodes.filter { seen.contains($0.id) },
            edges: edges.filter { seen.contains($0.from) && seen.contains($0.to) })
    }

    /// The most connected nodes, at most `limit` (all edges between them are kept).
    public func limited(to limit: Int) -> LinkGraph {
        guard nodes.count > limit else { return self }
        let kept = nodes.sorted { ($0.degree, $1.id.uuidString) > ($1.degree, $0.id.uuidString) }.prefix(limit)
        let ids = Set(kept.map(\.id))
        return LinkGraph(nodes: nodes.filter { ids.contains($0.id) }, edges: edges.filter { ids.contains($0.from) && ids.contains($0.to) })
    }
}

/// Deterministic force-directed layout (Fruchterman–Reingold) into the unit square.
public enum GraphLayout {
    public struct Point: Equatable, Sendable {
        public var x: Double
        public var y: Double
    }

    public static func positions(for graph: LinkGraph, iterations: Int = 200) -> [UUID: Point] {
        let ids = graph.nodes.map(\.id)
        let count = ids.count
        guard count > 0 else { return [:] }
        if count == 1 { return [ids[0]: Point(x: 0.5, y: 0.5)] }
        var random = SplitMix64(seed: 0x51_4E_4F_54_45)
        var x = ids.indices.map { _ in Double(random.next() % 10_000) / 10_000 }
        var y = ids.indices.map { _ in Double(random.next() % 10_000) / 10_000 }
        let slot = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        let pairs = graph.edges.compactMap { edge -> (Int, Int)? in
            guard let a = slot[edge.from], let b = slot[edge.to] else { return nil }
            return (a, b)
        }
        let k = (1.0 / Double(count)).squareRoot()
        var temperature = 0.1
        for _ in 0..<iterations {
            var dx = [Double](repeating: 0, count: count)
            var dy = [Double](repeating: 0, count: count)
            for i in 0..<count {
                for j in (i + 1)..<count {
                    var vx = x[i] - x[j], vy = y[i] - y[j]
                    var distance = (vx * vx + vy * vy).squareRoot()
                    if distance < 1e-6 { vx = 1e-3 * Double(i - j); vy = 1e-3; distance = 1e-3 }
                    let force = k * k / distance
                    dx[i] += vx / distance * force; dy[i] += vy / distance * force
                    dx[j] -= vx / distance * force; dy[j] -= vy / distance * force
                }
            }
            for (a, b) in pairs {
                let vx = x[a] - x[b], vy = y[a] - y[b]
                let distance = max((vx * vx + vy * vy).squareRoot(), 1e-6)
                let force = distance * distance / k
                dx[a] -= vx / distance * force; dy[a] -= vy / distance * force
                dx[b] += vx / distance * force; dy[b] += vy / distance * force
            }
            for i in 0..<count {
                // Weak pull to the middle keeps unconnected notes from drifting away.
                dx[i] -= (x[i] - 0.5) * 0.5 * k; dy[i] -= (y[i] - 0.5) * 0.5 * k
                let length = max((dx[i] * dx[i] + dy[i] * dy[i]).squareRoot(), 1e-9)
                let step = min(length, temperature)
                x[i] += dx[i] / length * step; y[i] += dy[i] / length * step
            }
            temperature = max(temperature * 0.97, 0.001)
        }
        return normalize(ids: ids, x: x, y: y)
    }

    private static func normalize(ids: [UUID], x: [Double], y: [Double]) -> [UUID: Point] {
        let minX = x.min()!, maxX = x.max()!, minY = y.min()!, maxY = y.max()!
        let spanX = max(maxX - minX, 1e-9), spanY = max(maxY - minY, 1e-9)
        var result: [UUID: Point] = [:]
        for (i, id) in ids.enumerated() {
            result[id] = Point(x: (x[i] - minX) / spanX, y: (y[i] - minY) / spanY)
        }
        return result
    }

    private struct SplitMix64 {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
