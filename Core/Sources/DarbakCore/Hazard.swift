import Foundation

/// شي على الطريق لازم السايق ينتبه له: رادار، مطب، حفرة...
public struct Hazard: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Codable, CaseIterable { case camera, redlight, bump, hole, danger }
    public var coord: Coord
    public var kind: Kind
    /// حد السرعة عند الرادار، 0 = غير معروف
    public var limit: Int
    /// اتجاه السير وقت البلاغ، nil = ينطبق على الاتجاهين
    public var heading: Double?

    public init(coord: Coord, kind: Kind, limit: Int = 0, heading: Double? = nil) {
        self.coord = coord; self.kind = kind; self.limit = limit; self.heading = heading
    }

    public static func load(tsv: String) -> [Hazard] {
        tsv.split(separator: "\n").compactMap { l in
            let f = l.split(separator: "\t")
            guard f.count == 4, let a = Double(f[0]), let b = Double(f[1]), let k = Kind(rawValue: String(f[2])) else { return nil }
            return Hazard(coord: Coord(a, b), kind: k, limit: Int(f[3]) ?? 0)
        }
    }

    public var isCamera: Bool { kind == .camera || kind == .redlight }

    public var name: String {
        switch kind {
        case .camera: return "رادار سرعة"
        case .redlight: return "كاميرا إشارة"
        case .bump: return "مطب"
        case .hole: return "حفرة"
        case .danger: return "خطر"
        }
    }

    /// اللي على المسار فعلاً، مرتبة. الرادار على الاتجاه الثاني ما ينحسب.
    static func along(_ r: Route, _ all: [Hazard], graph: RoadGraph?) -> [(at: Double, hazard: Hazard)] {
        let pts = r.points
        guard let a = pts.map(\.lat).min(), let b = pts.map(\.lat).max(), let c = pts.map(\.lon).min(), let d = pts.map(\.lon).max() else { return [] }
        let m = 0.0004, edges = Set(r.legs.map { Int($0 >> 1) })
        var out: [(at: Double, hazard: Hazard)] = []
        for h in all where h.coord.lat > a - m && h.coord.lat < b + m && h.coord.lon > c - m && h.coord.lon < d + m {
            let o = r.offset(of: h.coord)
            let reach = h.heading != nil ? 22.0 : (h.isCamera ? 26 : 7)
            guard o.dist <= reach else { continue }
            if let x = h.heading {
                guard abs(Geo.turn(from: x, to: r.bearing(at: o.at))) < 70 else { continue }
            } else if h.isCamera, let g = graph, let near = g.nearby(h.coord, radius: 35, limit: 4).first(where: { _ in true }) {
                let close = g.nearby(h.coord, radius: near.distance * 1.4 + 2, limit: 8).map(\.edge)
                guard close.contains(where: edges.contains) else { continue }
            }
            // نفس الشي مسجل مرتين (من الخريطة ومن بلاغ)
            if out.contains(where: { $0.hazard.isCamera == h.isCamera && $0.hazard.kind == h.kind && abs($0.at - o.at) < (h.isCamera ? 60 : 12) }) { continue }
            out.append((o.at, h))
        }
        return out.sorted { $0.at < $1.at }
    }
}

/// سواقة بدون وجهة: يتابع الشارع اللي انت فيه وينبهك على اللي قدامك
public final class FreeDriver {
    private let router: Router
    private let hazards: [Hazard]
    private let averageRoads: Set<String>
    public private(set) var nav: Navigator?

    public init(router: Router, hazards: [Hazard], averageRoads: Set<String> = []) {
        self.router = router; self.hazards = hazards; self.averageRoads = averageRoads
    }

    /// nil = ما قدرنا نحدد الشارع (داخل مواقف مثلاً)
    public func update(_ p: Coord, speed: Double, heading: Double, accuracy: Double) -> NavSnapshot? {
        if let n = nav {
            let s = n.update(p, speed: speed, heading: heading, accuracy: accuracy)
            if !s.offRoute, s.remaining > 500 { return s }
        }
        guard let r = router.ahead(from: p, heading: heading >= 0 && speed > 1.5 ? heading : nil, meters: 2500) else { nav = nil; return nil }
        let n = Navigator(route: r, hazards: hazards, graph: router.graph, averageRoads: averageRoads, free: true, after: nav)
        nav = n
        return n.update(p, speed: speed, heading: heading, accuracy: accuracy)
    }
}
