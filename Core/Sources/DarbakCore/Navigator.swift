import Foundation

public struct NavSnapshot: Sendable {
    public let progress: Double
    public let point: Coord
    public let bearing: Double
    /// المفرق أو اللفة القادمة (قد تكون صامتة)
    public let next: Maneuver?
    public let distanceToNext: Double
    /// الأمر المنطوق القادم (يتجاوز الصامت)
    public let nextSpoken: Maneuver?
    public let distanceToSpoken: Double
    public let after: Maneuver?
    public let remaining: Double
    public let remainingTime: Double
    public let offRoute: Bool
    public let arrived: Bool
    public let say: String?
    /// أقرب كاميرا سرعة قدام
    public let camera: (distance: Double, limit: Int)?
}

public struct SpeedCamera: Sendable {
    public let coord: Coord
    public let limit: Int
    public init(coord: Coord, limit: Int) { self.coord = coord; self.limit = limit }

    public static func load(tsv: String) -> [SpeedCamera] {
        tsv.split(separator: "\n").compactMap { l in
            let f = l.split(separator: "\t")
            guard f.count == 3, let a = Double(f[0]), let b = Double(f[1]) else { return nil }
            return SpeedCamera(coord: Coord(a, b), limit: Int(f[2]) ?? 0)
        }
    }

    /// الكاميرات اللي على المسار، مرتبة
    static func along(_ r: Route, _ all: [SpeedCamera]) -> [(at: Double, limit: Int)] {
        var out: [(at: Double, limit: Int)] = []
        for c in all {
            let h = r.offset(of: c.coord)
            if h.dist < 24 { out.append((h.at, c.limit)) }
        }
        return out.sorted { $0.at < $1.at }
    }
}

/// يتابع السيارة على المسار ويقرر متى يتكلم ومتى يعيد الحساب.
public final class Navigator {
    public let route: Route
    public private(set) var progress = 0.0
    private var offCount = 0.0
    private var lastSaid: (k: Int, d: Double)?
    private var stage: [Int: Int] = [:]
    private var started = false

    private let cameras: [(at: Double, limit: Int)]
    private var warned = -1

    public init(route: Route, cameras: [SpeedCamera] = []) {
        self.route = route
        self.cameras = SpeedCamera.along(route, cameras)
    }

    /// speed بالمتر/ثانية، heading سالب إذا غير معروف
    public func update(_ p: Coord, speed: Double, heading: Double, accuracy: Double) -> NavSnapshot {
        let m = match(p, speed: speed, heading: heading)
        let limit = max(25, min(60, accuracy * 1.4 + 12))
        var wrong = m.dist > limit
        var weight = 1.0
        // بعد المفرق: إذا السيارة أقرب لفرع ثاني نعرف بسرعة
        if let f = route.maneuvers.last(where: { $0.at <= progress + 5 && $0.isFork }), progress - f.at < 280 {
            let alt = f.branches.filter { !$0.isOurs }.map { Geo.distance(from: p, to: $0.points) }.min() ?? .infinity
            if m.dist > 13, accuracy < 25, alt + 9 < m.dist { wrong = true; weight = 2 }
            else if m.dist > 9, accuracy < 15, alt + 6 < m.dist { wrong = true; weight = 1.5 }
        }
        if wrong { offCount += weight } else { offCount = 0; progress = m.at }
        return snapshot(speed: speed, off: offCount >= 4)
    }

    /// حواف المسار بعد آخر مفرق: السيارة طلعت منها، فلا نرجعها عليها بالغلط
    public var abandoned: Set<UInt32> {
        guard let f = route.maneuvers.last(where: { $0.at <= progress + 5 && $0.isFork }), progress - f.at < 300 else { return [] }
        let a = route.leg(at: f.at + 1)
        var out: Set<UInt32> = [], i = a
        while i < route.legs.count, route.legStart[i] < f.at + 700 { out.insert(route.legs[i]); i += 1 }
        return out
    }

    private func match(_ p: Coord, speed: Double, heading: Double) -> (at: Double, dist: Double) {
        let lo = started ? progress - 30 : 0, hi = started ? progress + max(120, speed * 8) : route.distance
        started = true
        var best = (at: progress, dist: Double.infinity), score = Double.infinity
        var i = route.index(at: max(0, lo))
        while i + 1 < route.points.count, route.cumulative[i] <= hi {
            let a = route.points[i], b = route.points[i + 1]
            let q = Geo.project(p, a, b)
            var s = q.dist
            if heading >= 0, speed > 2.5, abs(Geo.turn(from: heading, to: Geo.bearing(a, b))) > 70 { s += 40 }
            if s < score { score = s; best = (route.cumulative[i] + q.t * (route.cumulative[i + 1] - route.cumulative[i]), q.dist) }
            i += 1
        }
        return best
    }

    /// للمحاكاة: تحريك السيارة مباشرة على المسار
    public func advance(to d: Double, speed: Double) -> NavSnapshot {
        started = true; offCount = 0
        progress = min(route.distance, max(progress, d))
        return snapshot(speed: speed, off: false)
    }

    private func snapshot(speed: Double, off: Bool) -> NavSnapshot {
        let ms = route.maneuvers
        let i = ms.firstIndex { $0.at > progress + 2 }
        let k = ms.firstIndex { $0.at > progress + 2 && !$0.silent }
        let after = k.flatMap { k in ms[(k + 1)...].first { !$0.silent } }
        let dk = k.map { ms[$0].at - progress } ?? 0
        let left = route.distance - progress
        let arrived = left < 22
        var say: String?
        if !off { say = announce(k, dk, after, speed, arrived) }
        let ci = cameras.firstIndex { $0.at > progress - 5 && $0.at < progress + 1200 }
        if let ci, !off, say == nil, ci > warned, cameras[ci].at - progress < max(300, speed * 18) {
            warned = ci
            let l = cameras[ci].limit
            say = "انتبه، كاميرا سرعة قدامك" + (l > 0 ? "، الحد \(l)" : "")
        }
        return NavSnapshot(progress: progress, point: route.coord(at: progress), bearing: route.bearing(at: progress + 4),
                           next: i.map { ms[$0] }, distanceToNext: i.map { ms[$0].at - progress } ?? 0,
                           nextSpoken: k.map { ms[$0] }, distanceToSpoken: dk, after: after, remaining: left,
                           remainingTime: route.remainingTime(from: progress), offRoute: off, arrived: arrived, say: say, camera: ci.map { (max(0, cameras[$0].at - progress), cameras[$0].limit) })
    }

    private func announce(_ k: Int?, _ d: Double, _ after: Maneuver?, _ speed: Double, _ arrived: Bool) -> String? {
        if arrived {
            if stage[-1] == nil { stage[-1] = 1; return "وصلت" }
            return nil
        }
        guard let k else { return nil }
        let m = route.maneuvers[k], v = max(speed, 6)
        if m.kind == .arrive { return nil }
        let far = min(1600, max(350, v * 42)), near = min(420, max(90, v * 15)), now = min(110, max(28, v * 4.2))
        let fresh = stage[k] == nil
        let s = d <= now || (fresh && d <= now * 1.6) ? 3 : d <= near ? 2 : d <= far ? 1 : 0
        guard s > (stage[k] ?? 0) else { return nil }
        stage[k] = s
        // لا تكرر نفس الأمر بعد ثواني
        if let l = lastSaid, l.k == k, l.d - d < (s == 3 ? max(45, v * 4) : max(120, v * 8)) { return nil }
        lastSaid = (k, d)
        return Phrases.spoken(m, distance: s == 3 ? nil : d, after: after)
    }
}

public enum Phrases {
    public static func distance(_ m: Double) -> String {
        if m >= 10_000 { return "\(Int((m / 1000).rounded())) كم" }
        if m >= 950 { return String(format: "%.1f كم", m / 1000) }
        let step = m > 300 ? 50.0 : 10.0
        return "\(max(10, Int((m / step).rounded() * step))) م"
    }

    public static func spokenDistance(_ m: Double) -> String {
        if m >= 1750 { return "\(Int((m / 1000).rounded())) كيلو" }
        if m >= 1250 { return "كيلو ونص" }
        if m >= 900 { return "كيلو" }
        let step = m > 250 ? 100.0 : 50.0
        return "\(max(50, Int((m / step).rounded() * step))) متر"
    }

    public static func duration(_ s: Double) -> String {
        let m = max(1, Int((s / 60).rounded()))
        return m < 60 ? "\(m) دقيقة" : "\(m / 60) س \(m % 60) د"
    }

    public static func spoken(_ m: Maneuver, distance: Double?, after: Maneuver?) -> String {
        var s = distance.map { "بعد \(spokenDistance($0))، " } ?? ""
        s += m.text
        if m.climbsBridge { s += " واصعد الجسر" }
        if !m.detail.isEmpty { s += "، \(m.detail)" }
        if let a = after, a.at - m.at < 450 {
            s += a.kind == .arrive ? "، وبعدها توصل" : "، وبعدها \(a.text)"
        }
        return s
    }
}
