import SwiftUI
import TransitCore

struct ItineraryRow: View {
    let itinerary: Itinerary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                RouteChain(legs: itinerary.legs).frame(maxWidth: .infinity, alignment: .leading)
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
        FlowLayout(spacing: 4, lineSpacing: 4) {
            ForEach(Array(legs.enumerated()), id: \.offset) { i, leg in
                HStack(spacing: 4) {
                    if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
                    RouteBadge(name: leg.routeName, isInterCity: leg.isInterCity)
                }
            }
        }
    }
}

struct RouteBadge: View {
    let name: String
    var isInterCity = false
    var body: some View {
        let tint: Color = isInterCity ? .interCity : .blue
        HStack(spacing: 3) {
            if isInterCity { Image(systemName: "bus.doubledecker.fill").imageScale(.small) }
            Text(name)
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.12), in: .rect(cornerRadius: 6))
        .foregroundStyle(tint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isInterCity ? "客運 \(name)" : "公車 \(name)")
    }
}

extension Color {
    static let interCity = Color(
        UIColor {
            $0.userInterfaceStyle == .dark
                ? UIColor(red: 0.30, green: 0.71, blue: 0.67, alpha: 1) : UIColor(red: 0, green: 0.47, blue: 0.42, alpha: 1)
        })
}

struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + s.width <= width {
                rows[rows.count - 1] = (last.items + [i], last.width + spacing + s.width, max(last.height, s.height))
            } else {
                rows.append(([i], s.width, s.height))
            }
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal.width ?? .infinity, subviews)
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - s.height) / 2), proposal: .unspecified)
                x += s.width + spacing
            }
            y += row.height + lineSpacing
        }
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
        case .scheduled:
            Label("時刻表：約 \(max(1, Int(leg.wait / 60))) 分後到站", systemImage: "calendar")
                .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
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
