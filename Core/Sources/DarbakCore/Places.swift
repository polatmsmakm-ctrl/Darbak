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
    // كل كلمة مخزنة مرة وحدة، والمكان يحتفظ بأرقام كلماته
    private let vocab: [[UInt8]], vocabSound: [[UInt8]], vocabVoice: [[UInt8]], vocabArabic: [Bool]
    private let keys: [[Int32]]     // كلمات الاسم (بكل لغاته)
    private let extra: [[Int32]]    // المنطقة والتصنيف
    private let weight: [Double]
    private let nameCount: [Int]    // كم كلمة بالاسم الظاهر

    public static let kindNames: [String: String] = [
        "area": "منطقة", "block": "قطعة", "street": "شارع", "mosque": "مسجد", "fuel": "محطة بنزين", "hospital": "مستشفى",
        "clinic": "عيادة", "pharmacy": "صيدلية", "restaurant": "مطعم", "cafe": "كوفي قهوة", "school": "مدرسة", "university": "جامعة كلية",
        "bank": "بنك", "police": "مخفر شرطة", "parking": "مواقف", "mall": "مجمع مول", "market": "سوبرماركت بقالة تموينات", "coop": "جمعية تعاونية سوق مركزي coop cooperative society", "car": "سيارات كراج",
        "shop": "محل", "hotel": "فندق", "park": "حديقة", "sport": "نادي ملعب", "beach": "شاطئ بحر", "airport": "مطار", "fun": "ترفيه",
        "gov": "جهة حكومية", "place": "مكان", "pin": "موقع على الخريطة",
    ]

    public init(tsv: String) {
        var p: [Place] = [], k: [[Int32]] = [], x: [[Int32]] = [], wt: [Double] = [], nc: [Int] = []
        var ids: [[UInt8]: Int32] = [:], list: [[UInt8]] = [], known: [String: [Int32]] = [:]
        func number(_ s: String) -> [Int32] {
            if let k = known[s] { return k }
            let r = Self.words(s).map { w -> Int32 in
                if let i = ids[w] { return i }
                let i = Int32(list.count)
                ids[w] = i; list.append(w)
                return i
            }
            known[s] = r
            return r
        }
        for line in tsv.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 6, let la = Double(f[4]), let lo = Double(f[5]) else { continue }
            p.append(Place(name: f[0], english: f[1], kind: f[2], area: f[3], coord: Coord(la, lo),
                           phone: f.count > 7 && !f[7].isEmpty ? f[7] : nil, link: f.count > 8 && !f[8].isEmpty ? f[8] : nil, hours: f.count > 9 && !f[9].isEmpty ? f[9] : nil))
            let shown = number(f[0])
            nc.append(shown.count)
            k.append(shown + number(f[1]))
            x.append(number(f[3]) + number(Self.kindNames[f[2]] ?? ""))
            wt.append(f.count > 6 ? Double(f[6]) ?? 5 : 5)
        }
        places = p; keys = k; extra = x; weight = wt; nameCount = nc
        vocab = list
        vocabSound = list.map(Self.sound)
        vocabVoice = list.map(Self.voice)
        vocabArabic = list.map(Self.isArabic)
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
        let n = normalize(s)
        let t = n.contains("co") ? n.replacingOccurrences(of: "\\bco[ .-]?op\\b", with: "coop", options: .regularExpression) : n
        return t.split(separator: " ").map { w in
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
            case "ت": if n == "ش" { put("$"); i += 1 } else if n == "ز" { put("s"); i += 1 } else { put("t") }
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

    /// النطق كامل: الساكنة مثل sound، والمتحركة a / w / y. "صب واي" و"subway" يطلعون قريبين جداً
    static func voice(_ word: [UInt8]) -> [UInt8] {
        let u = Array(String(decoding: word, as: UTF8.self).unicodeScalars)
        var out: [UInt8] = [], i = 0
        func put(_ c: Character) { let b = c.asciiValue!; if out.last != b { out.append(b) } }
        while i < u.count {
            let c = u[i], n: Unicode.Scalar = i + 1 < u.count ? u[i + 1] : " "
            switch c {
            case "ا", "ع", "a", "e": if c == "e", n == "e" { put("y"); i += 1 } else if c == "e", i == u.count - 1, i > 1 { break } else { put("a") }
            case "و", "w", "u": put("w")
            case "o": if n == "o" { i += 1 }; put("w")
            case "ي", "y", "i": put("y")
            case "ه", "ح", "h": break
            default:
                // نفس تحويل الساكنة، حرف أو حرفين
                let two: Set<String> = ["ch", "sh", "kh", "ph", "تش", "تز"]
                let pair = String(String.UnicodeScalarView([c, n]))
                let take = two.contains(pair) ? 2 : (c == "c" && (n == "e" || n == "i" || n == "y") ? 2 : 1)
                let part = take == 2 ? pair : String(c)
                let s = sound(Array(part.utf8))
                for b in s where out.last != b { out.append(b) }
                if take == 2, two.contains(pair) { i += 1 }
            }
            i += 1
        }
        return out
    }

    private static func isVowel(_ c: UInt8) -> Bool { c == 97 || c == 119 || c == 121 }

    private static let swap: [Float] = {
        var t = [Float](repeating: 1.1, count: 128 * 128)
        let vowels = [97, 119, 121]
        for a in 0..<128 { for b in 0..<128 {
            if a == b { t[a * 128 + b] = 0 }
            else if vowels.contains(a), vowels.contains(b) { t[a * 128 + b] = 0.2 }
            else if vowels.contains(a) || vowels.contains(b) { t[a * 128 + b] = 1.2 }
        } }
        for (m, n) in [("k", "j"), ("b", "f"), ("t", "d"), ("s", "$"), ("x", "k"), ("s", "t")] as [(Character, Character)] {
            let x = Int(m.asciiValue!), y = Int(n.asciiValue!)
            t[x * 128 + y] = 0.6; t[y * 128 + x] = 0.6
        }
        return t
    }()

    /// كم يختلف النطقين: الحرف المتحرك الناقص رخيص، والساكن المختلف غالي
    static func distance(_ a: [UInt8], _ b: [UInt8], limit: Double) -> Double {
        let n = a.count, m = b.count
        if n == 0 || m == 0 || m > 30 || n > 30 { return .infinity }
        let lim = Float(limit)
        let r: Float = swap.withUnsafeBufferPointer { t in
            withUnsafeTemporaryAllocation(of: Float.self, capacity: m + 1) { row in
                row[0] = 0
                for j in 1...m { row[j] = row[j - 1] + (isVowel(b[j - 1]) ? 0.25 : 1) }
                for i in 1...n {
                    var diag = row[0], low = Float.infinity
                    let x = a[i - 1], del: Float = isVowel(x) ? 0.25 : 1
                    row[0] += del
                    for j in 1...m {
                        let y = b[j - 1]
                        let v = min(diag + t[Int(x & 127) * 128 + Int(y & 127)], min(row[j] + del, row[j - 1] + (isVowel(y) ? 0.25 : 1)))
                        diag = row[j]
                        row[j] = v
                        if v < low { low = v }
                    }
                    if low > lim { return .infinity }
                }
                return row[m]
            }
        }
        return Double(r)
    }

    /// أقصى اختلاف نقبله حسب طول الكلمة
    private static func tolerance(_ v: [UInt8]) -> Double {
        let c = v.filter { !isVowel($0) }.count
        return c >= 5 ? 1.4 : (c == 4 ? 1.1 : (c == 3 ? 0.8 : (v.count >= 4 ? 0.55 : (v.count == 3 ? 0.3 : (v.count == 2 && c == 1 ? 0.26 : 0)))))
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
        if qs.count > 1 {
            let filler = Set(["al", "el", "the", "ال", "in", "في"].map { Array($0.utf8) })
            let kept = qs.filter { !filler.contains($0) }
            if !kept.isEmpty { qs = kept }
        }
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
        let n = vocab.count
        /// درجة كل كلمة بالقاموس مقابل كلمة البحث: (بالاسم، بالمنطقة)
        func grade(_ q: [UInt8]) -> (name: [Float], area: [Float]) {
            var name = [Float](repeating: 0, count: n), area = name
            let sq = Self.sound(q), vq = Self.voice(q), ar = Self.isArabic(q)
            let tol = qs.count == 1 && vq.count < 3 ? 0 : Self.tolerance(vq)
            for i in 0..<n {
                let w = vocab[i]
                if w.count >= q.count, w.starts(with: q) {
                    let full = w.count == q.count
                    name[i] = full ? 10 : 6
                    area[i] = full ? 4 : 2
                    continue
                }
                let v = vocabVoice[i]
                if tol > 0, !v.isEmpty, abs(v.count - vq.count) <= 4 {
                    let d = Self.distance(vq, v, limit: tol)
                    if d <= tol {
                        name[i] = Float((vocabArabic[i] != ar ? 8 : 6) - d * 3)
                        area[i] = Float(3 - d)
                        continue
                    }
                }
                if sq.count >= 3, vocabSound[i].count > sq.count, vocabSound[i].starts(with: sq) { name[i] = 3; area[i] = 1 }
            }
            return (name, area)
        }
        let grades = qs.map(grade)
        let unitIx = pairs.map { p in (vocab.firstIndex(of: p.0).map(Int32.init) ?? -1, vocab.indices.map { vocab[$0].starts(with: p.1) && (vocab[$0].count == p.1.count || vocab[$0][p.1.count] > 57) }) }
        func adjacent(_ w: [Int32], _ u: (Int32, [Bool])) -> Bool {
            guard w.count > 1 else { return false }
            for i in 1..<w.count where w[i - 1] == u.0 && u.1[Int(w[i])] { return true }
            return false
        }
        // "صب واي" مقابل Subway، و"صبواي" مقابل "صب واي": نقارن الكلام ملصوق
        let glued = qs.isEmpty || qs.count > 3 ? [] : Self.voice(Array(qs.joined())), gluedTol = Self.tolerance(glued) * 0.7
        let useGlue = glued.count >= 4 && gluedTol > 0 && pairs.isEmpty
        var single = [Float](repeating: .infinity, count: useGlue && qs.count > 1 ? n : 0)
        for i in single.indices where abs(vocabVoice[i].count - glued.count) <= 3 { single[i] = Float(Self.distance(glued, vocabVoice[i], limit: gluedTol)) }
        let first = glued.first { !Self.isVowel($0) } ?? 0

        var hits: [(Double, Int)] = []
        for i in places.indices {
            var score = 0.0, ok = true
            let k = keys[i], x = extra[i]
            for u in unitIx {
                if adjacent(k, u) { score += 14 } else if adjacent(x, u) { score += 6 } else { ok = false; break }
            }
            guard ok else { continue }
            var order: [Int] = []
            for g in grades {
                var best: Float = 0, at = -1
                for (j, w) in k.enumerated() { let v = g.name[Int(w)]; if v > 0, v + (j == 0 ? 2 : 0) > best { best = v + (j == 0 ? 2 : 0); at = j } }
                order.append(at)
                if best == 0 { for w in x { best = max(best, g.area[Int(w)]) } }
                if best == 0 { ok = false; break }
                score += Double(best)
            }
            if !ok {
                guard useGlue else { continue }
                var best = Double.infinity
                if qs.count > 1 { for w in k { best = min(best, Double(single[Int(w)])) } }
                if best > gluedTol, k.count > 1 {
                    for j in 1..<k.count {
                        let a = vocabVoice[Int(k[j - 1])], b = vocabVoice[Int(k[j])]
                        guard abs(a.count + b.count - glued.count) <= 3, a.first(where: { !Self.isVowel($0) }) == first else { continue }
                        best = min(best, Self.distance(glued, a + b, limit: gluedTol))
                    }
                }
                guard best <= gluedTol else { continue }
                score = 8 - best * 3
            }
            // الكلمات بنفس ترتيب البحث وورا بعض: «غرب عبدالله المبارك» أقرب من «مبارك العبدالله غرب»
            // كلمة البحث هي نوع المكان نفسه (coop، جمعية، صيدلية...)
            if ok { for g in grades where x.contains(where: { g.name[Int($0)] >= 10 }) { score += 2; break } }
            if ok, order.count > 1, !order.contains(-1), zip(order, order.dropFirst()).allSatisfy({ $1 == $0 + 1 }) { score += 3 }
            let spare = nameCount[i] - qs.count - pairs.count * 2
            score += spare <= 0 ? 1 : -min(2, Double(spare) * 0.5)
            score += weight[i] * 0.2
            switch places[i].kind {
            case "coop": score += 1
            case "area": score += 5
            case "block": score += 1.5
            case "mall", "hospital", "airport", "university": score += 2.5
            case "street": score -= 1
            default: break
            }
            if let n = near { score -= min(["mall", "hospital", "airport", "university", "area"].contains(places[i].kind) ? 1.5 : 5, Geo.distance(n, places[i].coord) / 6000) }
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
