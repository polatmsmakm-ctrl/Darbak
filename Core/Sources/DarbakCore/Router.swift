import Foundation

struct MinHeap {
    private var keys: [Float] = [], vals: [UInt32] = []
    var isEmpty: Bool { keys.isEmpty }
    mutating func push(_ k: Float, _ v: UInt32) {
        keys.append(k); vals.append(v)
        var i = keys.count - 1
        while i > 0 {
            let p = (i - 1) >> 1
            if keys[p] <= k { break }
            keys[i] = keys[p]; vals[i] = vals[p]; i = p
        }
        keys[i] = k; vals[i] = v
    }
    mutating func pop() -> (Float, UInt32) {
        let top = (keys[0], vals[0])
        let k = keys.removeLast(), v = vals.removeLast()
        let n = keys.count
        if n > 0 {
            var i = 0
            while true {
                var c = 2 * i + 1
                if c >= n { break }
                if c + 1 < n && keys[c + 1] < keys[c] { c += 1 }
                if keys[c] >= k { break }
                keys[i] = keys[c]; vals[i] = vals[c]; i = c
            }
            keys[i] = k; vals[i] = v
        }
        return top
    }
}

public struct Route: Sendable {
    /// الحواف الموجّهة بالترتيب
    public let legs: [UInt32]
    /// موقع بداية كل حافة على المسار بالأمتار
    public let legStart: [Double]
    public let points: [Coord]
    /// المسافة التراكمية عند كل نقطة
    public let cumulative: [Double]
    public let distance: Double
    public let duration: Double
    public var maneuvers: [Maneuver] = []
    let legTime: [Double]

    public func coord(at d: Double) -> Coord {
        let i = index(at: d)
        guard i + 1 < points.count else { return points[points.count - 1] }
        let l = cumulative[i + 1] - cumulative[i]
        return l <= 0 ? points[i] : Geo.lerp(points[i], points[i + 1], (max(0, d) - cumulative[i]) / l)
    }

    /// آخر نقطة قبل المسافة d
    public func index(at d: Double) -> Int {
        var lo = 0, hi = cumulative.count - 1
        while lo < hi {
            let m = (lo + hi + 1) / 2
            if cumulative[m] <= d { lo = m } else { hi = m - 1 }
        }
        return max(0, min(lo, points.count - 2))
    }

    /// الاتجاه عند نقطة، ملطّف على مسافة قصيرة
    public func bearing(at d: Double, span: Double = 14) -> Double {
        let a = max(0, min(d, distance) - span / 2), b = min(distance, a + span)
        return Geo.bearing(coord(at: max(0, b - span)), coord(at: b))
    }

    public func slice(_ a: Double, _ b: Double) -> [Coord] {
        let a = max(0, a), b = min(distance, b)
        guard b > a else { return [coord(at: a)] }
        var out = [coord(at: a)]
        var i = index(at: a) + 1
        while i < points.count, cumulative[i] < b {
            if cumulative[i] > a { out.append(points[i]) }
            i += 1
        }
        out.append(coord(at: b))
        return out
    }

    /// أقرب موقع على المسار لنقطة
    public func offset(of p: Coord, from start: Double = 0) -> (at: Double, dist: Double) {
        var best = (at: 0.0, dist: Double.infinity)
        let k = cos(p.lat * .pi / 180)
        var i = index(at: start)
        while i + 1 < points.count {
            let a = points[i], b = points[i + 1]
            // استبعاد سريع للقطع البعيدة
            let far = max(abs(a.lat - p.lat), abs(a.lon - p.lon) * k) * Geo.mPerDeg - (cumulative[i + 1] - cumulative[i])
            if far < best.dist {
                let q = Geo.project(p, a, b)
                if q.dist < best.dist { best = (cumulative[i] + q.t * (cumulative[i + 1] - cumulative[i]), q.dist) }
            }
            i += 1
        }
        return best
    }

    /// عدد المفارق اللي لازم السايق ينتبه لها
    public var decisions: Int { maneuvers.filter { $0.isFork && !$0.silent }.count }

    public func leg(at d: Double) -> Int {
        var lo = 0, hi = legStart.count - 1
        while lo < hi {
            let m = (lo + hi + 1) / 2
            if legStart[m] <= d { lo = m } else { hi = m - 1 }
        }
        return lo
    }

    public func remainingTime(from d: Double) -> Double {
        let l = leg(at: d)
        let end = l + 1 < legStart.count ? legStart[l + 1] : distance
        let len = end - legStart[l]
        let part = len > 0 ? (end - d) / len : 0
        return legTime[(l + 1)...].reduce(0, +) + legTime[l] * min(1, max(0, part))
    }
}

public struct RouteOptions: Sendable, Equatable {
    public var avoidHighways = false
    /// أقل مفارق ومخارج حتى لو أطول شوي
    public var easy = false
    var discouraged: Set<UInt32> = []
    public init(avoidHighways: Bool = false, easy: Bool = false) { self.avoidHighways = avoidHighways; self.easy = easy }
}

public struct RouteChoice: Sendable, Identifiable {
    public enum Tag: Sendable { case fastest, easiest, other }
    public let id: Int
    public let route: Route
    public let tag: Tag
    /// الشارع الرئيسي بالمسار
    public let via: String
    public var forks: Int { route.decisions }
}

public final class Router: @unchecked Sendable {
    public let graph: RoadGraph
    public init(graph: RoadGraph) { self.graph = graph }

    public enum RouteError: Error { case noRoadNearby, noPath }

    func seconds(_ d: UInt32, _ meters: Double) -> Double {
        let e = graph.edge(d)
        return meters / (Double(max(8, graph.speed[e])) / 3.6)
    }

    private func turnCost(_ u: UInt32, _ d: UInt32, _ a: Double, choices: Int) -> Double {
        guard choices > 1 else { return d == u ^ 1 ? 25 : 0 }
        let t = abs(a) > 150 ? 18.0 : (a < -50 ? 8 : (a > 50 ? 4 : 0))
        return t + (graph.cls[graph.edge(u)] > 1 && !graph.has(u, RoadGraph.Flags.link) ? 1 : 0)
    }

    private func penalty(_ d: UInt32) -> Double { graph.has(d, RoadGraph.Flags.isPrivate) ? 6 : 1 }

    /// heading: اتجاه السيارة إذا كانت تمشي، عشان ما يبدأ المسار عكس السير.
    /// leaving: حواف المسار القديم اللي تأكدنا إن السيارة مو عليها (فوّت المخرج مثلاً)
    public func route(from a: Coord, to b: Coord, heading: Double? = nil, leaving: Set<UInt32> = [], options: RouteOptions = RouteOptions()) throws -> Route {
        guard let goal = graph.snap(b, avoidHighways: true) else { throw RouteError.noRoadNearby }
        var starts: [(snap: RoadGraph.Snap, d: UInt32, extra: Double)] = []
        let near = graph.nearby(a, radius: 45, limit: heading == nil ? 1 : 10)
        let base = near.isEmpty ? [graph.snap(a, avoidHighways: false)].compactMap { $0 } : near
        guard !base.isEmpty else { throw RouteError.noRoadNearby }
        // أقرب شارع بنفس اتجاه السيارة هو المرجع؛ الشارع الملاصق مو بديل مجاني
        let d0 = base.first { s in
            guard let h = heading else { return true }
            return [UInt32(s.edge * 2), UInt32(s.edge * 2 + 1)].contains { graph.allowed($0) && !leaving.contains($0) && abs(Geo.turn(from: h, to: bearing($0, at: s.along))) < 50 }
        }?.distance ?? base[0].distance
        for s in base {
            for d in [UInt32(s.edge * 2), UInt32(s.edge * 2 + 1)] where graph.allowed(d) {
                var extra = max(0, s.distance - d0 - 1.5) * (heading == nil ? 2 : 100)
                if leaving.contains(d) { extra += 5000 }
                if let h = heading {
                    let off = abs(Geo.turn(from: h, to: bearing(d, at: s.along)))
                    extra += off > 60 ? 90 + off : off / 3
                }
                starts.append((s, d, extra))
            }
        }
        return try search(starts, goal, moving: heading != nil, options)
    }

    /// الأسرع، والأسهل (أقل مفارق)، وبديل مختلف إذا موجود
    public func choices(from a: Coord, to b: Coord, heading: Double? = nil, options: RouteOptions = RouteOptions()) throws -> [RouteChoice] {
        let best = try route(from: a, to: b, heading: heading, options: options)
        var list: [(Route, RouteChoice.Tag)] = [(best, .fastest)]
        func add(_ r: Route?, _ tag: RouteChoice.Tag, slower: Double, shared: Double) {
            guard let r, r.duration <= best.duration * slower + 120, list.allSatisfy({ overlap(r, $0.0) < shared }) else { return }
            list.append((r, tag))
        }
        if best.decisions > 1 {
            var o = options; o.easy = true
            let easy = try? route(from: a, to: b, heading: heading, options: o)
            if let easy, easy.decisions < best.decisions { add(easy, .easiest, slower: 1.35, shared: 0.97) }
        }
        var o = options
        o.discouraged = Set(best.legs.map { $0 >> 1 })
        add(try? route(from: a, to: b, heading: heading, options: o), .other, slower: 1.35, shared: 0.75)
        return list.enumerated().map { i, x in RouteChoice(id: i, route: x.0, tag: x.1, via: mainRoad(x.0)) }
    }

    private func overlap(_ a: Route, _ b: Route) -> Double {
        let s = Set(b.legs.map { $0 >> 1 })
        var same = 0.0, all = 0.0
        for d in a.legs { let l = Double(graph.length[graph.edge(d)]); all += l; if s.contains(d >> 1) { same += l } }
        return all > 0 ? same / all : 1
    }

    private func mainRoad(_ r: Route) -> String {
        var by: [String: Double] = [:]
        for d in r.legs where !graph.name(d).isEmpty {
            by[graph.name(d), default: 0] += Double(graph.length[graph.edge(d)]) * (graph.cls[graph.edge(d)] < 3 ? 1.5 : 1)
        }
        return by.max { $0.value < $1.value }?.key ?? ""
    }

    /// اتجاه الحافة عند مسافة (المسافة محسوبة من بداية الرسم الأصلي)
    private func bearing(_ d: UInt32, at along: Double) -> Double {
        let s = graph.shape(d & ~1), l = Double(graph.length[graph.edge(d)])
        let p = Geo.point(on: s, at: max(0, along - 6)), q = Geo.point(on: s, at: min(l, along + 6))
        let h = Geo.bearing(p, q)
        return graph.reversed(d) ? (h + 180).truncatingRemainder(dividingBy: 360) : h
    }

    private func search(_ starts: [(snap: RoadGraph.Snap, d: UInt32, extra: Double)], _ goal: RoadGraph.Snap, moving: Bool, _ opt: RouteOptions) throws -> Route {
        let g = graph, states = g.edgeCount * 2
        var cost = [Float](repeating: .infinity, count: states)
        var prev = [UInt32](repeating: .max, count: states)
        var done = [Bool](repeating: false, count: states)
        var startOf: [UInt32: Int] = [:]
        var heap = MinHeap()
        let gp = goal.point, vmax = 112 / 3.6
        func h(_ n: UInt32) -> Float { Float(Geo.distance(g.nodeCoord(n), gp) / vmax) }

        var best = Float.infinity, bestPrev = UInt32.max, bestDir = UInt32.max, bestDirect = -1
        for (i, s) in starts.enumerated() {
            let len = Double(g.length[s.snap.edge]), rev = g.reversed(s.d)
            let left = rev ? s.snap.along : len - s.snap.along
            if s.snap.edge == goal.edge {
                let ahead = rev ? s.snap.along - goal.along : goal.along - s.snap.along
                if ahead >= 0 {
                    let c = Float(seconds(s.d, ahead) + s.extra)
                    if c < best { best = c; bestDir = s.d; bestPrev = .max; bestDirect = i }
                }
            }
            let c = Float(seconds(s.d, max(0, left)) * penalty(s.d) + s.extra)
            if c < cost[Int(s.d)] {
                cost[Int(s.d)] = c; startOf[s.d] = i
                heap.push(c + h(g.head(s.d)), s.d)
            }
        }

        while !heap.isEmpty {
            let (f, u) = heap.pop()
            if f >= best { break }
            if done[Int(u)] { continue }
            done[Int(u)] = true
            let cu = cost[Int(u)], v = g.head(u)
            let out = g.leaving(v)
            var options = 0
            for d in out where d != u ^ 1 && g.canTurn(u, d) { options += 1; _ = d }
            let inB = out.count > 1 ? g.endBearing(u) : 0
            // السيارة ماشية: لا نطلب منها لفة خلال ثانيتين
            var rushed = false
            if moving, let i = startOf[u] {
                let s = starts[i].snap
                rushed = (g.reversed(u) ? s.along : Double(g.length[s.edge]) - s.along) < 60
            }
            for d in out {
                if d == u ^ 1 {
                    if options > 0 { continue }
                } else if !g.canTurn(u, d) { continue }
                let a = out.count > 1 ? Geo.turn(from: inB, to: g.startBearing(d)) : 0
                var t = turnCost(u, d, a, choices: out.count)
                if rushed, abs(a) > 30 { t += 120 }
                let e = g.edge(d)
                if opt.easy, out.count > 1 {
                    if g.flags[e] & RoadGraph.Flags.link != 0 { t += 45 }
                    else if g.flags[g.edge(u)] & RoadGraph.Flags.link != 0 { t += 20 }
                }
                if e == goal.edge {
                    let part = g.reversed(d) ? Double(g.length[e]) - goal.along : goal.along
                    let c = cu + Float(t + seconds(d, part))
                    if c < best { best = c; bestPrev = u; bestDir = d; bestDirect = -1 }
                }
                if done[Int(d)] { continue }
                var k = penalty(d)
                if opt.avoidHighways, g.cls[e] <= 1 { k *= 4 }
                if !opt.discouraged.isEmpty, opt.discouraged.contains(UInt32(e)) { k *= 1.45 }
                let c = cu + Float(t + seconds(d, Double(g.length[e])) * k)
                if c < cost[Int(d)] {
                    cost[Int(d)] = c; prev[Int(d)] = u
                    startOf[d] = nil
                    heap.push(c + h(g.head(d)), d)
                }
            }
        }
        guard best.isFinite else { throw RouteError.noPath }

        var legs = [bestDir]
        var si = bestDirect
        if bestDirect < 0 {
            var u = bestPrev
            while true {
                legs.append(u)
                if let s = startOf[u] { si = s; break }
                u = prev[Int(u)]
            }
            legs.reverse()
        }
        return build(legs, starts[si].snap, goal)
    }

    /// امتداد الشارع قدام السيارة بدون وجهة (يتبع أقرب امتداد مستقيم)
    func ahead(from p: Coord, heading: Double?, meters: Double) -> Route? {
        let g = graph
        var best: (s: RoadGraph.Snap, d: UInt32, score: Double)?
        for s in g.nearby(p, radius: 40, limit: 14) {
            for d in [UInt32(s.edge * 2), UInt32(s.edge * 2 + 1)] where g.allowed(d) {
                var score = s.distance
                if let h = heading {
                    let off = abs(Geo.turn(from: h, to: bearing(d, at: s.along)))
                    if off > 50 { continue }
                    score += off / 4
                }
                if best == nil || score < best!.score { best = (s, d, score) }
            }
        }
        guard let b = best else { return nil }
        var legs = [b.d], len = g.reversed(b.d) ? b.s.along : Double(g.length[b.s.edge]) - b.s.along
        while len < meters, let u = legs.last {
            let h = g.endBearing(u), link = g.has(u, RoadGraph.Flags.link)
            let next = g.leaving(g.head(u)).filter { $0 != u ^ 1 && !legs.contains($0) }.map { d -> (UInt32, Double) in
                let a = abs(Geo.turn(from: h, to: g.startBearing(d)))
                // على الطريق الرئيسي نفترض إنك مكمّل، مو طالع بالمخرج
                return (d, a + (!link && g.has(d, RoadGraph.Flags.link) ? 25 : 0) + (g.nameIx[g.edge(d)] == g.nameIx[g.edge(u)] ? 0 : 8))
            }.min { $0.1 < $1.1 }
            guard let n = next, n.1 < 75 else { break }
            legs.append(n.0); len += Double(g.length[g.edge(n.0)])
        }
        let l = legs[legs.count - 1], e = g.edge(l), end = g.reversed(l) ? 0 : Double(g.length[e])
        return build(legs, b.s, RoadGraph.Snap(edge: e, along: end, point: g.nodeCoord(g.head(l)), distance: 0), plain: true)
    }

    private func build(_ legs: [UInt32], _ s: RoadGraph.Snap, _ goal: RoadGraph.Snap, plain: Bool = false) -> Route {
        var pts: [Coord] = [], cum: [Double] = [], starts: [Double] = [], times: [Double] = []
        var total = 0.0
        for (i, d) in legs.enumerated() {
            var line = graph.shape(d)
            let len = Geo.length(line)
            let rev = graph.reversed(d)
            var a = 0.0, b = len
            if i == 0 { a = rev ? len - s.along : s.along }
            if i == legs.count - 1 { b = rev ? len - goal.along : goal.along }
            a = min(max(0, a), len); b = min(max(a, b), len)
            if a > 0 || b < len {
                let p = Geo.prefix(line, b)
                line = [Geo.point(on: line, at: a)]
                var acc = 0.0
                for j in 1..<max(1, p.count) {
                    acc += Geo.distance(p[j - 1], p[j])
                    if acc > a { line.append(p[j]) }
                }
            }
            starts.append(total)
            let l0 = total
            for p in line {
                if let last = pts.last {
                    let l = Geo.distance(last, p)
                    if l < 0.05 { continue }
                    total += l
                }
                pts.append(p); cum.append(total)
            }
            var wait = 0.0
            if i > 0 {
                let u = legs[i - 1], n = graph.leaving(graph.head(u)).count
                wait = turnCost(u, d, n > 1 ? Geo.turn(from: graph.endBearing(u), to: graph.startBearing(d)) : 0, choices: n)
            }
            times.append(seconds(d, total - l0) + wait)
        }
        if pts.count == 1 { pts.append(pts[0]); cum.append(total) }
        // وقت واقعي: الإشارات واللفات داخل المناطق
        let duration = times.reduce(0, +)
        var r = Route(legs: legs, legStart: starts, points: pts, cumulative: cum, distance: total, duration: duration, legTime: times)
        if !plain { r.maneuvers = Guide(graph: graph).maneuvers(for: r) }
        return r
    }
}

extension Router {
    /// سرعة الشارع بالمتر/ثانية عند نقطة من المسار (لأدوات الفحص)
    public func seconds10(_ r: Route, _ d: Double) -> Double { 1 / max(0.02, seconds(r.legs[r.leg(at: d)], 1)) }
}
