import Foundation

public struct Coord: Hashable, Codable, Sendable {
    public var lat: Double
    public var lon: Double
    public init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
}

public enum Geo {
    static let mPerDeg = 111_195.0

    /// مسافة بالأمتار (تقريب مستوٍ، دقيق داخل حدود الكويت)
    public static func distance(_ a: Coord, _ b: Coord) -> Double {
        let x = (b.lon - a.lon) * cos((a.lat + b.lat) * .pi / 360) * mPerDeg
        let y = (b.lat - a.lat) * mPerDeg
        return (x * x + y * y).squareRoot()
    }

    /// الاتجاه بالدرجات من الشمال مع عقارب الساعة
    /// نقطة على بعد distance متر باتجاه bearing درجة
    public static func destination(_ a: Coord, bearing: Double, distance: Double) -> Coord {
        let r = 6_371_000.0, d = distance / r, b = bearing * .pi / 180
        let la = a.lat * .pi / 180, lo = a.lon * .pi / 180
        let la2 = asin(sin(la) * cos(d) + cos(la) * sin(d) * cos(b))
        let lo2 = lo + atan2(sin(b) * sin(d) * cos(la), cos(d) - sin(la) * sin(la2))
        return Coord(la2 * 180 / .pi, lo2 * 180 / .pi)
    }

    public static func bearing(_ a: Coord, _ b: Coord) -> Double {
        let x = (b.lon - a.lon) * cos((a.lat + b.lat) * .pi / 360)
        let y = b.lat - a.lat
        let d = atan2(x, y) * 180 / .pi
        return d < 0 ? d + 360 : d
    }

    /// فرق الزاوية من a إلى b: موجب = يمين، سالب = يسار
    public static func turn(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    public static func lerp(_ a: Coord, _ b: Coord, _ t: Double) -> Coord {
        Coord(a.lat + (b.lat - a.lat) * t, a.lon + (b.lon - a.lon) * t)
    }

    /// أقرب نقطة على القطعة ab: (نسبة الموقع، النقطة، البعد بالأمتار)
    public static func project(_ p: Coord, _ a: Coord, _ b: Coord) -> (t: Double, point: Coord, dist: Double) {
        let k = cos(p.lat * .pi / 180)
        let ax = (a.lon - p.lon) * k, ay = a.lat - p.lat
        let bx = (b.lon - p.lon) * k, by = b.lat - p.lat
        let dx = bx - ax, dy = by - ay
        let l2 = dx * dx + dy * dy
        let t = l2 == 0 ? 0 : min(1, max(0, -(ax * dx + ay * dy) / l2))
        let q = lerp(a, b, t)
        return (t, q, distance(p, q))
    }

    public static func length(_ c: [Coord]) -> Double {
        guard c.count > 1 else { return 0 }
        var s = 0.0
        for i in 1..<c.count { s += distance(c[i - 1], c[i]) }
        return s
    }

    /// النقطة على بعد معيّن من بداية الخط
    public static func point(on c: [Coord], at d: Double) -> Coord {
        guard let first = c.first else { return Coord(0, 0) }
        if d <= 0 || c.count < 2 { return first }
        var left = d
        for i in 1..<c.count {
            let l = distance(c[i - 1], c[i])
            if left <= l, l > 0 { return lerp(c[i - 1], c[i], left / l) }
            left -= l
        }
        return c[c.count - 1]
    }

    /// قص الخط إلى طول معيّن من بدايته
    public static func prefix(_ c: [Coord], _ d: Double) -> [Coord] {
        guard c.count > 1 else { return c }
        var out = [c[0]], left = d
        for i in 1..<c.count {
            let l = distance(c[i - 1], c[i])
            if l >= left {
                if l > 0 { out.append(lerp(c[i - 1], c[i], left / l)) }
                return out
            }
            out.append(c[i]); left -= l
        }
        return out
    }

    public static func distance(from p: Coord, to line: [Coord]) -> Double {
        guard line.count > 1 else { return line.first.map { distance(p, $0) } ?? .infinity }
        var best = Double.infinity
        for i in 1..<line.count { best = min(best, project(p, line[i - 1], line[i]).dist) }
        return best
    }
}
