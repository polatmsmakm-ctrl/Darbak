import Foundation

/// وقت الشروق والمغرب (معادلات NOAA المختصرة، دقتها دقيقة أو ثنتين)
public enum Sun {
    /// يرجع (الشروق، المغرب) لليوم اللي فيه date، أو nil بالمناطق القطبية
    public static func times(on date: Date, at c: Coord) -> (rise: Date, set: Date)? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let day = cal.startOfDay(for: date)
        let n = Double(cal.ordinality(of: .day, in: .year, for: date) ?? 1)
        let g = 2 * Double.pi / 365 * (n - 1)
        let eq = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g) - 0.014615 * cos(2 * g) - 0.040849 * sin(2 * g))
        let decl = 0.006918 - 0.399912 * cos(g) + 0.070257 * sin(g) - 0.006758 * cos(2 * g) + 0.000907 * sin(2 * g) - 0.002697 * cos(3 * g) + 0.00148 * sin(3 * g)
        let lat = c.lat * .pi / 180
        let x = cos(90.833 * .pi / 180) / (cos(lat) * cos(decl)) - tan(lat) * tan(decl)
        guard abs(x) <= 1 else { return nil }
        let ha = acos(x) * 180 / .pi
        let rise = 720 - 4 * (c.lon + ha) - eq, set = 720 - 4 * (c.lon - ha) - eq   // دقائق UTC
        return (day.addingTimeInterval(rise * 60), day.addingTimeInterval(set * 60))
    }

    /// ليل = بعد المغرب أو قبل الشروق
    public static func isNight(_ date: Date = Date(), at c: Coord = Coord(29.37, 47.98)) -> Bool {
        guard let t = times(on: date, at: c) else { return false }
        return date < t.rise || date > t.set
    }
}

/// ترميز خط بطريقة قوقل (مختصر للإرسال)، مع تبسيط النقاط
public enum Polyline {
    public static func encode(_ pts: [Coord]) -> String {
        var out = "", pl = 0, pn = 0
        func put(_ v: Int) {
            var x = v < 0 ? ~(v << 1) : v << 1
            while x >= 0x20 { out.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (x & 0x1f)) + 63))); x >>= 5 }
            out.unicodeScalars.append(UnicodeScalar(UInt8(x + 63)))
        }
        for p in pts {
            let la = Int((p.lat * 1e5).rounded()), lo = Int((p.lon * 1e5).rounded())
            put(la - pl); put(lo - pn)
            pl = la; pn = lo
        }
        return out
    }

    /// Douglas–Peucker: يشيل النقاط اللي أقرب من tolerance متر للخط
    public static func simplify(_ pts: [Coord], tolerance: Double) -> [Coord] {
        guard pts.count > 2 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true; keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            var best = 0.0, at = a
            for i in (a + 1)..<b {
                let d = Geo.project(pts[i], pts[a], pts[b]).dist
                if d > best { best = d; at = i }
            }
            if best > tolerance { keep[at] = true; stack.append((a, at)); stack.append((at, b)) }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }
}
