import DarbakCore
import Foundation

/// مشاوير عشوائية للتأكد من سلامة المسارات والمفارق
func sweep(_ router: Router, _ index: PlaceIndex, count: Int) {
    var rng = SystemRandomNumberGenerator()
    let pool = index.places.filter { ["mosque", "mall", "restaurant", "area", "fuel", "school"].contains($0.kind) }
    var ok = 0, fail: [String] = [], times: [Double] = [], forks = 0, silent = 0, twisted = 0, detour: [(Double, String)] = [], offs = 0, kinds: [String: Int] = [:]
    for _ in 0..<count {
        let a = pool.randomElement(using: &rng)!, b = pool.randomElement(using: &rng)!
        let t = Date()
        guard let r = try? router.route(from: a.coord, to: b.coord) else { fail.append("\(a.name) \(a.coord.lat),\(a.coord.lon) -> \(b.name) \(b.coord.lat),\(b.coord.lon)"); continue }
        times.append(Date().timeIntervalSince(t) * 1000)
        ok += 1
        let crow = Geo.distance(a.coord, b.coord)
        if crow > 1500 { detour.append((r.distance / crow, "\(a.name) \(a.coord.lat),\(a.coord.lon) -> \(b.name) \(b.coord.lat),\(b.coord.lon)")) }
        for i in 1..<r.points.count where Geo.distance(r.points[i - 1], r.points[i]) > 3000 { offs += 1 }
        for m in r.maneuvers {
            kinds[String(describing: m.kind).components(separatedBy: "(")[0], default: 0] += 1
            guard m.isFork else { continue }
            forks += 1; silent += m.silent ? 1 : 0
            // هل "يمين" فعلاً على يمين الفروع الثانية؟ نقيس على بعد 60 م
            guard let me = m.branches.first(where: \.isOurs), m.branches.count == 2, let o = m.branches.first(where: { !$0.isOurs }) else { continue }
            let h = { (b: Branch) in Geo.turn(from: m.heading, to: Geo.bearing(m.coord, Geo.point(on: b.points, at: 70))) }
            if m.side == .right && h(me) < h(o) - 3 || m.side == .left && h(me) > h(o) + 3 { twisted += 1; if twisted < 6 { print("twist", m.coord.lat, m.coord.lon, m.text, h(me), h(o)) } }
        }
        // محاكاة: لا يطلع خارج المسار إذا مشينا عليه بخطأ بسيط
        let nav = Navigator(route: r)
        var d = 0.0, bad = false
        while d < r.distance { let p = r.coord(at: d); if nav.update(Coord(p.lat + .random(in: -0.00006...0.00006), p.lon + .random(in: -0.00006...0.00006)), speed: 18, heading: r.bearing(at: d), accuracy: 8).offRoute { bad = true; break }; d += 18 }
        if bad { offs += 1; if offs < 6 { print("false off-route at", d, "of", r.distance, a.name, "->", b.name, r.coord(at: d).lat, r.coord(at: d).lon) } }
    }
    times.sort(); detour.sort { $0.0 > $1.0 }
    print("ok \(ok)/\(count) fail \(fail.prefix(20))\nms median \(Int(times[times.count / 2])) max \(Int(times.last!))  forks \(forks) silent \(silent) twisted \(twisted) bad \(offs)\nkinds \(kinds)\nworst detours:")
    for x in detour.prefix(6) { print(String(format: " %.1fx ", x.0) + x.1) }
}

/// نقاط المسار لتجربة سواقة بالمحاكي
func dump(_ router: Router, _ a: Coord, _ b: Coord, _ from: Double, _ to: Double) throws {
    let r = try router.route(from: a, to: b)
    for d in stride(from: from, through: min(to, r.distance), by: 30) { let c = r.coord(at: d); print(String(format: "%.6f,%.6f", c.lat, c.lon)) }
}

func find(_ index: PlaceIndex, _ queries: [String]) {
    for q in queries {
        let t = Date(), r = index.search(q, near: Coord(29.33, 48.0), limit: 4)
        print("\(q) (\(Int(Date().timeIntervalSince(t) * 1000)) ms): " + r.map { "\($0.name)<\($0.kind)|\($0.area)>" }.joined(separator: "  "))
    }
}
