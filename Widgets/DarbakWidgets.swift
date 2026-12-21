import ActivityKit
import SwiftUI
import WidgetKit

@main
struct DarbakWidgets: WidgetBundle {
    var body: some Widget {
        DriveLive()
        ShortcutsWidget()
        OneTapWidget()
    }
}

private let navy = Color(red: 0.06, green: 0.15, blue: 0.27)
private let danger = Color(red: 0.75, green: 0.18, blue: 0.2)
private let amber = Color(red: 0.98, green: 0.78, blue: 0.18)
typealias DriveState = DriveActivity.ContentState

struct DriveLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DriveActivity.self) { c in
            DriveBanner(state: c.state, destination: c.attributes.destination)
                .environment(\.layoutDirection, .rightToLeft)
                .activityBackgroundTint(navy).activitySystemActionForegroundColor(.white)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    DriveBanner(state: c.state, destination: c.attributes.destination, inIsland: true).environment(\.layoutDirection, .rightToLeft)
                }
            } compactLeading: {
                Image(systemName: mainSymbol(c.state)).fontWeight(.bold).foregroundStyle(c.state.hazardIsCamera ? .red : .cyan)
            } compactTrailing: {
                Text(c.state.hazardIsCamera ? c.state.hazardDistance : c.state.distance).font(.caption.weight(.bold)).monospacedDigit()
            } minimal: {
                Image(systemName: mainSymbol(c.state)).foregroundStyle(c.state.hazardIsCamera ? .red : .cyan)
            }
        }
        .supplementalActivityFamilies([.small])
    }

    private func mainSymbol(_ s: DriveState) -> String { s.hazardIsCamera ? s.hazardSymbol : (s.symbol.isEmpty ? "location.north.fill" : s.symbol) }
}

/// نفس الشكل للقفل والجزيرة، ونسخة مختصرة (small) لكاربلاي والساعة
struct DriveBanner: View {
    @Environment(\.activityFamily) private var family
    let state: DriveState, destination: String
    var inIsland = false

    var body: some View {
        if family == .small, !inIsland { small } else { large }
    }

    private var small: some View {
        HStack(spacing: 10) {
            Image(systemName: state.symbol.isEmpty ? "location.north.fill" : state.symbol).font(.system(size: 30, weight: .bold)).frame(width: 40)
            VStack(alignment: .leading, spacing: 1) {
                if !state.distance.isEmpty { Text(state.distance).font(.title3.weight(.heavy)).monospacedDigit() }
                Text(state.title).font(.subheadline.weight(.semibold)).lineLimit(state.hazard.isEmpty ? 2 : 1).minimumScaleFactor(0.7)
                if !state.hazard.isEmpty {
                    Label("\(state.hazard) \(state.hazardDistance)", systemImage: state.hazardSymbol).font(.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(state.hazardIsCamera ? .white : .black).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(state.hazardIsCamera ? danger : amber, in: Capsule())
                }
            }
            Spacer(minLength: 0)
            if state.limit > 0 { sign(34) }
        }
        .foregroundStyle(.white).padding(10)
    }

    private var large: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: state.symbol.isEmpty ? "location.north.fill" : state.symbol).font(.system(size: 34, weight: .bold)).frame(width: 46)
                VStack(alignment: .leading, spacing: 2) {
                    if !state.distance.isEmpty { Text(state.distance).font(.title2.weight(.heavy)).monospacedDigit() }
                    Text(state.title).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                    if !state.detail.isEmpty { Text(state.detail).font(.caption).opacity(0.8).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if state.limit > 0 { sign(44) }
            }
            if !state.hazard.isEmpty {
                HStack {
                    Image(systemName: state.hazardSymbol)
                    Text(state.hazard)
                    Spacer()
                    Text(state.hazardDistance).monospacedDigit()
                }
                .font(.subheadline.weight(.bold)).foregroundStyle(state.hazardIsCamera ? .white : .black).padding(.horizontal, 12).frame(height: 32)
                .background(state.hazardIsCamera ? danger : amber, in: Capsule())
            } else if !state.eta.isEmpty {
                HStack {
                    Text(destination).lineLimit(1)
                    Spacer()
                    Text("\(state.left) · الوصول \(state.eta)")
                }
                .font(.caption.weight(.semibold)).opacity(0.85)
            }
        }
        .foregroundStyle(.white).padding(inIsland ? 4 : 16)
    }

    private func sign(_ size: CGFloat) -> some View {
        Text(state.limitExact ? "\(state.limit)" : "≈\(state.limit)").font(.system(size: size * 0.36, weight: .heavy, design: .rounded)).foregroundStyle(.black).minimumScaleFactor(0.6).lineLimit(1)
            .frame(width: size, height: size).background(state.over ? amber : .white, in: Circle())
            .overlay(Circle().strokeBorder(.red, lineWidth: size * 0.11))
    }
}
