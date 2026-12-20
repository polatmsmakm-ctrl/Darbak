import Foundation

/// يفهم الصيغ الشائعة لأوقات الدوام في OpenStreetMap مثل "Sa-Th 08:00-22:00; Fr 13:00-23:00"
public struct OpeningHours: Sendable {
    /// لكل يوم (0 = الأحد): فترات بالدقائق، وممكن تتعدى 1440 إذا بعد نص الليل
    let days: [[(Int, Int)]]
    let always: Bool
    private static let names = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]

    public init?(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t == "24/7" { always = true; days = []; return }
        always = false
        var d = [[(Int, Int)]](repeating: [], count: 7), any = false
        for rule in t.components(separatedBy: CharacterSet(charactersIn: ";")) {
            let parts = rule.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ", ", with: ",").split(separator: " ").map(String.init)
            guard !parts.isEmpty else { continue }
            var which = Set(0..<7), rest = parts
            if let f = parts.first, f.first!.isLetter, f != "off", f != "closed" {
                var set = Set<Int>()
                for piece in f.split(separator: ",") where piece != "PH" && piece != "SH" {
                    let e = piece.split(separator: "-").map(String.init)
                    guard let a = Self.names.firstIndex(of: e[0]) else { return nil }
                    if e.count == 2 {
                        guard let b = Self.names.firstIndex(of: e[1]) else { return nil }
                        var i = a
                        while true { set.insert(i); if i == b { break }; i = (i + 1) % 7 }
                    } else { set.insert(a) }
                }
                which = set
                rest = Array(parts.dropFirst())
            }
            guard let times = rest.first else { return nil }
            var spans: [(Int, Int)] = []
            if times != "off" && times != "closed" {
                for x in times.split(separator: ",") {
                    let e = x.split(separator: "-").map(String.init)
                    guard e.count == 2, let a = Self.minutes(e[0]), var b = Self.minutes(e[1]) else { return nil }
                    if b <= a { b += 1440 }
                    spans.append((a, b))
                }
            }
            for i in which { d[i] = spans }
            any = true
        }
        guard any else { return nil }
        days = d
    }

    private static func minutes(_ s: String) -> Int? {
        let p = s.split(separator: ":").compactMap { Int($0) }
        return p.count == 2 && p[0] <= 30 && p[1] < 60 ? p[0] * 60 + p[1] : nil
    }

    static func clock(_ m: Int) -> String {
        let h = (m / 60) % 24, x = m % 60, h12 = h % 12 == 0 ? 12 : h % 12
        return (x == 0 ? "\(h12)" : String(format: "%d:%02d", h12, x)) + (h < 12 ? " ص" : " م")
    }

    /// weekday: 0 = الأحد، minute: دقائق من بداية اليوم
    public func status(weekday: Int, minute: Int) -> (open: Bool, text: String) {
        if always { return (true, "مفتوح 24 ساعة") }
        for (a, b) in days[(weekday + 6) % 7] where b > 1440 && minute < b - 1440 && minute >= a - 1440 { return (true, "مفتوح، يسكّر \(Self.clock(b))") }
        for (a, b) in days[weekday] where minute >= a && minute < b { return (true, b - a >= 1440 ? "مفتوح 24 ساعة" : "مفتوح، يسكّر \(Self.clock(b))") }
        if let n = days[weekday].map(\.0).filter({ $0 > minute }).min() { return (false, "مسكّر، يفتح \(Self.clock(n))") }
        let ar = ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"]
        for k in 1...7 {
            let w = (weekday + k) % 7
            if let n = days[w].map(\.0).min() { return (false, "مسكّر، يفتح \(k == 1 ? "باجر" : ar[w]) \(Self.clock(n))") }
        }
        return (false, "مسكّر")
    }

    public func status(at date: Date = Date(), calendar: Calendar = .current) -> (open: Bool, text: String) {
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        return status(weekday: (c.weekday ?? 1) - 1, minute: (c.hour ?? 0) * 60 + (c.minute ?? 0))
    }
}
