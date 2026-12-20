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

/// السايق يغلط عند مفرق ويدخل الفرع الثاني: متى نكتشف؟ وهل المسار الجديد يبدأ من مكانه الصحيح؟
func wrongTurns(_ router: Router, _ index: PlaceIndex, count: Int) {
    let pool = index.places.filter { ["mosque", "mall", "restaurant", "area", "fuel"].contains($0.kind) }
    var total = 0, good = 0, missed = 0, dist: [Double] = [], shown = 0
    while total < count {
        let a = pool.randomElement()!, b = pool.randomElement()!
        guard let r = try? router.route(from: a.coord, to: b.coord),
              let f = r.maneuvers.filter({ $0.isFork && !$0.silent && $0.at > 300 && $0.at < r.distance - 900 }).randomElement(),
              let alt = f.branches.filter({ !$0.isOurs }).min(by: { abs($0.angle) < abs($1.angle) }), Geo.length(alt.points) > 310 else { continue }
        let ours = f.branches.first(where: \.isOurs)!
        // فروع تتباعد فعلاً
        guard Geo.distance(from: Geo.point(on: alt.points, at: 300), to: ours.points) > 20 else { continue }
        total += 1
        let nav = Navigator(route: r)
        _ = nav.advance(to: f.at - 40, speed: 20)
        let path = r.slice(f.at - 40, f.at) + alt.points.dropFirst()
        let bias = (Double.random(in: -0.00003...0.00003), Double.random(in: -0.00003...0.00003))
        var found = false
        for d in stride(from: 10.0, to: Geo.length(path) - 12, by: 20) {
            let p = Geo.point(on: path, at: d), q = Geo.point(on: path, at: d + 8)
            let g = Coord(p.lat + bias.0 + .random(in: -0.00001...0.00001), p.lon + bias.1 + .random(in: -0.00001...0.00001))
            let h = Geo.bearing(p, q)
            guard nav.update(g, speed: 20, heading: h, accuracy: 8).offRoute else { continue }
            found = true
            dist.append(d - 40)
            let n = try? router.route(from: g, to: b.coord, heading: h, leaving: nav.abandoned)
            let t = n.map { $0.coord(at: 25) }
            if let t, Geo.distance(from: t, to: path) < 6 { good += 1 }
            else if shown < 25 { shown += 1; print(String(format: "bad %.5f,%.5f after %.0fm start->car %.0f start->path %.1f @25->path %.1f @25->old %.1f bearing diff %.0f", g.lat, g.lon, d - 40, n.map { Geo.distance($0.points[0], g) } ?? -1, n.map { Geo.distance(from: $0.points[0], to: path) } ?? -1, t.map { Geo.distance(from: $0, to: path) } ?? -1, t.map { Geo.distance(from: $0, to: r.points) } ?? -1, n.map { Geo.turn(from: h, to: $0.bearing(at: 0)) } ?? -1)) }
            break
        }
        if !found { missed += 1 }
    }
    dist.sort()
    print("wrong turns \(total): restart ok \(good), not detected in 300 m: \(missed), detected after median \(Int(dist[dist.count / 2])) m, p90 \(Int(dist[dist.count * 9 / 10])) m")
}

func alternatives(_ router: Router, _ index: PlaceIndex, _ names: [String]) throws {
    var i = 0
    while i + 1 < names.count {
        let a = index.search(names[i], near: nil)[0], b = index.search(names[i + 1], near: nil)[0], t = Date()
        let c = try router.choices(from: a.coord, to: b.coord)
        print("\(a.name) -> \(b.name) (\(Int(Date().timeIntervalSince(t) * 1000)) ms)")
        for x in c { print("   ", x.tag, Phrases.duration(x.route.duration), Phrases.distance(x.route.distance), "مفارق \(x.forks)", "عبر \(x.via)") }
        let f = index.along(c[0].route, from: 1000, kind: "fuel", limit: 4)
        print("    بنزين:", f.map { "\($0.place.name) \(Int($0.at))م" }.joined(separator: "، "))
        i += 2
    }
}
