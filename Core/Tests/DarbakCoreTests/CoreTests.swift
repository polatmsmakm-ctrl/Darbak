import Foundation
import XCTest
@testable import DarbakCore

/// شبكة صغيرة: طريق سريع، مخرج يمين يصعد جسر، ثم مفرق يمين/يسار
final class MiniTests: XCTestCase {
    var router: Router!
    let start = Coord(29.3010, 47.9500), salmiya = Coord(29.3145, 47.9598), shuwaikh = Coord(29.3162, 47.9402), ahead = Coord(29.3290, 47.9500)

    override func setUpWithError() throws {
        let u = Bundle.module.url(forResource: "mini", withExtension: "graph", subdirectory: "Fixtures")!
        router = Router(graph: try RoadGraph(contentsOf: u))
    }

    func testExitThenRight() throws {
        let r = try router.route(from: start, to: salmiya, heading: 0)
        XCTAssertEqual(r.maneuvers.map(\.kind), [.exit(.right), .fork(index: 1, count: 2), .arrive])
        XCTAssertEqual(r.maneuvers[1].text, "خذ اليمين")
        XCTAssertEqual(r.maneuvers[1].toward, "السالمية")
        XCTAssertTrue(Phrases.spoken(r.maneuvers[0], distance: 600, after: r.maneuvers[1]).contains("وبعدها خذ اليمين"))
    }

    func testExitThenLeft() throws {
        let r = try router.route(from: start, to: shuwaikh, heading: 0)
        XCTAssertEqual(r.maneuvers.map(\.kind), [.exit(.right), .fork(index: 0, count: 2), .arrive])
        XCTAssertEqual(r.maneuvers[1].text, "خذ اليسار")
        XCTAssertEqual(r.maneuvers[1].branches.count, 2)
        XCTAssertEqual(r.maneuvers[1].branches.filter(\.isOurs).count, 1)
    }

    func testStayOnHighwayIsSilent() throws {
        let r = try router.route(from: start, to: ahead, heading: 0)
        XCTAssertEqual(r.maneuvers.first?.kind, .keepStraight)
        XCTAssertEqual(r.maneuvers.first?.silent, true)
        XCTAssertEqual(r.maneuvers.first?.branches.count, 2)
    }

    func testOneWayRespected() throws {
        let r = try router.route(from: ahead, to: start)
        for d in r.legs { XCTAssertTrue(router.graph.allowed(d)) }
        XCTAssertGreaterThan(r.distance, Geo.distance(ahead, start))
    }

    func testWrongBranchDetectedFast() throws {
        let r = try router.route(from: start, to: salmiya, heading: 0)
        let nav = Navigator(route: r), fork = r.maneuvers[1]
        _ = nav.advance(to: fork.at - 20, speed: 15)
        let wrong = fork.branches.first { !$0.isOurs }!.points
        var off = -1.0
        for s in stride(from: 5.0, through: 250, by: 15) {
            let p = Geo.point(on: wrong, at: s), q = Geo.point(on: wrong, at: s + 5)
            if nav.update(p, speed: 15, heading: Geo.bearing(p, q), accuracy: 8).offRoute { off = s; break }
        }
        XCTAssertGreaterThan(off, 0)
        XCTAssertLessThan(off, 160)
    }

    /// فوّت المخرج: المسار الجديد يبدأ من الطريق السريع، مو من المخرج الملاصق
    func testMissedExitRestartsOnHighway() throws {
        let r = try router.route(from: start, to: salmiya, heading: 0)
        let nav = Navigator(route: r), exit = r.maneuvers[0]
        _ = nav.advance(to: exit.at - 20, speed: 24)
        for s in stride(from: 5.0, through: 280, by: 24) {
            let p = Coord(29.310 + s / Geo.mPerDeg, 47.95001)
            guard nav.update(p, speed: 24, heading: 0, accuracy: 6).offRoute else { continue }
            let n = try router.route(from: p, to: salmiya, heading: 0, leaving: nav.abandoned)
            XCTAssertEqual(router.graph.name(n.legs[0]), "طريق الملك فهد")
            return
        }
        XCTFail("ما اكتشف الغلط")
    }

    func testSpeechOrder() throws {
        let r = try router.route(from: start, to: salmiya, heading: 0)
        let nav = Navigator(route: r)
        var said: [String] = []
        for d in stride(from: 0.0, through: r.distance, by: 10) { if let s = nav.advance(to: d, speed: 22).say { said.append(s) } }
        XCTAssertTrue(said.first!.contains("بعد"))
        XCTAssertTrue(said.contains { $0.contains("خذ مخرج اليمين") && $0.contains("وبعدها خذ اليمين") })
        XCTAssertEqual(said.last, "وصلت")
    }

    func testNoRepeatedSpeech() throws {
        let r = try router.route(from: start, to: salmiya, heading: 0)
        let nav = Navigator(route: r)
        var last = -1000.0
        for d in stride(from: 0.0, to: r.distance - 60, by: 24) where nav.advance(to: d, speed: 24).say != nil {
            XCTAssertGreaterThan(d - last, 70)
            last = d
        }
    }

    func testAddressSearch() {
        let ix = PlaceIndex(tsv: "شارع 7\t\tstreet\tالجابرية - قطعة 3ب\t29.31\t48.02\nشارع 3\t\tstreet\tالجابرية - قطعة 7\t29.32\t48.03\nالجابرية - قطعة 7\t\tblock\t\t29.32\t48.03\n")
        XCTAssertEqual(ix.search("الجابرية ق7 ش3", near: nil).map(\.name), ["شارع 3"])
        XCTAssertEqual(ix.search("الجابرية قطعة 7", near: nil).first?.name, "الجابرية - قطعة 7")
        XCTAssertEqual(ix.search("الجابرية قطعة ٧ شارع 99", near: nil).first?.name, "الجابرية - قطعة 7")
        XCTAssertEqual(ix.search("جابريه ق3", near: nil).first?.name, "شارع 7")
    }

    func testOpeningHours() {
        let h = OpeningHours("Sa-Th 08:00-13:00,16:00-22:00; Fr 13:00-02:00")!
        XCTAssertEqual(h.status(weekday: 0, minute: 9 * 60).text, "مفتوح، يسكّر 1 م")
        XCTAssertEqual(h.status(weekday: 0, minute: 14 * 60).text, "مسكّر، يفتح 4 م")
        XCTAssertEqual(h.status(weekday: 4, minute: 23 * 60).text, "مسكّر، يفتح باجر 1 م")
        XCTAssertTrue(h.status(weekday: 6, minute: 60).open)   // فجر السبت، من دوام الجمعة
        XCTAssertFalse(h.status(weekday: 6, minute: 150).open)
        XCTAssertTrue(OpeningHours("24/7")!.status(weekday: 2, minute: 5).open)
        XCTAssertEqual(OpeningHours("Mo-Su 08:00-24:00")!.status(weekday: 2, minute: 600).text, "مفتوح، يسكّر 12 ص")
        XCTAssertNil(OpeningHours("sunrise-sunset"))
        XCTAssertNil(OpeningHours("by appointment"))
    }

    func testHazardWarnings() throws {
        let r = try router.route(from: start, to: ahead, heading: 0)
        let h = [Hazard(coord: Coord(29.325, 47.95008), kind: .camera, limit: 100), Hazard(coord: Coord(29.325, 47.96), kind: .camera, limit: 80),
                 Hazard(coord: Coord(29.305, 47.95), kind: .bump), Hazard(coord: Coord(29.3053, 47.95), kind: .bump),
                 Hazard(coord: Coord(29.315, 47.95), kind: .hole, heading: 180), Hazard(coord: Coord(29.317, 47.95), kind: .hole, heading: 5)]
        let nav = Navigator(route: r, hazards: h, graph: router.graph)
        var said: [String] = []
        for d in stride(from: 0.0, to: r.distance, by: 20) { if let s = nav.advance(to: d, speed: 30).say { said.append(s) } }
        XCTAssertEqual(said.filter { $0.contains("رادار") }, ["رادار سرعة بعد كيلو، الحد 100، خفف سرعتك", "خفف سرعتك، رادار سرعة بعد 300 متر"])
        XCTAssertEqual(said.filter { $0.contains("مطب") }, ["مطبات قدامك"])
        XCTAssertEqual(said.filter { $0.contains("حفرة") }, ["حفرة قدامك، انتبه"])
    }

    func testFreeDrive() throws {
        let h = [Hazard(coord: Coord(29.325, 47.95008), kind: .camera, limit: 60)]
        let f = FreeDriver(router: router, hazards: h, averageRoads: ["طريق الملك فهد"])
        var said: [String] = [], last: NavSnapshot?
        for i in 0..<125 {
            let s = f.update(Coord(29.301 + Double(i) * 20 / Geo.mPerDeg, 47.95002), speed: 20, heading: 1, accuracy: 6)
            if let t = s?.say { said.append(t) }
            last = s ?? last
        }
        XCTAssertEqual(said.filter { $0.contains("متوسط") }.count, 1)
        XCTAssertEqual(said.filter { $0.contains("رادار") }, ["رادار سرعة بعد كيلو، الحد 60، خفف سرعتك", "خفف سرعتك، رادار سرعة بعد 300 متر"])
        XCTAssertEqual(last?.road, "طريق الملك فهد")
        XCTAssertFalse(said.contains { $0.contains("وصلت") || $0.contains("خذ") })
    }

    func testAlongRoute() throws {
        let r = try router.route(from: start, to: ahead, heading: 0)
        let ix = PlaceIndex(tsv: "قريب\t\tfuel\t\t29.32\t47.951\t5\t+96522222222\t\t24/7\nوراي\t\tfuel\t\t29.3015\t47.95\t5\nبعيد\t\tfuel\t\t29.32\t47.97\t5\n")
        let a = ix.along(r, from: 500, kind: "fuel")
        XCTAssertEqual(a.map(\.place.name), ["قريب"])
        XCTAssertEqual(a.first?.place.phone, "+96522222222")
        XCTAssertEqual(a.first?.place.hours, "24/7")
    }

    func testCrossLanguageSearch() {
        let t = "Starbucks\t\tcafe\tالسالمية\t29.33\t48.07\t8\nCaribou Coffee\t\tcafe\tالسرة\t29.31\t48.0\t8\nمشماش\t\trestaurant\tالعارضية\t29.29\t47.9\t8\nCinnabon\t\tcafe\tالري\t29.30\t47.93\t8\n"
        let ix = PlaceIndex(tsv: t)
        for (q, n) in [("ستاربكس", "Starbucks"), ("ستاربكس السالمية", "Starbucks"), ("كاريبو", "Caribou Coffee"), ("سينابون", "Cinnabon"), ("mishmash", "مشماش")] {
            XCTAssertEqual(ix.search(q, near: nil).first?.name, n, q)
        }
        XCTAssertTrue(ix.search("ستاربكس الجهراء", near: nil).isEmpty)
    }

    func testImportFiles() {
        let csv = Hazard.parse(file: "48.0730,29.2885,\"Radar 120\"\n29.30,47.95,مطب\nabc,def\n10.0,20.0,x\n47.99,29.31,Phone and belt")
        XCTAssertEqual(csv.map(\.kind), [.camera, .bump, .phone])
        XCTAssertEqual(csv[0].limit, 120)
        XCTAssertEqual(csv[0].coord, Coord(29.2885, 48.0730))
        let gpx = Hazard.parse(file: "<gpx><wpt lat=\"29.31\" lon=\"47.99\"><name>Speed 80</name></wpt><wpt lon='48.0' lat='29.3'><name>red light</name></wpt></gpx>")
        XCTAssertEqual(gpx.map(\.kind), [.camera, .redlight])
        XCTAssertEqual(gpx[0].limit, 80)
    }

    /// ملفات راشد نفسها: 71 رادار سرعة و5 كاميرات هاتف، وبنفس الحدود بالملفين
    func testUserRadarFiles() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let a = Hazard.parse(file: try String(contentsOf: dir.appendingPathComponent("radars.csv"), encoding: .utf8))
        let b = Hazard.parse(file: try String(contentsOf: dir.appendingPathComponent("radars.gpx"), encoding: .utf8))
        for l in [a, b] {
            XCTAssertEqual(l.count, 76)
            XCTAssertEqual(l.filter { $0.kind == .camera }.count, 71)
            XCTAssertEqual(l.filter { $0.kind == .phone }.count, 5)
            XCTAssertEqual(l.filter { $0.limit == 0 }.count, 9)
            XCTAssertEqual(Set(l.map(\.limit)), [0, 80, 100, 120])
        }
        XCTAssertEqual(a.map(\.limit), b.map(\.limit))
        XCTAssertEqual(a.map(\.coord), b.map(\.coord))
        XCTAssertEqual(a.filter { $0.approx == true }.map(\.kind), Array(repeating: .phone, count: 5))
    }

    func testSunAndPolyline() {
        // الكويت 21 ديسمبر 2026: الشروق ~6:38 والمغرب ~16:52 بتوقيت الكويت
        let f = ISO8601DateFormatter()
        let t = Sun.times(on: f.date(from: "2026-12-21T09:00:00Z")!, at: Coord(29.37, 47.98))!
        XCTAssertEqual(t.rise.timeIntervalSince(f.date(from: "2026-12-21T03:38:00Z")!), 0, accuracy: 300)
        XCTAssertEqual(t.set.timeIntervalSince(f.date(from: "2026-12-21T13:52:00Z")!), 0, accuracy: 300)
        XCTAssertTrue(Sun.isNight(f.date(from: "2026-12-21T15:00:00Z")!))
        XCTAssertFalse(Sun.isNight(f.date(from: "2026-12-21T09:00:00Z")!))
        // مثال قوقل المعروف
        XCTAssertEqual(Polyline.encode([Coord(38.5, -120.2), Coord(40.7, -120.95), Coord(43.252, -126.453)]), "_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        let line = (0...100).map { Coord(29.3 + Double($0) * 0.0001, 47.9) }
        XCTAssertEqual(Polyline.simplify(line, tolerance: 5).count, 2)
    }

    func testLaneInference() {
        func show(_ l: [Lane]) -> String { l.map { $0.isOurs ? "X" : "." }.joined() }
        // 4 حارات: الطريق يكمل بـ3 والمخرج يمين حارة وحدة
        XCTAssertEqual(show(Lane.infer(incoming: 4, counts: [3, 1], angles: [0, 20], ramps: [false, true], ours: 1)), "...X")
        XCTAssertEqual(show(Lane.infer(incoming: 4, counts: [3, 1], angles: [0, 20], ramps: [false, true], ours: 0)), "XXX.")
        // 3 حارات تتفرع 2 يسار و2 يمين: الحارة اللي بالنص للثنين
        XCTAssertEqual(show(Lane.infer(incoming: 3, counts: [2, 2], angles: [-15, 15], ramps: [false, false], ours: 0)), "XX.")
        XCTAssertEqual(show(Lane.infer(incoming: 3, counts: [2, 2], angles: [-15, 15], ramps: [false, false], ours: 1)), ".XX")
        // عدد المخرج مو معروف: حارة وحدة إذا منحدر
        XCTAssertEqual(show(Lane.infer(incoming: 3, counts: [0, 0], angles: [-18, 4], ramps: [true, false], ours: 0)), "X..")
        XCTAssertEqual(Lane.infer(incoming: 3, counts: [2, 1], angles: [0, 5], ramps: [false, true], ours: 1).last?.directions, ["slight_right"])
        // ما نعرف حارات الطريق الداخل
        XCTAssertTrue(Lane.infer(incoming: 0, counts: [2, 1], angles: [0, 20], ramps: [false, true], ours: 1).isEmpty)
    }

    func testSpeedFilter() {
        // 100 كم/س بالضبط مع رجفة ±0.5 م/ث: لازم يطلع 99 إلى 101
        var f = SpeedFilter(), v = 0.0, c = Coord(29.3, 47.9)
        for i in 0..<40 {
            c = Geo.destination(c, bearing: 90, distance: 27.78)
            v = f.update(t: Double(i), at: c, accuracy: 5, speed: 27.78 + (i % 2 == 0 ? 0.5 : -0.5), speedAccuracy: 0.6)
        }
        XCTAssertEqual(v * 3.6, 100, accuracy: 1.2)
        // بدون سرعة من الجهاز: من المسافة بين النقاط
        var g = SpeedFilter(); c = Coord(29.3, 47.9)
        for i in 0..<20 { c = Geo.destination(c, bearing: 0, distance: 22.22); v = g.update(t: Double(i), at: c, accuracy: 6, speed: -1, speedAccuracy: -1) }
        XCTAssertEqual(v * 3.6, 80, accuracy: 1.5)
        // قراءة غلط وحدة (200 كم/س فجأة) ما تخرب الرقم
        v = g.update(t: 20, at: Geo.destination(c, bearing: 0, distance: 22.22), accuracy: 6, speed: 55, speedAccuracy: 0.5)
        XCTAssertLessThan(v * 3.6, 84)
        // تسارع حقيقي من 0 إلى 100 بـ10 ثواني: يتبعه بفرق أقل من 5 كم/س
        var r = SpeedFilter(); c = Coord(29.3, 47.9)
        for i in 0...10 { let s = 2.778 * Double(i); c = Geo.destination(c, bearing: 0, distance: s); v = r.update(t: Double(i), at: c, accuracy: 5, speed: s, speedAccuracy: 0.5) }
        XCTAssertEqual(v * 3.6, 100, accuracy: 5)
        // واقف
        var h = SpeedFilter()
        for i in 0..<10 { v = h.update(t: Double(i), at: Coord(29.3, 47.9), accuracy: 5, speed: 0.3, speedAccuracy: 0.4) }
        XCTAssertEqual(v, 0)
    }

    func testAverageAndExpiry() {
        var a = AverageSpeed(), v: Int?, t = Date(timeIntervalSince1970: 0)
        for i in 0..<60 { v = a.update(road: "جسر", watched: true, speed: i < 30 ? 40 : 20, now: t); t += 1 }
        XCTAssertEqual(Double(v!), 108, accuracy: 4)
        XCTAssertNil(a.update(road: "غيره", watched: false, speed: 20, now: t))
        XCTAssertTrue(Hazard(coord: Coord(29, 48), kind: .mobile, date: Date() - 5 * 3600).expired())
        XCTAssertFalse(Hazard(coord: Coord(29, 48), kind: .mobile, date: Date() - 3600).expired())
        XCTAssertFalse(Hazard(coord: Coord(29, 48), kind: .camera, date: Date() - 900_000).expired())
    }

    func testNearSearchBothWays() {
        let names = ["Subway", "Zara", "IKEA", "LuLu Hypermarket", "Popeyes", "Pizza Express", "Costa Coffee", "Chili's", "Burger King", "Krispy Kreme", "Shake Shack", "Cheesecake Factory", "Yelo! Pizza",
                     "مشماش", "قصر الوليمة", "مطعم فريج صويلح", "كرك هاوس", "بيت الكباب", "Al Boom Steak", "Dunkin'", "Nando's", "Decathlon", "Second Cup", "Johnny Rockets"]
        let ix = PlaceIndex(tsv: names.map { "\($0)\t\trestaurant\tالسالمية\t29.33\t48.07\t6" }.joined(separator: "\n") + "\n")
        let cases = [("صب واي", "Subway"), ("صبواي", "Subway"), ("زارا", "Zara"), ("ايكيا", "IKEA"), ("لولو", "LuLu Hypermarket"), ("بوبايز", "Popeyes"), ("بيتزا اكسبرس", "Pizza Express"), ("كوستا", "Costa Coffee"),
                     ("تشيليز", "Chili's"), ("شيليز", "Chili's"), ("برجر كنج", "Burger King"), ("برغر كينغ", "Burger King"), ("كرسبي كريم", "Krispy Kreme"), ("شيك شاك", "Shake Shack"), ("تشيز كيك فاكتوري", "Cheesecake Factory"),
                     ("يلو بيتزا", "Yelo! Pizza"), ("mishmash", "مشماش"), ("karak house", "كرك هاوس"), ("bait al kabab", "بيت الكباب"), ("البوم ستيك", "Al Boom Steak"), ("دانكن", "Dunkin'"), ("ناندوز", "Nando's"),
                     ("ديكاتلون", "Decathlon"), ("سكند كب", "Second Cup"), ("جوني روكيتس", "Johnny Rockets"), ("freej swaileh", "مطعم فريج صويلح"), ("burgar king", "Burger King"), ("شيزكيك", "Cheesecake Factory")]
        var bad: [String] = []
        for (q, n) in cases where ix.search(q, near: nil).first?.name != n { bad.append("\(q) -> \(ix.search(q, near: nil).first?.name ?? "لا شي")") }
        XCTAssertEqual(bad, [])
        for q in ["مستشفى", "طيران الجزيرة", "xyz"] { XCTAssertTrue(ix.search(q, near: nil).isEmpty, "\(q) -> \(ix.search(q, near: nil).map(\.name))") }
    }

    func testArabicSearch() {
        let ix = PlaceIndex(tsv: "السالمية\tSalmiya\tarea\t\t29.33\t48.07\nمسجد الأميرة\t\tmosque\tالسالمية\t29.34\t48.06\n")
        XCTAssertEqual(ix.search("سالميه", near: nil).first?.name, "السالمية")
        XCTAssertEqual(ix.search("الاميره", near: nil).first?.name, "مسجد الأميرة")
        XCTAssertEqual(ix.search("salm", near: nil).first?.name, "السالمية")
        XCTAssertEqual(ix.search("29.3759, 47.9774", near: nil).first?.coord, Coord(29.3759, 47.9774))
        XCTAssertTrue(ix.search("zzz", near: nil).isEmpty)
    }
}
