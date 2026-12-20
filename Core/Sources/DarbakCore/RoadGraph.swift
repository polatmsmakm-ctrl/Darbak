import Foundation

/// شبكة طرق الكويت. الحافة الموجّهة = رقم الحافة × 2 (+1 إذا بالعكس).
public final class RoadGraph: @unchecked Sendable {
    public enum LoadError: Error { case badFile }

    public struct Flags {
        static let fwd: UInt8 = 1, bwd: UInt8 = 2, link: UInt8 = 4, bridge: UInt8 = 8
        static let tunnel: UInt8 = 16, round: UInt8 = 32, isPrivate: UInt8 = 64
    }

    public let nodeCount: Int, edgeCount: Int
    let nodeLat: [Int32], nodeLon: [Int32]
    let shapeLat: [Int32], shapeLon: [Int32]
    let from: [UInt32], to: [UInt32], shapeStart: [UInt32]
    let length: [Float]
    let nameIx: [UInt32], refIx: [UInt32], destIx: [UInt32], lanesFwdIx: [UInt32], lanesBwdIx: [UInt32]
    let shapeCount: [UInt16]
    let flags: [UInt8], cls: [UInt8], speed: [UInt8], lanes: [UInt8], limits: [UInt8]
    let strings: [String]

    let outStart: [Int32], outEdges: [UInt32]
    private var usual: [UInt64: Int] = [:]
    private(set) var banned: Set<UInt64> = []
    private(set) var onlyTo: [UInt32: [UInt32]] = [:]

    // شبكة مكانية للبحث السريع عن أقرب شارع
    private let cell = 0.0025
    private var gridLat0 = 0.0, gridLon0 = 0.0, gridW = 0, gridH = 0
    private var cellStart: [Int32] = [], cellEdges: [UInt32] = []

    public convenience init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    public init(data: Data) throws {
        guard data.count > 28, data.prefix(4) == Data("DRB2".utf8) else { throw LoadError.badFile }
        var pos = 4
        func read<T>(_ n: Int, _: T.Type) throws -> [T] {
            let bytes = n * MemoryLayout<T>.stride
            guard pos + bytes <= data.count else { throw LoadError.badFile }
            let out = [T](unsafeUninitializedCapacity: n) { buf, count in
                _ = data.copyBytes(to: UnsafeMutableRawBufferPointer(buf), from: data.startIndex + pos ..< data.startIndex + pos + bytes)
                count = n
            }
            pos += bytes
            return out
        }
        let h = try read(6, UInt32.self).map(Int.init)
        let (n, e, s, strN, blobN, r) = (h[0], h[1], h[2], h[3], h[4], h[5])
        nodeCount = n; edgeCount = e
        nodeLat = try read(n, Int32.self); nodeLon = try read(n, Int32.self)
        shapeLat = try read(s, Int32.self); shapeLon = try read(s, Int32.self)
        from = try read(e, UInt32.self); to = try read(e, UInt32.self); shapeStart = try read(e, UInt32.self)
        length = try read(e, Float.self)
        nameIx = try read(e, UInt32.self); refIx = try read(e, UInt32.self); destIx = try read(e, UInt32.self)
        lanesFwdIx = try read(e, UInt32.self); lanesBwdIx = try read(e, UInt32.self)
        let rv = try read(r * 4, UInt32.self)
        let offs = try read(strN + 1, UInt32.self).map(Int.init)
        shapeCount = try read(e, UInt16.self)
        flags = try read(e, UInt8.self); cls = try read(e, UInt8.self)
        speed = try read(e, UInt8.self); lanes = try read(e, UInt8.self); limits = try read(e, UInt8.self)
        let blob = try read(blobN, UInt8.self)
        strings = (0..<strN).map { String(decoding: blob[offs[$0]..<offs[$0 + 1]], as: UTF8.self) }

        var start = [Int32](repeating: 0, count: n + 1)
        for i in 0..<e {
            if flags[i] & Flags.fwd != 0 { start[Int(from[i]) + 1] += 1 }
            if flags[i] & Flags.bwd != 0 { start[Int(to[i]) + 1] += 1 }
        }
        for i in 0..<n { start[i + 1] += start[i] }
        var fill = start
        var out = [UInt32](repeating: 0, count: Int(start[n]))
        for i in 0..<e {
            if flags[i] & Flags.fwd != 0 { let a = Int(from[i]); out[Int(fill[a])] = UInt32(i * 2); fill[a] += 1 }
            if flags[i] & Flags.bwd != 0 { let b = Int(to[i]); out[Int(fill[b])] = UInt32(i * 2 + 1); fill[b] += 1 }
        }
        outStart = start; outEdges = out

        for i in 0..<r {
            let fe = rv[i * 4], via = rv[i * 4 + 1], te = rv[i * 4 + 2], only = rv[i * 4 + 3]
            for d1 in [fe * 2, fe * 2 + 1] where head(d1) == via {
                for d2 in [te * 2, te * 2 + 1] where tail(d2) == via && allowed(d2) {
                    if only == 1 { onlyTo[d1, default: []].append(d2) }
                    else { banned.insert(UInt64(d1) << 32 | UInt64(d2)) }
                }
            }
        }
        buildGrid()
        var tally: [UInt64: [Int: Float]] = [:]
        for i in 0..<e where limits[i] > 0 && nameIx[i] != 0 && flags[i] & Flags.link == 0 {
            tally[UInt64(nameIx[i]) << 8 | UInt64(cls[i]), default: [:]][Int(limits[i]), default: 0] += length[i]
        }
        // أسماء مثل "شارع 10" تتكرر بكل منطقة، فما نعتمد إلا الغالب بوضوح وعلى الشوارع الكبيرة
        for (k, t) in tally where k & 0xFF <= 3 {
            let all = t.values.reduce(0, +), top = t.max { $0.value < $1.value }!
            if top.value / all > 0.7 { usual[k] = top.key }
        }
    }

    // MARK: خصائص الحافة الموجّهة

    @inline(__always) func edge(_ d: UInt32) -> Int { Int(d >> 1) }
    @inline(__always) func reversed(_ d: UInt32) -> Bool { d & 1 == 1 }
    @inline(__always) func tail(_ d: UInt32) -> UInt32 { reversed(d) ? to[edge(d)] : from[edge(d)] }
    @inline(__always) func head(_ d: UInt32) -> UInt32 { reversed(d) ? from[edge(d)] : to[edge(d)] }
    @inline(__always) func allowed(_ d: UInt32) -> Bool { flags[edge(d)] & (reversed(d) ? Flags.bwd : Flags.fwd) != 0 }
    @inline(__always) func has(_ d: UInt32, _ f: UInt8) -> Bool { flags[edge(d)] & f != 0 }
    @inline(__always) func leaving(_ n: UInt32) -> ArraySlice<UInt32> { outEdges[Int(outStart[Int(n)])..<Int(outStart[Int(n) + 1])] }

    public func name(_ d: UInt32) -> String { strings[Int(nameIx[edge(d)])] }
    public func ref(_ d: UInt32) -> String { strings[Int(refIx[edge(d)])] }
    public func destination(_ d: UInt32) -> String { strings[Int(destIx[edge(d)])] }
    /// حد السرعة: المسجل للشارع، أو الغالب على نفس الشارع، أو حد القانون لنوعه (الأخيرين تقديري)
    public func limit(_ d: UInt32) -> (value: Int, exact: Bool) {
        let e = edge(d)
        if limits[e] > 0 { return (Int(limits[e]), true) }
        guard flags[e] & (Flags.link | Flags.round) == 0 else { return (0, false) }
        if nameIx[e] != 0, let v = usual[UInt64(nameIx[e]) << 8 | UInt64(cls[e])] { return (v, false) }
        switch cls[e] {
        case 2, 3: return (60, false)      // طرق رئيسية مجمّعة داخل المناطق
        case 4, 6, 7: return (45, false)   // داخل المناطق السكنية
        default: return (0, false)
        }
    }
    func turnLanes(_ d: UInt32) -> String { strings[Int(reversed(d) ? lanesBwdIx[edge(d)] : lanesFwdIx[edge(d)])] }

    func nodeCoord(_ n: UInt32) -> Coord { Coord(Double(nodeLat[Int(n)]) / 1e6, Double(nodeLon[Int(n)]) / 1e6) }

    @inline(__always) func shapePoint(_ i: Int) -> Coord { Coord(Double(shapeLat[i]) / 1e6, Double(shapeLon[i]) / 1e6) }

    public func shape(_ d: UInt32) -> [Coord] {
        let e = edge(d), s = Int(shapeStart[e]), c = Int(shapeCount[e])
        let pts = (s..<(s + c)).map(shapePoint)
        return reversed(d) ? pts.reversed() : pts
    }

    /// اتجاه بداية الحافة ونهايتها (على مسافة قصيرة لتفادي تعرجات الرسم)
    func startBearing(_ d: UInt32) -> Double {
        let s = shape(d)
        return Geo.bearing(s[0], Geo.point(on: s, at: min(20, Double(length[edge(d)]))))
    }

    func endBearing(_ d: UInt32) -> Double {
        let s = Array(shape(d).reversed())
        return Geo.bearing(Geo.point(on: s, at: min(20, Double(length[edge(d)]))), s[0])
    }

    func canTurn(_ a: UInt32, _ b: UInt32) -> Bool {
        if let only = onlyTo[a], !only.contains(b) { return false }
        return banned.isEmpty || !banned.contains(UInt64(a) << 32 | UInt64(b))
    }

    // MARK: أقرب شارع

    public struct Snap: Sendable {
        public let edge: Int
        public let along: Double
        public let point: Coord
        public let distance: Double
    }

    private func cellOf(_ lat: Double, _ lon: Double) -> (Int, Int) {
        (min(gridH - 1, max(0, Int((lat - gridLat0) / cell))), min(gridW - 1, max(0, Int((lon - gridLon0) / cell))))
    }

    private func buildGrid() {
        guard let a = shapeLat.min(), let b = shapeLat.max(), let c = shapeLon.min(), let d = shapeLon.max() else { return }
        gridLat0 = Double(a) / 1e6; gridLon0 = Double(c) / 1e6
        gridH = Int((Double(b) / 1e6 - gridLat0) / cell) + 1
        gridW = Int((Double(d) / 1e6 - gridLon0) / cell) + 1
        var counts = [Int32](repeating: 0, count: gridH * gridW + 1)
        func visit(_ f: (Int, Int) -> Void) {
            for e in 0..<edgeCount {
                let s = Int(shapeStart[e]), n = Int(shapeCount[e])
                var last = -1
                for i in s..<(s + n - 1) {
                    let p = shapePoint(i), q = shapePoint(i + 1)
                    let (r1, c1) = cellOf(min(p.lat, q.lat), min(p.lon, q.lon))
                    let (r2, c2) = cellOf(max(p.lat, q.lat), max(p.lon, q.lon))
                    for r in r1...r2 { for c in c1...c2 {
                        let k = r * gridW + c
                        if k != last { f(k, e); last = k }
                    } }
                }
            }
        }
        visit { k, _ in counts[k + 1] += 1 }
        for i in 0..<(gridH * gridW) { counts[i + 1] += counts[i] }
        var fill = counts
        var items = [UInt32](repeating: 0, count: Int(counts[gridH * gridW]))
        visit { k, e in items[Int(fill[k])] = UInt32(e); fill[k] += 1 }
        cellStart = counts; cellEdges = items
    }

    /// الشوارع القريبة مرتبة من الأقرب
    public func nearby(_ p: Coord, radius: Double, limit: Int = 8) -> [Snap] {
        guard gridW > 0 else { return [] }
        let dLat = radius / Geo.mPerDeg, dLon = dLat / cos(p.lat * .pi / 180)
        if p.lat + dLat < gridLat0 || p.lon + dLon < gridLon0 { return [] }
        let (r1, c1) = cellOf(p.lat - dLat, p.lon - dLon), (r2, c2) = cellOf(p.lat + dLat, p.lon + dLon)
        var seen = Set<UInt32>(), out: [Snap] = []
        for r in r1...r2 { for c in c1...c2 {
            let k = r * gridW + c
            for i in Int(cellStart[k])..<Int(cellStart[k + 1]) {
                let e = cellEdges[i]
                guard seen.insert(e).inserted else { continue }
                let s = project(p, onto: Int(e))
                if s.distance <= radius { out.append(s) }
            }
        } }
        out.sort { $0.distance < $1.distance }
        return Array(out.prefix(limit))
    }

    func project(_ p: Coord, onto e: Int) -> Snap {
        let s = Int(shapeStart[e]), n = Int(shapeCount[e])
        var best = Snap(edge: e, along: 0, point: shapePoint(s), distance: .infinity), acc = 0.0
        for i in s..<(s + n - 1) {
            let a = shapePoint(i), b = shapePoint(i + 1)
            let q = Geo.project(p, a, b), l = Geo.distance(a, b)
            if q.dist < best.distance { best = Snap(edge: e, along: acc + q.t * l, point: q.point, distance: q.dist) }
            acc += l
        }
        return best
    }

    /// نقطة الانطلاق أو الوصول. الوصول يتفادى الطريق السريع إذا فيه شارع خدمة قريب.
    public func snap(_ p: Coord, avoidHighways: Bool) -> Snap? {
        for r in [60.0, 200, 600, 2000, 6000] {
            let c = nearby(p, radius: r, limit: 40)
            guard let first = c.first else { continue }
            if avoidHighways, let calm = c.first(where: { cls[$0.edge] > 1 && flags[$0.edge] & (Flags.link | Flags.bridge | Flags.tunnel | Flags.isPrivate) == 0 }),
               calm.distance < first.distance + 150 { return calm }
            return first
        }
        return nil
    }
}
