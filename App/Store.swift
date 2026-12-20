import DarbakCore
import SwiftUI

/// إعدادات المستخدم
@MainActor
final class Prefs: ObservableObject {
    private let d = UserDefaults.standard
    @Published var lineWidth: Double { didSet { d.set(lineWidth, forKey: "lineWidth") } }
    @Published var showBranches: Bool { didSet { d.set(showBranches, forKey: "showBranches") } }
    @Published var voice: Bool { didSet { d.set(voice, forKey: "voice") } }
    @Published var junctionCard: Bool { didSet { d.set(junctionCard, forKey: "junctionCard") } }
    @Published var autoZoom: Bool { didSet { d.set(autoZoom, forKey: "autoZoom") } }
    /// 0 تلقائي، 1 نهاري، 2 ليلي
    @Published var theme: Int { didSet { d.set(theme, forKey: "theme") } }

    init() {
        d.register(defaults: ["lineWidth": 5.0, "showBranches": true, "voice": true, "junctionCard": true, "autoZoom": true, "theme": 0])
        lineWidth = d.double(forKey: "lineWidth")
        showBranches = d.bool(forKey: "showBranches")
        voice = d.bool(forKey: "voice")
        junctionCard = d.bool(forKey: "junctionCard")
        autoZoom = d.bool(forKey: "autoZoom")
        theme = d.integer(forKey: "theme")
    }

    var scheme: ColorScheme? { theme == 1 ? .light : (theme == 2 ? .dark : nil) }
}

/// المفضلة والبيت والدوام وآخر البحث
@MainActor
final class SavedPlaces: ObservableObject {
    @Published var home: Place? { didSet { save(home, "home") } }
    @Published var work: Place? { didSet { save(work, "work") } }
    @Published var favorites: [Place] { didSet { save(favorites, "favorites") } }
    @Published var recents: [Place] { didSet { save(recents, "recents") } }

    init() {
        home = Self.load("home")
        work = Self.load("work")
        favorites = Self.load("favorites") ?? []
        recents = Self.load("recents") ?? []
    }

    private func save<T: Encodable>(_ v: T?, _ k: String) {
        guard let v, let data = try? JSONEncoder().encode(v) else { UserDefaults.standard.removeObject(forKey: "saved." + k); return }
        UserDefaults.standard.set(data, forKey: "saved." + k)
    }

    private static func load<T: Decodable>(_ k: String) -> T? {
        UserDefaults.standard.data(forKey: "saved." + k).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    func remember(_ p: Place) {
        recents = [p] + recents.filter { $0.id != p.id }.prefix(14)
    }

    func isFavorite(_ p: Place) -> Bool { favorites.contains { $0.id == p.id } }

    func toggle(_ p: Place) {
        if isFavorite(p) { favorites.removeAll { $0.id == p.id } } else { favorites.insert(p, at: 0) }
    }
}
