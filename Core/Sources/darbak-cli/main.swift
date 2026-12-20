import DarbakCore
import Foundation

// أداة فحص: darbak-cli <مجلد البيانات> from to [from to ...]  (أسماء أو lat,lon)
let args = CommandLine.arguments
let dir = URL(fileURLWithPath: args[1])
var t0 = Date()
let graph = try RoadGraph(contentsOf: dir.appendingPathComponent("kuwait.graph"))
let index = PlaceIndex(tsv: try String(contentsOf: dir.appendingPathComponent("places.tsv"), encoding: .utf8))
print(String(format: "load %.2fs  edges %d  places %d", Date().timeIntervalSince(t0), graph.edgeCount, index.places.count))
let router = Router(graph: graph)
if args.count > 3, args[2] == "find" { find(index, Array(args[3...])); exit(0) }
if args.count > 3, args[2] == "free" { freeDrive(router, index, Hazard.load(tsv: try String(contentsOf: dir.appendingPathComponent("hazards.tsv"), encoding: .utf8)), count: Int(args[3])!); exit(0) }
if args.count > 3, args[2] == "alt" { try alternatives(router, index, Array(args[3...])); exit(0) }
if args.count > 3, args[2] == "wrong" { wrongTurns(router, index, count: Int(args[3])!); exit(0) }
if args.count > 3, args[2] == "sweep" { sweep(router, index, count: Int(args[3])!); exit(0) }
if args.count > 6, args[2] == "dump", let a = PlaceIndex.parseCoordinate(args[3]), let b = PlaceIndex.parseCoordinate(args[4]) { try dump(router, a, b, Double(args[5])!, Double(args[6])!); exit(0) }
var i = 2
while i + 1 < args.count {
    guard let a = index.search(args[i], near: nil).first, let b = index.search(args[i + 1], near: nil).first else { print("not found", args[i], args[i + 1]); i += 2; continue }
    t0 = Date()
    let r = try router.route(from: a.coord, to: b.coord)
    let ms = Date().timeIntervalSince(t0) * 1000
    print("\n== \(a.name) \(a.coord.lat),\(a.coord.lon) -> \(b.name) \(b.coord.lat),\(b.coord.lon) | \(Phrases.distance(r.distance)) \(Phrases.duration(r.duration)) | \(Int(ms)) ms")
    for m in r.maneuvers {
        let br = m.branches.map { "\($0.isOurs ? "*" : "")\(Int($0.angle))\($0.isRamp ? "r" : "")" }.joined(separator: " ")
        print(String(format: "%7.0f %@ ", m.at, m.silent ? "·" : "►") + m.text + (m.climbsBridge ? " [جسر]" : "") + " | " + m.detail + " | [\(br)] " + String(format: "%.5f,%.5f", m.coord.lat, m.coord.lon) + (m.lanes.isEmpty ? "" : " lanes \(m.lanes.map { $0.isOurs ? "X" : "-" }.joined())"))
    }
    i += 2
}
