import Foundation

public enum Side: String, Codable, Sendable { case left, straight, right }

public struct Branch: Sendable {
    /// رسم الفرع من نقطة المفرق
    public let points: [Coord]
    /// الزاوية بالنسبة لاتجاه السيارة: سالب = يسار
    public let angle: Double
    public let isOurs: Bool
    public let isRamp: Bool
    public let label: String
}

public struct Lane: Sendable, Equatable {
    public let directions: [String]
    public let isOurs: Bool
    public init(directions: [String], isOurs: Bool) { self.directions = directions; self.isOurs = isOurs }

    /// الحارات من عددها إذا ما فيه أسهم مرسومة بالخريطة: كم حارة داخلة، وكم حارة لكل فرع (من اليسار)
    /// counts 0 = ما ندري. يرجع فاضي إذا ما نقدر نحكم
    public static func infer(incoming n: Int, counts: [Int], angles: [Double], ramps: [Bool], ours: Int) -> [Lane] {
        guard n >= 2, n <= 8, counts.count >= 2, counts.indices.contains(ours) else { return [] }
        var c = counts.enumerated().map { i, v in v > 0 ? v : (ramps[i] ? 1 : 0) }
        // الفرع الرئيسي اللي ما نعرف عدده ياخذ الباقي
        for i in c.indices where c[i] == 0 { c[i] = max(1, n - c.reduce(0, +)) }
        let total = c.reduce(0, +)
        var ranges: [Range<Int>] = []
        if total <= n {
            // الزايد يروح للفرع الرئيسي (مو منحدر، وأكثر حارات)
            let main = c.indices.max { (ramps[$0] ? 0 : 100) + c[$0] < (ramps[$1] ? 0 : 100) + c[$1] }!
            c[main] += n - total
            var s = 0
            for v in c { ranges.append(s..<(s + v)); s += v }
        } else {
            // حارات مشتركة: الأول من اليسار، والأخير من اليمين، واللي بالنص بالوسط
            for (i, v) in c.enumerated() {
                let w = min(v, n - 1)
                if i == 0 { ranges.append(0..<w) } else if i == c.count - 1 { ranges.append((n - w)..<n) }
                else { let m = max(0, min(n - w, (n - w) / 2)); ranges.append(m..<(m + w)) }
            }
        }
        func dir(_ i: Int) -> String {
            if angles[i] < -12 { return "slight_left" }
            if angles[i] > 12 { return "slight_right" }
            // مخرج شبه مستقيم: السهم يميل لجهته
            if ramps[i], counts.count > 1 { return i == 0 ? "slight_left" : (i == counts.count - 1 ? "slight_right" : "through") }
            return "through"
        }
        let lanes = (0..<n).map { k -> Lane in
            let hit = ranges.indices.filter { ranges[$0].contains(k) }
            return Lane(directions: hit.isEmpty ? ["through"] : hit.map(dir), isOurs: hit.contains(ours))
        }
        return lanes.contains(where: \.isOurs) && lanes.contains(where: { !$0.isOurs }) ? lanes : []
    }
}

public struct Maneuver: Sendable {
    public enum Kind: Sendable, Equatable {
        case fork(index: Int, count: Int)   // ترتيب فرعنا من اليسار
        case exit(Side)
        case keepStraight
        case turn(Side, sharp: Bool, slight: Bool)
        case uTurn
        case roundabout(exit: Int)
        case arrive
    }
    public let kind: Kind
    /// موقعها على المسار بالأمتار
    public let at: Double
    public let coord: Coord
    /// اتجاه السيارة وهي داخلة المفرق
    public let heading: Double
    /// كل الفروع من اليسار لليمين
    public let branches: [Branch]
    public let lanes: [Lane]
    /// تنبيه بصري فقط بدون صوت
    public let silent: Bool
    public let climbsBridge: Bool
    public let toward: String
    public let road: String

    public var isFork: Bool {
        switch kind {
        case .fork, .exit, .keepStraight: return true
        default: return false
        }
    }

    public var side: Side {
        switch kind {
        case .fork(let i, let n): return i == 0 ? .left : (i == n - 1 ? .right : .straight)
        case .exit(let s): return s
        case .turn(let s, _, _): return s
        case .uTurn: return .left
        default: return .straight
        }
    }

    /// الأمر المختصر
    public var text: String {
        switch kind {
        case .fork(let i, let n):
            if n == 2 { return i == 0 ? "خذ اليسار" : "خذ اليمين" }
            if i == 0 { return "خذ أقصى اليسار" }
            if i == n - 1 { return "خذ أقصى اليمين" }
            return n == 3 ? "خذ اللي بالنص" : "خذ الفرع \(Self.ordinal(i + 1)) من اليسار"
        case .exit(let s): return s == .left ? "خذ مخرج اليسار" : "خذ مخرج اليمين"
        case .keepStraight: return "كمّل سيدا"
        case .turn(let s, let sharp, let slight):
            let w = s == .left ? "يسار" : "يمين"
            return slight ? "خذ شوي \(w)" : (sharp ? "لف \(w) بقوة" : "لف \(w)")
        case .uTurn: return "سو يوتيرن"
        case .roundabout(let n): return "بالدوار خذ المخرج \(Self.ordinal(n))"
        case .arrive: return "وصلت"
        }
    }

    public var detail: String {
        if !toward.isEmpty { return "اتجاه \(toward)" }
        return road.isEmpty ? "" : "على \(road)"
    }

    static func ordinal(_ n: Int) -> String {
        let w = ["الأول", "الثاني", "الثالث", "الرابع", "الخامس", "السادس", "السابع", "الثامن"]
        return n >= 1 && n <= w.count ? w[n - 1] : "رقم \(n)"
    }
}

/// يحوّل المسار إلى أوامر: وين المفرق، وأي فرع حقنا.
struct Guide {
    typealias F = RoadGraph.Flags
    let graph: RoadGraph
    static let branchLength = 320.0

    func maneuvers(for r: Route) -> [Maneuver] {
        var out: [Maneuver] = []
        var i = 0
        while i + 1 < r.legs.count {
            let a = r.legs[i], b = r.legs[i + 1], at = r.legStart[i + 1]
            defer { i += 1 }
            if graph.has(b, F.round) && !graph.has(a, F.round) {
                var exits = 0, j = i + 1
                while j < r.legs.count, graph.has(r.legs[j], F.round) {
                    let n = graph.head(r.legs[j])
                    if graph.leaving(n).contains(where: { !graph.has($0, F.round) }) { exits += 1 }
                    j += 1
                }
                if j < r.legs.count, exits > 0 {
                    out.append(make(.roundabout(exit: exits), r, i, at, [], silent: false, next: j))
                    i = j - 1
                    continue
                }
            }
            if graph.has(a, F.round) { continue }
            if let m = junction(r, i, a, b, at) { out.append(m) }
        }
        out = mergeUTurns(out)
        let end = r.points[r.points.count - 1]
        out.append(Maneuver(kind: .arrive, at: r.distance, coord: end, heading: r.bearing(at: r.distance), branches: [], lanes: [],
                            silent: false, climbsBridge: false, toward: "", road: ""))
        return out
    }

    private func junction(_ r: Route, _ i: Int, _ a: UInt32, _ b: UInt32, _ at: Double) -> Maneuver? {
        let node = graph.head(a)
        let outs = graph.leaving(node).filter { $0 != a ^ 1 }
        if b == a ^ 1 { return make(.uTurn, r, i, at, [], silent: false, next: i + 1) }
        guard outs.count > 1 else { return nil }

        let heading = r.bearing(at: at - 13, span: min(26, max(4, at)))
        let origin = r.coord(at: at)
        var br: [(d: UInt32, pts: [Coord], angle: Double, far: Double)] = outs.map { d in
            let pts = d == b ? r.slice(at, at + Self.branchLength) : walk(d, Self.branchLength)
            let near = Geo.turn(from: heading, to: Geo.bearing(origin, Geo.point(on: pts, at: 40)))
            let far = Geo.turn(from: heading, to: Geo.bearing(origin, Geo.point(on: pts, at: 95)))
            return (d, pts, near, far)
        }
        br.sort { abs($0.angle - $1.angle) < 4 ? $0.far < $1.far : $0.angle < $1.angle }
        guard let me = br.firstIndex(where: { $0.d == b }) else { return nil }
        let ang = br[me].angle

        let aLink = graph.has(a, F.link), bLink = graph.has(b, F.link)
        // الفروع اللي ممكن تلخبط: قدام السيارة وقريبة من فرعنا
        let rivals = br.enumerated().filter { k, x in
            k != me && abs(x.angle) <= 55 && abs(x.angle - ang) <= 62
        }
        let anyLink = aLink || br.contains { graph.has($0.d, F.link) }
        let major = graph.cls[graph.edge(a)] <= 3 && graph.cls[graph.edge(b)] <= 3
        let confusing = !rivals.isEmpty && abs(ang) <= 60 && (anyLink || abs(ang) > 12 || (major && rivals.contains { graph.cls[graph.edge($0.element.d)] <= 3 }))

        if confusing {
            let shown = br.enumerated().filter { k, x in k == me || (abs(x.angle) <= 75 && abs(x.angle - ang) <= 90) }.map(\.element)
            let idx = shown.firstIndex { $0.d == b }!
            let outs = shown.map { ($0.d, $0.angle) }
            let branches = shown.map { x in
                Branch(points: x.pts, angle: x.angle, isOurs: x.d == b, isRamp: graph.has(x.d, F.link), label: label(x.d))
            }
            let others = shown.filter { $0.d != b }
            let sameRoad = !graph.name(a).isEmpty && graph.name(a) == graph.name(b) && graph.cls[graph.edge(a)] == graph.cls[graph.edge(b)]
            let lesser = others.allSatisfy { graph.has($0.d, F.link) || graph.cls[graph.edge($0.d)] > graph.cls[graph.edge(b)] }
            let staysMain = !aLink && !bLink && abs(ang) < 25 && lesser || (!bLink && sameRoad && lesser && abs(ang) < 35)
            if staysMain { return make(.keepStraight, r, i, at, branches, silent: true, next: i + 1, heading: heading, outs: outs, ours: idx) }
            if bLink && !aLink && others.contains(where: { !graph.has($0.d, F.link) && abs($0.angle) < 30 }) && (idx == 0 || idx == shown.count - 1) {
                return make(.exit(idx == 0 ? .left : .right), r, i, at, branches, silent: false, next: i + 1, heading: heading, outs: outs, ours: idx)
            }
            return make(.fork(index: idx, count: shown.count), r, i, at, branches, silent: false, next: i + 1, heading: heading, outs: outs, ours: idx)
        }

        let m = abs(ang)
        if m < 24 { return nil }
        // منحنى طبيعي بنفس الشارع
        if m < 50 && !graph.name(a).isEmpty && graph.name(a) == graph.name(b) && !br.contains(where: { $0.d != b && abs($0.angle) < m }) { return nil }
        let reversing = graph.has(b, F.link) || (!graph.name(a).isEmpty && graph.name(a) == graph.name(b)) || abs(br[me].far) > 155
        if m > 160 || (m > 138 && reversing) { return make(.uTurn, r, i, at, [], silent: false, next: i + 1, heading: heading) }
        let side: Side = ang < 0 ? .left : .right
        let all = br.map { Branch(points: $0.pts, angle: $0.angle, isOurs: $0.d == b, isRamp: graph.has($0.d, F.link), label: label($0.d)) }
        return make(.turn(side, sharp: m > 130, slight: m < 45), r, i, at, all, silent: false, next: i + 1, heading: heading)
    }

    private func make(_ k: Maneuver.Kind, _ r: Route, _ i: Int, _ at: Double, _ br: [Branch], silent: Bool, next: Int, heading: Double? = nil, outs: [(UInt32, Double)] = [], ours: Int = 0) -> Maneuver {
        let h = heading ?? r.bearing(at: at - 13, span: 26)
        let target = r.legs[min(next, r.legs.count - 1)]
        // هل الفرع يصعد جسر بعد المفرق مباشرة؟
        var climbs = false
        if !silent, graph.has(target, F.link), !graph.has(r.legs[i], F.bridge) {
            var j = next
            while j < r.legs.count, r.legStart[j] - at < 380 {
                if graph.has(r.legs[j], F.bridge) { climbs = true; break }
                if j > next, !graph.has(r.legs[j], F.link) { break }
                j += 1
            }
        }
        var toward = "", road = ""
        var j = next
        while j < r.legs.count, r.legStart[j] - at < 2500 {
            let d = r.legs[j]
            if toward.isEmpty, j == next || graph.has(d, F.link), r.legStart[j] - at < 60 { toward = graph.destination(d) }
            if !graph.has(d, F.link) {
                road = graph.name(d).isEmpty ? (graph.ref(d).isEmpty ? "" : "طريق \(graph.ref(d))") : graph.name(d)
                break
            }
            if road.isEmpty, j == next, !graph.name(d).isEmpty { road = graph.name(d); break }
            j += 1
        }
        let side: Side
        switch k {
        case .fork(let i, let n): side = i == 0 ? .left : (i == n - 1 ? .right : .straight)
        case .exit(let s), .turn(let s, _, _): side = s
        case .uTurn: side = .left
        default: side = .straight
        }
        return Maneuver(kind: k, at: at, coord: r.coord(at: at), heading: h, branches: br, lanes: lanes(r.legs[i], side, uTurn: k == .uTurn, outs: outs, ours: ours),
                        silent: silent, climbsBridge: climbs, toward: toward, road: road)
    }

    private func label(_ d: UInt32) -> String {
        let t = graph.destination(d)
        return t.isEmpty ? graph.name(d) : t
    }

    /// حارات الاتجاه: two-way معناه العدد للاتجاهين
    private func laneCount(_ d: UInt32) -> Int {
        let n = Int(graph.lanes[graph.edge(d)])
        return graph.has(d, F.fwd) && graph.has(d, F.bwd) ? n / 2 : n
    }

    private func lanes(_ d: UInt32, _ side: Side, uTurn: Bool, outs: [(UInt32, Double)] = [], ours: Int = 0) -> [Lane] {
        let s = graph.turnLanes(d)
        guard s.contains("|") || s.contains(";") else {
            guard outs.count >= 2 else { return [] }
            return Lane.infer(incoming: laneCount(d), counts: outs.map { laneCount($0.0) }, angles: outs.map(\.1),
                              ramps: outs.map { graph.has($0.0, F.link) }, ours: ours)
        }
        let want: Set<String>
        switch side {
        case .left: want = uTurn ? ["reverse", "left"] : ["left", "slight_left", "sharp_left"]
        case .right: want = ["right", "slight_right", "sharp_right"]
        case .straight: want = ["through"]
        }
        let l = s.components(separatedBy: "|").map { part -> Lane in
            let t = part.components(separatedBy: ";").map { $0.isEmpty || $0 == "none" ? "through" : $0 }
            return Lane(directions: t, isOurs: t.contains { want.contains($0) })
        }
        return l.contains(where: \.isOurs) && l.contains(where: { !$0.isOurs }) ? l : []
    }

    /// يكمل الفرع على أقرب امتداد مستقيم
    func walk(_ start: UInt32, _ meters: Double) -> [Coord] {
        var d = start, pts = graph.shape(d), len = Geo.length(pts), seen: Set<UInt32> = [d]
        while len < meters {
            let b = graph.endBearing(d)
            let next = graph.leaving(graph.head(d)).filter { $0 != d ^ 1 && !seen.contains($0) }
                .min { abs(Geo.turn(from: b, to: graph.startBearing($0))) < abs(Geo.turn(from: b, to: graph.startBearing($1))) }
            guard let n = next, abs(Geo.turn(from: b, to: graph.startBearing(n))) < 60 else { break }
            let s = graph.shape(n)
            pts.append(contentsOf: s.dropFirst()); len += Geo.length(s)
            seen.insert(n); d = n
        }
        return Geo.prefix(pts, meters)
    }

    /// لفتين يسار متتاليتين حول الجزيرة = يوتيرن
    private func mergeUTurns(_ m: [Maneuver]) -> [Maneuver] {
        var out: [Maneuver] = [], i = 0
        while i < m.count {
            if i + 1 < m.count, case .turn(let s1, _, _) = m[i].kind, case .turn(let s2, _, _) = m[i + 1].kind, s1 == s2, m[i + 1].at - m[i].at < 45 {
                let exit = m[i + 1].branches.first(where: \.isOurs).map { Geo.bearing($0.points[0], Geo.point(on: $0.points, at: 30)) }
                if let e = exit, abs(Geo.turn(from: m[i].heading, to: e)) > 150 {
                    let a = m[i], b = m[i + 1]
                    out.append(Maneuver(kind: .uTurn, at: a.at, coord: a.coord, heading: a.heading, branches: [], lanes: a.lanes, silent: false,
                                        climbsBridge: false, toward: b.toward, road: b.road))
                    i += 2
                    continue
                }
                // لفة وحدة مرسومة على خطوتين
                if m[i + 1].at - m[i].at < 30 {
                    let a = m[i], b = m[i + 1]
                    out.append(Maneuver(kind: .turn(s1, sharp: false, slight: false), at: a.at, coord: a.coord, heading: a.heading, branches: a.branches,
                                        lanes: a.lanes, silent: false, climbsBridge: b.climbsBridge, toward: b.toward, road: b.road))
                    i += 2
                    continue
                }
            }
            out.append(m[i]); i += 1
        }
        return out
    }
}
