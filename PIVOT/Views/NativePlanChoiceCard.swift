import SwiftUI

/// A comparison is only a proposal. Keeping the plan dismisses the comparison locally.
struct NativePlanChoiceCard: View {
    let choice: NativePlanChoice
    let park: FloridaPark
    let checkedAt: Date
    let accept: () -> Void
    @Environment(\.pivotAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var kept = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if kept {
                Label("Plan kept", systemImage: "checkmark.circle").font(.headline)
                    .accessibilityIdentifier("plan-kept")
                Text("\(choice.keep.name) stays in its original spot.").font(.subheadline)
                Button("Review change") { kept = false }
                    .frame(minHeight: 44).accessibilityIdentifier("plan-review")
            } else {
                heading
                if choice.position > 1 {
                    Text("Ride \(choice.position) in your plan · Earlier rides stay in order.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                fixedStop
                Divider()
                option(choice.keep, current: true)
                if let swap = choice.swap, let route = choice.proposedRoute {
                    Divider()
                    option(swap, current: false)
                    Text(consequence(route))
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("plan-swap-effect")
                } else if let reason = choice.reason {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("No swap fits", systemImage: "exclamationmark.triangle")
                            .font(.subheadline.bold())
                        Text(reason).font(.footnote)
                            .accessibilityIdentifier("plan-no-swap")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { actions }.fixedSize(horizontal: true, vertical: false)
                    VStack(spacing: 8) { actions }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(accent)
        .pivotCard()
        .onChange(of: choice.keep.wait) { _, _ in kept = false }
        .onChange(of: choice.swap?.id) { _, _ in kept = false }
        .onChange(of: choice.fixed) { _, _ in kept = false }
    }

    private var heading: some View {
        let title = switch choice.keep.wait {
        case .posted(let wait): "Wait up \(wait - choice.savedWait) min"
        case .down: "Ride down"
        case .closed: "Ride closed"
        case .unknown: "No fresh wait"
        }
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                 : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(title).font(.title3.bold())
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("plan-change")
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Label("Live · \(time(checkedAt))", systemImage: "waveform.path.ecg")
                .font(.caption.bold()).foregroundStyle(accent)
        }
    }

    private var fixedStop: some View {
        let buffer = choice.fixed?.bufferMinutes ?? 0
        return Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(choice.fixedName) · \(time(choice.deadline))").font(.subheadline.weight(.semibold))
                if buffer > 0 {
                    Text("Includes arriving \(buffer) min early").font(.caption).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: choice.fixed == nil ? "flag.checkered" : "calendar")
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan-fixed")
    }

    private func option(_ leg: NativePlanOption, current: Bool) -> some View {
        let onward = leg.transferMinutes.map { "\($0) min walk to \(choice.fixedName) · " } ?? ""
        return VStack(alignment: .leading, spacing: 4) {
            Label(leg.name, systemImage: current ? "location.circle" : "arrow.triangle.swap")
                .font(.headline).foregroundStyle(current ? Color.primary : accent)
                .accessibilityLabel(current ? "Keep \(leg.name)" : "Swap to \(leg.name)")
            Text("\(leg.wait.label) · \(leg.walkMinutes) min walk").font(.subheadline)
            if current {
                Text("Saved wait \(choice.savedWait) min").font(.caption).foregroundStyle(.secondary)
            }
            if let margin = leg.margin {
                if leg.interveningRides > 0 {
                    Text(leg.interveningRides == 1 ? "After 1 more ride" : "After \(leg.interveningRides) more rides")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(onward + impact(margin))
                    .font(.footnote.weight(.medium)).foregroundStyle(margin < 0 ? Color.primary : accent)
            } else {
                Text(leg.wait.isInterrupted ? "Arrival depends on when the ride reopens." : "Arrival can’t be verified.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(current ? "plan-keep-cost" : "plan-swap-cost")
    }

    private func impact(_ margin: Int) -> String {
        guard margin < 0 else { return "\(margin) min to spare" }
        let buffer = choice.fixed?.bufferMinutes ?? 0
        if -margin <= buffer { return "\(-margin) min short of buffer" }
        return "\(-margin - buffer) min late"
    }

    private func consequence(_ route: NativeDayRoute) -> String {
        if let index = route.stops.firstIndex(where: { $0.id == choice.keep.id }) {
            let after = choice.fixed.flatMap { item in
                route.stops[index].arriveAt >= item.endAt ? ", after \(item.title)" : nil
            } ?? ""
            let detail = choice.isMustDo ? "Your must-do stays on the route." : "Other stops stay in order."
            return "\(choice.keep.name) moves to ride \(index + 1)\(after). \(detail)"
        }
        return "\(choice.keep.name) stays in Favorites, off the route. Your fixed stops stay put."
    }

    @ViewBuilder private var actions: some View {
        Button { kept = true } label: { Text("Keep my plan").foregroundStyle(Color.primary) }
            .buttonStyle(.bordered).controlSize(.large)
            .accessibilityIdentifier("plan-keep")
        if choice.proposedRoute != nil {
            Button(action: accept) {
                Text("Swap next stop").fontWeight(.semibold).foregroundStyle(Color.pivotSurface)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .accessibilityHint("Changes the ride order. Undo will be available.")
            .accessibilityIdentifier("plan-swap")
        }
    }

    private func time(_ date: Date) -> String { ParkTimeFormatter.time(date, timeZone: park.timeZone) }
}
