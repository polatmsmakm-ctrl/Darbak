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

public final class Router: @unchecked Sendable {
    public let graph: RoadGraph
    public init(graph: RoadGraph) { self.graph = graph }

    public enum RouteError: Error { case noRoadNearby, noPath }

    func seconds(_ d: UInt32, _ meters: Double) -> Double {
        let e = graph.edge(d)
        return meters / (Double(max(8, graph.speed[e])) / 3.6)
    }

    private func penalty(_ d: UInt32) -> Double { graph.has(d, RoadGraph.Flags.isPrivate) ? 6 : 1 }

    /// heading: اتجاه السيارة إذا كانت تمشي، عشان ما يبدأ المسار عكس السير.
    /// leaving: حواف المسار القديم اللي تأكدنا إن السيارة مو عليها (فوّت المخرج مثلاً)
    public func route(from a: Coord, to b: Coord, heading: Double? = nil, leaving: Set<UInt32> = []) throws -> Route {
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
        return try search(starts, goal, moving: heading != nil)
    }

    /// اتجاه الحافة عند مسافة (المسافة محسوبة من بداية الرسم الأصلي)
    private func bearing(_ d: UInt32, at along: Double) -> Double {
        let s = graph.shape(d & ~1), l = Double(graph.length[graph.edge(d)])
        let p = Geo.point(on: s, at: max(0, along - 6)), q = Geo.point(on: s, at: min(l, along + 6))
        let h = Geo.bearing(p, q)
        return graph.reversed(d) ? (h + 180).truncatingRemainder(dividingBy: 360) : h
    }

    private func search(_ starts: [(snap: RoadGraph.Snap, d: UInt32, extra: Double)], _ goal: RoadGraph.Snap, moving: Bool) throws -> Route {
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
                var t = 0.0
                if out.count > 1 {
                    let a = Geo.turn(from: inB, to: g.startBearing(d))
                    if abs(a) > 150 { t = 18 }
                    else if a < -50 { t = 8 }
                    else if a > 50 { t = 4 }
                    if rushed, abs(a) > 30 { t += 120 }
                    if g.cls[g.edge(u)] > 1 && g.flags[g.edge(u)] & RoadGraph.Flags.link == 0 { t += 1 }
                } else if d == u ^ 1 { t = 25 }
                let e = g.edge(d)
                if e == goal.edge {
                    let part = g.reversed(d) ? Double(g.length[e]) - goal.along : goal.along
                    let c = cu + Float(t + seconds(d, part))
                    if c < best { best = c; bestPrev = u; bestDir = d; bestDirect = -1 }
                }
                if done[Int(d)] { continue }
                let c = cu + Float(t + seconds(d, Double(g.length[e])) * penalty(d))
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

    private func build(_ legs: [UInt32], _ s: RoadGraph.Snap, _ goal: RoadGraph.Snap) -> Route {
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
            times.append(seconds(d, total - l0))
        }
        if pts.count == 1 { pts.append(pts[0]); cum.append(total) }
        // وقت واقعي: الإشارات واللفات داخل المناطق
        let duration = times.reduce(0, +)
        var r = Route(legs: legs, legStart: starts, points: pts, cumulative: cum, distance: total, duration: duration, legTime: times)
        r.maneuvers = Guide(graph: graph).maneuvers(for: r)
        return r
    }
}
