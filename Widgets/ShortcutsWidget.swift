import SwiftUI
import WidgetKit

private let navy = Color(red: 0.06, green: 0.15, blue: 0.27)
private let blue = Color(red: 0.12, green: 0.44, blue: 0.84)

struct ShortcutEntry: TimelineEntry { let date = Date() }

struct ShortcutProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShortcutEntry { ShortcutEntry() }
    func getSnapshot(in context: Context, completion: @escaping (ShortcutEntry) -> Void) { completion(ShortcutEntry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShortcutEntry>) -> Void) { completion(Timeline(entries: [ShortcutEntry()], policy: .never)) }
}

/// أربع أزرار: البيت، الدوام، سواقة، سيارتي
struct ShortcutsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DarbakShortcuts", provider: ShortcutProvider()) { _ in
            ShortcutsView().containerBackground(navy, for: .widget)
        }
        .configurationDisplayName("اختصارات دربك")
        .description("البيت، الدوام، السواقة الحرة، ومكان سيارتك")
        .supportedFamilies([.systemMedium])
    }
}

struct ShortcutsView: View {
    private let items = [("البيت", "house.fill", "home"), ("الدوام", "briefcase.fill", "work"), ("سواقة", "gauge.with.needle.fill", "drive"), ("سيارتي", "car.fill", "car")]
    var body: some View {
        HStack(spacing: 10) {
            ForEach(items, id: \.2) { t, icon, a in
                Link(destination: URL(string: "darbak://\(a)")!) {
                    VStack(spacing: 6) {
                        Image(systemName: icon).font(.system(size: 24, weight: .semibold))
                        Text(t).font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(a == "drive" ? blue : .white.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}

/// زر واحد للشاشة الرئيسية وشاشة القفل
struct OneTapWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DarbakHome", provider: ShortcutProvider()) { _ in OneTapView().containerBackground(navy, for: .widget) }
            .configurationDisplayName("وديني البيت")
            .description("ضغطة وحدة وتبدأ الملاحة للبيت")
            .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct OneTapView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack { AccessoryWidgetBackground(); Image(systemName: "house.fill").font(.title2) }
            case .accessoryRectangular:
                Label("وديني البيت", systemImage: "house.fill").font(.headline)
            default:
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "house.fill").font(.system(size: 34, weight: .semibold)).foregroundStyle(blue)
                    Spacer()
                    Text("وديني البيت").font(.headline).foregroundStyle(.white)
                    Text("دربك").font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .widgetURL(URL(string: "darbak://home"))
        .environment(\.layoutDirection, .rightToLeft)
    }
}
