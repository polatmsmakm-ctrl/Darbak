import Foundation

public struct Place: Identifiable, Hashable, Codable, Sendable {
    public var id: String { "\(name)|\(coord.lat)|\(coord.lon)" }
    public var name: String
    public var english: String
    public var kind: String
    public var area: String
    public var coord: Coord
    public var phone: String?
    public var link: String?
    public var hours: String?
    public init(name: String, english: String = "", kind: String, area: String = "", coord: Coord, phone: String? = nil, link: String? = nil, hours: String? = nil) {
        self.phone = phone; self.link = link; self.hours = hours
        self.name = name; self.english = english; self.kind = kind; self.area = area; self.coord = coord
    }
}

public final class PlaceIndex: @unchecked Sendable {
    public let places: [Place]
    private let keys: [[[UInt8]]]   // كلمات الاسم
    private let sounds: [[[UInt8]]] // هيكل نطق الاسم، يربط "ستاربكس" بـ Starbucks
    private let weight: [Double]
    private let extra: [[[UInt8]]]  // المنطقة والإنجليزي والتصنيف

    public static let kindNames: [String: String] = [
        "area": "منطقة", "block": "قطعة", "street": "شارع", "mosque": "مسجد", "fuel": "محطة بنزين", "hospital": "مستشفى",
        "clinic": "عيادة", "pharmacy": "صيدلية", "restaurant": "مطعم", "cafe": "كوفي قهوة", "school": "مدرسة", "university": "جامعة كلية",
        "bank": "بنك", "police": "مخفر شرطة", "parking": "مواقف", "mall": "مجمع مول", "market": "سوبرماركت بقالة تموينات", "coop": "جمعية تعاونية سوق مركزي", "car": "سيارات كراج",
        "shop": "محل", "hotel": "فندق", "park": "حديقة", "sport": "نادي ملعب", "beach": "شاطئ بحر", "airport": "مطار", "fun": "ترفيه",
        "gov": "جهة حكومية", "place": "مكان", "pin": "موقع على الخريطة",
    ]

    public init(tsv: String) {
        var p: [Place] = [], k: [[[UInt8]]] = [], x: [[[UInt8]]] = [], s: [[[UInt8]]] = [], wt: [Double] = []
        for line in tsv.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 6, let la = Double(f[4]), let lo = Double(f[5]) else { continue }
            p.append(Place(name: f[0], english: f[1], kind: f[2], area: f[3], coord: Coord(la, lo),
                           phone: f.count > 7 && !f[7].isEmpty ? f[7] : nil, link: f.count > 8 && !f[8].isEmpty ? f[8] : nil, hours: f.count > 9 && !f[9].isEmpty ? f[9] : nil))
            let w = Self.words(f[0]) + Self.words(f[1])
            k.append(w)
            s.append(w.map(Self.sound))
            wt.append(f.count > 6 ? Double(f[6]) ?? 5 : 5)
            x.append(Self.words(f[3]) + Self.words(Self.kindNames[f[2]] ?? ""))
        }
        places = p; keys = k; extra = x; sounds = s; weight = wt
    }

    /// توحيد الكتابة العربية: الهمزات والتاء المربوطة والتشكيل و"ال" التعريف
    public static func normalize(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.lowercased().unicodeScalars {
            switch u.value {
            case 0x64B...0x65F, 0x670, 0x640, 0x200E, 0x200F: continue
            case 0x622, 0x623, 0x625, 0x671: out.append("ا")
            case 0x629: out.append("ه")
            case 0x649, 0x626: out.append("ي")
            case 0x624: out.append("و")
            case 0x660...0x669: out.append(Unicode.Scalar(u.value - 0x660 + 48)!)
            default: out.append(CharacterSet.alphanumerics.contains(u) ? u : " ")
            }
        }
        return String(out)
    }

    /// "ق7 ش3" -> "قطعة 7 شارع 3"
    static func expandAddress(_ q: String) -> String {
        var out: [String] = []
        for w in normalize(q).split(separator: " ").map(String.init) {
            if let f = w.first, f == "ق" || f == "ش" || f == "ج", w.count > 1, w.dropFirst().allSatisfy(\.isNumber) {
                out += [f == "ق" ? "قطعه" : (f == "ش" ? "شارع" : "جاده"), String(w.dropFirst())]
            } else if w == "ق" { out.append("قطعه") } else if w == "ش" { out.append("شارع") } else { out.append(w) }
        }
        return out.joined(separator: " ")
    }

    static func words(_ s: String) -> [[UInt8]] {
        normalize(s).split(separator: " ").map { w in
            let t = w.hasPrefix("ال") && w.count > 4 ? w.dropFirst(2) : w
            return Array(t.utf8)
        }
    }

    /// الحروف الساكنة بصوت موحّد بين العربي والإنجليزي: ستاربكس = starbucks = strbks
    static func sound(_ word: [UInt8]) -> [UInt8] {
        let u = Array(String(decoding: word, as: UTF8.self).unicodeScalars)
        var out: [UInt8] = [], i = 0
        func put(_ c: Character) {
            let b = c.asciiValue!
            if out.last != b { out.append(b) }
        }
        while i < u.count {
            let c = u[i], n: Unicode.Scalar = i + 1 < u.count ? u[i + 1] : " "
            i += 1
            switch c {
            case "ب", "پ", "b": put("b")
            case "p": if n == "h" { put("f"); i += 1 } else { put("b") }
            case "ت": if n == "ش" { put("$"); i += 1 } else { put("t") }
            case "ط", "t": put("t")
            case "ج", "غ", "گ", "g", "j": put("j")
            case "ك", "ق", "q": put("k")
            case "k": if n == "h" { put("x"); i += 1 } else { put("k") }
            case "c":
                if n == "h" { put("$"); i += 1 } else if n == "e" || n == "i" || n == "y" { put("s") } else { put("k") }
            case "ف", "ڤ", "f", "v": put("f")
            case "د", "ض", "ذ", "d": put("d")
            case "س", "ص", "ز", "ظ", "ث", "z": put("s")
            case "s": if n == "h" { put("$"); i += 1 } else { put("s") }
            case "ش": put("$")
            case "خ": put("x")
            case "x": put("k"); put("s")
            case "ر", "r": put("r")
            case "ل", "l": put("l")
            case "م", "m": put("m")
            case "ن", "n": put("n")
            case "0"..."9": out.append(UInt8(c.value))
            default: break
            }
        }
        return out
    }

    private static func isArabic(_ w: [UInt8]) -> Bool { (w.first ?? 0) >= 0xD8 }

    public static func parseCoordinate(_ s: String) -> Coord? {
        let n = s.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
        guard n.count == 2, (28.4...30.2).contains(n[0]), (46.4...48.8).contains(n[1]) else { return nil }
        return Coord(n[0], n[1])
    }

    public func search(_ q: String, near: Coord?, limit: Int = 30) -> [Place] {
        if let c = Self.parseCoordinate(q) { return [Place(name: "إحداثيات", kind: "pin", coord: c)] }
        var qs = Self.words(Self.expandAddress(q))
        guard !qs.isEmpty else { return [] }
        // "قطعة 7" و"شارع 3" لازم الرقم يلزق بكلمته
        var pairs: [([UInt8], [UInt8])] = []
        var i = 0
        while i + 1 < qs.count {
            if Self.unitWords.contains(qs[i]), qs[i + 1].allSatisfy({ $0 >= 48 && $0 <= 57 }) {
                pairs.append((qs[i], qs[i + 1]))
                qs.removeSubrange(i...(i + 1))
            } else { i += 1 }
        }
        let hits = match(qs, pairs, near, limit)
        // الشارع مو موجود بالبيانات؟ نرجع القطعة نفسها
        let street = Array("شارع".utf8)
        if hits.isEmpty, pairs.count > 1, pairs.contains(where: { $0.0 == street }) {
            return match(qs, pairs.filter { $0.0 != street }, near, limit)
        }
        return hits
    }

    private static let unitWords: Set<[UInt8]> = Set(["قطعه", "شارع", "جاده"].map { Array($0.utf8) })

    private func match(_ qs: [[UInt8]], _ pairs: [([UInt8], [UInt8])], _ near: Coord?, _ limit: Int) -> [Place] {
        func adjacent(_ w: [[UInt8]], _ p: ([UInt8], [UInt8])) -> Bool {
            guard w.count > 1 else { return false }
            return (1..<w.count).contains { w[$0 - 1] == p.0 && w[$0].starts(with: p.1) && (w[$0].count == p.1.count || w[$0][p.1.count] > 57) }
        }
        var hits: [(Double, Int)] = []
        let qSounds = qs.map(Self.sound)
        for i in places.indices {
            var score = 0.0, ok = true
            for p in pairs {
                if adjacent(keys[i], p) { score += 14 } else if adjacent(extra[i], p) { score += 6 } else { ok = false; break }
            }
            guard ok else { continue }
            for (qi, w) in qs.enumerated() {
                var best = 0.0
                for (j, k) in keys[i].enumerated() where k.count >= w.count && k.starts(with: w) {
                    best = max(best, (k.count == w.count ? 10 : 6) + (j == 0 ? 2 : 0))
                }
                if best == 0 {
                    for k in extra[i] where k.count >= w.count && k.starts(with: w) { best = max(best, k.count == w.count ? 4 : 2) }
                }
                if best == 0, qSounds[qi].count >= 3 {
                    // نفس النطق بلغة ثانية
                    let a = Self.isArabic(w), q = qSounds[qi]
                    for (j, k) in keys[i].enumerated() where Self.isArabic(k) != a && sounds[i][j].starts(with: q) && sounds[i][j].count - q.count <= 1 {
                        best = max(best, sounds[i][j].count == q.count ? 7 : 4)
                    }
                }
                if best == 0 { ok = false; break }
                score += best
            }
            guard ok else { continue }
            score -= min(2, Double(max(0, keys[i].count - qs.count - pairs.count * 2)) * 0.5)
            score += weight[i] * 0.2
            switch places[i].kind {
            case "coop": score += 1
            case "area": score += 5
            case "block": score += 1.5
            case "mall", "hospital", "airport", "university": score += 2.5
            case "street": score -= 1
            default: break
            }
            if let n = near { score -= min(5, Geo.distance(n, places[i].coord) / 6000) }
            hits.append((score, i))
        }
        return hits.sorted { $0.0 > $1.0 }.prefix(limit).map { places[$0.1] }
    }

    public func nearest(kind: String, to c: Coord, limit: Int = 30) -> [Place] {
        places.filter { $0.kind == kind }.map { (Geo.distance($0.coord, c), $0) }.sorted { $0.0 < $1.0 }.prefix(limit).map(\.1)
    }

    /// أماكن على الطريق قدام السيارة: (المكان، موقعه على المسار، بعده عن المسار)
    public func along(_ r: Route, from d: Double, kind: String, within: Double = 400, limit: Int = 25) -> [(place: Place, at: Double, off: Double)] {
        let pts = r.points
        guard let a = pts.map(\.lat).min(), let b = pts.map(\.lat).max(), let c = pts.map(\.lon).min(), let e = pts.map(\.lon).max() else { return [] }
        let m = 0.005
        var out: [(place: Place, at: Double, off: Double)] = []
        for p in places where p.kind == kind && p.coord.lat > a - m && p.coord.lat < b + m && p.coord.lon > c - m && p.coord.lon < e + m {
            let h = r.offset(of: p.coord, from: d)
            if h.dist <= within, h.at > d + 150 { out.append((p, h.at, h.dist)) }
        }
        return Array(out.sorted { $0.at < $1.at }.prefix(limit))
    }

    /// اسم المنطقة لأقرب مكان
    public func areaName(near c: Coord) -> String {
        var best = "", bd = 2500.0
        for p in places where abs(p.coord.lat - c.lat) < 0.023 && abs(p.coord.lon - c.lon) < 0.026 {
            let d = Geo.distance(p.coord, c), n = p.kind == "area" ? p.name : p.area
            if !n.isEmpty, d < bd { bd = d; best = n }
        }
        return best
    }
}
