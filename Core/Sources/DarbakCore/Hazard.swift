import Foundation

/// شي على الطريق لازم السايق ينتبه له: رادار، مطب، حفرة...
public struct Hazard: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Codable, CaseIterable { 
        case camera, phone, redlight, average, tunnel, mobile, likely, bump, hole, school, black, danger
        public var isCamera: Bool {
            switch self {
            case .camera, .phone, .redlight, .average, .tunnel, .mobile, .likely: return true
            default: return false
            }
        }
        public var name: String {
            switch self {
            case .camera: return "رادار سرعة"
            case .phone: return "كاميرا هاتف وحزام"
            case .redlight: return "كاميرا إشارة"
            case .average: return "كاميرا متوسط سرعة"
            case .tunnel: return "كاميرا نفق"
            case .mobile: return "رادار متنقل"
            case .likely: return "مكان رادار متنقل"
            case .bump: return "مطب"
            case .hole: return "حفرة"
            case .school: return "منطقة مدرسة"
            case .black: return "نقطة حوادث"
            case .danger: return "خطر"
            }
        }
    }
    public var coord: Coord
    public var kind: Kind
    /// حد السرعة عند الرادار، 0 = غير معروف
    public var limit: Int
    /// اتجاه السير وقت البلاغ، nil = ينطبق على الاتجاهين
    public var heading: Double?
    /// المعلن هو الشارع والمنطقة بس، والنقطة تقريبية
    public var approx: Bool?
    /// وقت البلاغ، والرادار المتنقل ينتهي بعد 4 ساعات
    public var date: Date?

    public init(coord: Coord, kind: Kind, limit: Int = 0, heading: Double? = nil, approx: Bool? = nil, date: Date? = nil) {
        self.approx = approx; self.date = date
        self.coord = coord; self.kind = kind; self.limit = limit; self.heading = heading
    }

    public static func load(tsv: String) -> [Hazard] {
        tsv.split(separator: "\n").compactMap { l in
            let f = l.split(separator: "\t")
            guard f.count >= 4, let a = Double(f[0]), let b = Double(f[1]), let k = Kind(rawValue: String(f[2])) else { return nil }
            return Hazard(coord: Coord(a, b), kind: k, limit: Int(f[3]) ?? 0, approx: f.count > 4 && f[4] == "1" ? true : nil)
        }
    }

    public var isCamera: Bool { kind.isCamera }

    public func expired(_ now: Date = Date()) -> Bool { kind == .mobile && (date.map { now.timeIntervalSince($0) > 4 * 3600 } ?? false) }

    public var name: String { kind.name }

    /// اللي على المسار فعلاً، مرتبة. الرادار على الاتجاه الثاني ما ينحسب.
    static func along(_ r: Route, _ all: [Hazard], graph: RoadGraph?) -> [(at: Double, hazard: Hazard)] {
        let pts = r.points
        guard let a = pts.map(\.lat).min(), let b = pts.map(\.lat).max(), let c = pts.map(\.lon).min(), let d = pts.map(\.lon).max() else { return [] }
        let m = 0.0004, edges = Set(r.legs.map { Int($0 >> 1) })
        var out: [(at: Double, hazard: Hazard)] = []
        for h in all where h.coord.lat > a - m && h.coord.lat < b + m && h.coord.lon > c - m && h.coord.lon < d + m {
            let o = r.offset(of: h.coord)
            let reach = h.approx == true ? 60 : (h.heading != nil ? 22.0 : (h.isCamera ? 26 : 7))
            guard o.dist <= reach else { continue }
            if let x = h.heading {
                guard abs(Geo.turn(from: x, to: r.bearing(at: o.at))) < 70 else { continue }
            } else if h.isCamera, h.approx != true, let g = graph, let near = g.nearby(h.coord, radius: 35, limit: 4).first(where: { _ in true }) {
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
    public var reach = 1.0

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
        n.reach = reach
        nav = n
        return n.update(p, speed: speed, heading: heading, accuracy: accuracy)
    }
}

extension Hazard {
    private static let words: [(Kind, [String])] = [
        (.average, ["متوسط", "average", "section", "point to point", "p2p"]), (.tunnel, ["كاميرا نفق", "tunnel"]),
        (.likely, ["مكان رادار متنقل", "possible mobile", "likely"]), (.mobile, ["متنقل", "mobile"]), (.phone, ["هاتف", "حزام", "phone", "belt"]),
        (.redlight, ["إشارة", "اشارة", "red light", "redlight", "red_light", "traffic light"]), (.bump, ["مطب", "bump", "hump"]), (.hole, ["حفرة", "pothole"]),
        (.school, ["مدرسة", "school"]), (.black, ["حوادث", "black spot", "accident"]),
    ]

    static func kind(of text: String) -> Kind {
        let n = text.lowercased()
        // «رادار سرعة شارع مدرسة كذا» يبقى رادار: النوع المكتوب صريح يغلب اسم الشارع
        if n.contains("رادار سرعة") || n.contains("speed camera") { return .camera }
        return words.first { $0.1.contains { n.contains($0) } }?.0 ?? .camera
    }

    /// يقرأ ملف رادارات عند المستخدم: GPX، أو CSV بأي ترتيب أعمدة (يدوّر على عمودين إحداثيات داخل الكويت)
    public static func parse(file text: String) -> [Hazard] {
        func make(_ a: Double, _ b: Double, _ note: String, limit: Int?) -> Hazard? {
            let (la, lo) = (28.4...30.2).contains(a) ? (a, b) : (b, a)
            guard (28.4...30.2).contains(la), (46.4...48.8).contains(lo) else { return nil }
            // رقم الطريق يجي بين قوسين: «شارع الخليج العربي (25)» مو حد سرعة
            let clean = note.replacingOccurrences(of: "\\([^)]*\\)", with: " ", options: .regularExpression)
            let k = kind(of: clean)
            let l = limit ?? clean.split { !$0.isNumber }.compactMap { Int($0) }.first { (30...140).contains($0) && $0 % 5 == 0 } ?? 0
            let near = note.contains("تقريبي") || note.lowercased().contains("approx")
            return Hazard(coord: Coord(la, lo), kind: k, limit: k.isCamera ? l : 0, approx: near ? true : nil)
        }
        if text.contains("<wpt") {
            return text.components(separatedBy: "<wpt").dropFirst().compactMap { c in
                let q = c.components(separatedBy: CharacterSet(charactersIn: "\"'"))
                func attr(_ k: String) -> Double? { q.firstIndex { $0.hasSuffix(k + "=") }.flatMap { $0 + 1 < q.count ? Double(q[$0 + 1]) : nil } }
                guard let a = attr("lat"), let b = attr("lon") else { return nil }
                return make(a, b, c.components(separatedBy: "<name>").dropFirst().first?.components(separatedBy: "</name>").first ?? "", limit: nil)
            }
        }
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let f = line.split(omittingEmptySubsequences: false, whereSeparator: { ",;\t".contains($0) }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"\u{FEFF}")) }
            let v = f.map { Double($0) ?? 0 }
            guard let i = f.indices.dropLast().first(where: { i in
                let a = v[i], b = v[i + 1]
                return ((28.4...30.2).contains(a) && (46.4...48.8).contains(b)) || ((28.4...30.2).contains(b) && (46.4...48.8).contains(a))
            }) else { return nil }
            // الأعمدة الثانية، بدون رابط الخريطة وما بعده
            var rest: [String] = []
            for (j, x) in f.enumerated() where j != i && j != i + 1 { if x.contains("http") { break }; rest.append(x) }
            let limit = rest.compactMap { Int($0) }.first { (20...140).contains($0) }
            return make(v[i], v[i + 1], rest.filter { Double($0) == nil }.joined(separator: " "), limit: limit)
        }
    }
}

/// متوسط السرعة على طريق فيه كاميرات من نقطة إلى نقطة
public struct AverageSpeed: Sendable {
    public private(set) var road = ""
    private var start = Date(), last = Date(), meters = 0.0
    public init() {}

    /// يرجع المتوسط بالكيلومتر/ساعة بعد أول 300 متر، nil إذا مو على طريق مراقب
    public mutating func update(road r: String, watched: Bool, speed: Double, now: Date = Date()) -> Int? {
        guard watched else { road = ""; return nil }
        if r != road || now.timeIntervalSince(last) > 30 { road = r; start = now; last = now; meters = 0; return nil }
        meters += speed * now.timeIntervalSince(last)
        last = now
        let t = now.timeIntervalSince(start)
        return meters > 300 && t > 5 ? Int((meters / t * 3.6).rounded()) : nil
    }
}
