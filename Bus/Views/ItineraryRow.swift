import SwiftUI
import TransitCore

struct ItineraryRow: View {
    let itinerary: Itinerary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                RouteChain(legs: itinerary.legs)
                Spacer()
                Text(Format.minutes(itinerary.duration)).font(.headline).monospacedDigit()
            }
            WaitLabel(leg: itinerary.legs[0])
            Text(
                "\(itinerary.legs[0].board.name) 上車 · 步行共 \(Format.metres(itinerary.walkTotal)) · \(Format.arrival(after: itinerary.duration)) 抵達"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

struct RouteChain: View {
    let legs: [Leg]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(legs.enumerated()), id: \.offset) { i, leg in
                if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
                RouteBadge(name: leg.routeName)
            }
        }
    }
}

struct RouteBadge: View {
    let name: String
    var body: some View {
        Text(name)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.blue.opacity(0.12), in: .rect(cornerRadius: 6))
            .foregroundStyle(.blue)
    }
}

/// Live and guessed waits must never look alike: a guess shown as fact sends people
/// running for a bus that isn't there.
struct WaitLabel: View {
    @Environment(AppModel.self) private var model
    let leg: Leg
    var body: some View {
        switch leg.waitSource {
        case .estimated where !model.hasLive && !model.liveError:
            Label("正在取得即時到站…", systemImage: "arrow.triangle.2.circlepath").font(.subheadline).foregroundStyle(.secondary)
        case .live:
            Label(leg.wait < 60 ? "即將進站" : "\(Int(leg.wait / 60)) 分後到站", systemImage: "dot.radiowaves.left.and.right")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.green)
        case .notDeparted:
            Label("尚未發車", systemImage: "clock").font(.subheadline).foregroundStyle(.orange)
        case .missed(let next):
            Label("下一班 \(max(1, Int(next / 60))) 分後到，走過去來不及", systemImage: "figure.walk.motion")
                .font(.subheadline).foregroundStyle(.orange)
        case .estimated:
            Label("無即時資料，等車以 \(Int(leg.wait / 60)) 分推估", systemImage: "clock").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

enum Format {
    static func minutes(_ seconds: Double) -> String { "\(Int((seconds / 60).rounded())) 分" }

    static func metres(_ m: Double) -> String {
        m < 1000 ? "\(Int((m / 10).rounded()) * 10) m" : String(format: "%.1f km", m / 1000)
    }

    static func arrival(after seconds: Double) -> String {
        Date().addingTimeInterval(seconds).formatted(date: .omitted, time: .shortened)
    }
}
