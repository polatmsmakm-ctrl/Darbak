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
    /// أقرب رادار أو مطب قدام
    public let hazard: (distance: Double, hazard: Hazard)?
    /// حد السرعة للشارع الحالي، والتقديري يكون exact = false
    public let limit: (value: Int, exact: Bool)
    public let road: String
    /// رادار مرّ عليه السايق توّه، عشان نسأله: للحين موجود؟
    public let passed: Hazard?
    /// الشي اللي ننبه عليه بهاللحظة بالذات (للنغمة والاهتزاز)، ومعه هل السرعة فوق حده
    public let alert: (hazard: Hazard, over: Bool)?
}

/// يتابع السيارة على المسار ويقرر متى يتكلم ومتى يعيد الحساب.
public final class Navigator {
    public let route: Route
    public private(set) var progress = 0.0
    private var offCount = 0.0
    private var lastSaid: (k: Int, d: Double)?
    private var stage: [Int: Int] = [:]
    private var started = false

    private let hazards: [(at: Double, hazard: Hazard)]
    private let graph: RoadGraph?
    private let averageRoads: Set<String>
    private let free: Bool
    private var warned: Set<Hazard> = []
    private var reminded: Set<Hazard> = []
    private var calmUntil = -1.0
    private var lastAverage = ""
    /// مسافة أول تنبيه للرادار بالكيلو: 0.5 أو 1 أو 1.5
    public var reach = 1.0

    /// free: سواقة بدون وجهة، فلا أوامر لف ولا وصول. after: الملاح السابق عشان ما نكرر التنبيه
    public init(route: Route, hazards: [Hazard] = [], graph: RoadGraph? = nil, averageRoads: Set<String> = [], free: Bool = false, after: Navigator? = nil) {
        self.route = route
        self.hazards = Hazard.along(route, hazards, graph: graph)
        self.graph = graph
        self.averageRoads = averageRoads
        self.free = free
        warned = after?.warned ?? []
        reminded = after?.reminded ?? []
        lastAverage = after?.lastAverage ?? ""
    }

    /// يكمل من مكان الملاح السابق على نفس المسار
    public func resume(_ o: Navigator) {
        progress = o.progress; started = o.started; stage = o.stage; lastSaid = o.lastSaid; offCount = o.offCount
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
        let arrived = !free && left < 22
        var say: String?, alert: (hazard: Hazard, over: Bool)?
        if !off, !free { say = announce(k, dk, after, speed, arrived) }
        let d = route.legs[route.leg(at: progress)]
        let road = graph?.name(d) ?? "", limit: (value: Int, exact: Bool) = graph?.limit(d) ?? (0, false)
        let hi = hazards.first { $0.at > progress - 4 && $0.at < progress + ($0.hazard.isCamera ? 1000 * reach + 60 : 350) }
        if !off, say == nil {
            if let w = warn(speed, road: limit) { say = w.text; alert = (w.hazard, w.hazard.isCamera && (w.hazard.limit > 0 ? speed * 3.6 > Double(w.hazard.limit) + 3 : limit.exact && speed * 3.6 > Double(limit.value) + 3)) }
            else { say = average(road) }
        }
        return NavSnapshot(progress: progress, point: route.coord(at: progress), bearing: route.bearing(at: progress + 4),
                           next: i.map { ms[$0] }, distanceToNext: i.map { ms[$0].at - progress } ?? 0,
                           nextSpoken: k.map { ms[$0] }, distanceToSpoken: dk, after: after, remaining: left,
                           remainingTime: route.remainingTime(from: progress), offRoute: off, arrived: arrived, say: say, hazard: hi.map { (max(0, $0.at - progress), $0.hazard) }, limit: limit, road: road,
                           passed: hazards.last { $0.at <= progress && $0.at > progress - 250 && $0.hazard.isCamera }?.hazard, alert: alert)
    }

    private func warn(_ speed: Double, road: (value: Int, exact: Bool)) -> (text: String, hazard: Hazard)? {
        for (at, h) in hazards where at > progress && (!warned.contains(h) || h.isCamera) {
            let d = at - progress
            if h.isCamera {
                // أول تنبيه قبل كيلو (أو حسب الإعداد)، وتذكير قبل 300 متر إذا للحين مسرع
                if warned.contains(h) || d > 1000 * reach {
                    let l = h.limit > 0 ? h.limit : (road.exact ? road.value : 0)
                    if !reminded.contains(h), d < 300, l > 0, speed * 3.6 > Double(l) + 3 {
                        reminded.insert(h)
                        return ("خفف سرعتك، \(h.name) بعد \(Phrases.spokenDistance(d))", h)
                    }
                    continue
                }
                warned.insert(h)
                let l = h.limit > 0 ? "، الحد \(h.limit)" : ""
                let fast = h.limit > 0 && speed * 3.6 > Double(h.limit) + 3 ? "، خفف سرعتك" : ""
                return (h.approx == true ? "انتبه، \(h.name) بهالمنطقة" : "\(h.name) بعد \(Phrases.spokenDistance(d))\(l)\(fast)", h)
            }
            guard d < max(55, speed * 6) else { continue }
            warned.insert(h)
            // مطبات ورا بعض: تنبيه واحد يكفي، وبالسرعة البطيئة ما يحتاج
            defer { calmUntil = at + 120 }
            if speed < 5.5 || at < calmUntil { continue }
            let more = hazards.contains { $0.at > at && $0.at < at + 120 && $0.hazard.kind == h.kind }
            return (h.kind == .bump ? (more ? "مطبات قدامك" : "مطب قدامك") : "\(h.name) قدامك، انتبه", h)
        }
        return nil
    }

    private func average(_ road: String) -> String? {
        guard averageRoads.contains(road), road != lastAverage else { return nil }
        lastAverage = road
        return "انتبه، \(road) فيه كاميرات تحسب متوسط سرعتك بين نقطتين"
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
