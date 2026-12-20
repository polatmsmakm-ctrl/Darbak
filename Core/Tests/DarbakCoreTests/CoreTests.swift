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

    func testCrossLanguageSearch() {
        let t = "Starbucks\t\tcafe\tالسالمية\t29.33\t48.07\t8\nCaribou Coffee\t\tcafe\tالسرة\t29.31\t48.0\t8\nمشماش\t\trestaurant\tالعارضية\t29.29\t47.9\t8\nCinnabon\t\tcafe\tالري\t29.30\t47.93\t8\n"
        let ix = PlaceIndex(tsv: t)
        for (q, n) in [("ستاربكس", "Starbucks"), ("ستاربكس السالمية", "Starbucks"), ("كاريبو", "Caribou Coffee"), ("سينابون", "Cinnabon"), ("mishmash", "مشماش")] {
            XCTAssertEqual(ix.search(q, near: nil).first?.name, n, q)
        }
        XCTAssertTrue(ix.search("ستاربكس الجهراء", near: nil).isEmpty)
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
