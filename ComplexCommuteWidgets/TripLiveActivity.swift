import ActivityKit
import CommuteCore
import SwiftUI
import WidgetKit

/// The trip in progress, wherever the app isn't: Lock Screen, Dynamic Island, and the Watch's Smart Stack.
/// Everywhere, the Arrive By bar comes first and biggest; the next instruction and the departures from a
/// change are what's under it.
struct TripLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            TripActivityView(glance: context.state, isStale: context.isStale)
        } dynamicIsland: { context in
            let glance = context.state
            let tint = glance.progress?.standing.tint ?? .accentColor
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StandingLabel(glance: glance)
                        .font(.subheadline.weight(.semibold))
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Group {
                        if let progress = glance.progress {
                            Text("\(progress.shortDelta) · by \(progress.target.clockTime)")
                                .foregroundStyle(tint)
                        } else {
                            Text(glance.destination)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    // A choice of ways onward comes first; otherwise the manual buttons, and when they're up, the
                    // departures make way for them.
                    let boarding = glance.isFinished ? nil : glance.boarding
                    let decision = glance.isFinished || boarding != nil ? nil : glance.decision
                    let showsActions = decision == nil && boarding == nil && !glance.actions.isEmpty && !glance.isFinished
                    VStack(alignment: .leading, spacing: 8) {
                        if let progress = glance.progress {
                            ArriveByTrack(progress: progress, height: decision == nil && boarding == nil ? 10 : 6, labels: .none)
                        }
                        if let boarding {
                            BoardingHeaderRow(boarding: boarding, instruction: glance.instruction)
                            BoardingButtons(boarding: boarding)
                        } else if let decision {
                            if decision.isAssumed { AssumedRow() } else { CompactInstructionRow(instruction: glance.instruction) }
                            BranchButtons(decision: decision)
                        } else {
                            InstructionRow(instruction: glance.instruction, showsDetail: glance.connections == nil || showsActions)
                            if showsActions {
                                TripActionsRow(glance: glance)
                            } else if let board = glance.connections {
                                ConnectionBoardRow(board: board, badgeHeight: 16, showsStation: false)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                // The bar in miniature; the step's icon only when there's no arrival time to measure against.
                if let progress = glance.progress {
                    ArriveByTrack(progress: progress, height: 5, labels: .none)
                        .frame(width: 40)
                        .padding(.leading, 2)
                } else {
                    InstructionIcon(instruction: glance.instruction, size: 20)
                        .foregroundStyle(tint)
                }
            } compactTrailing: {
                if let progress = glance.progress {
                    Text(progress.shortDelta)
                        .font(.system(.body, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                        .accessibilityLabel(progress.deltaDescription)
                } else {
                    Text(glance.arrival.clockTime)
                        .monospacedDigit()
                }
            } minimal: {
                Image(systemName: glance.progress?.standing.symbol ?? glance.instruction.symbol)
                    .foregroundStyle(tint)
            }
            .keylineTint(tint)
        }
        .supplementalActivityFamilies([.small])
    }
}

private struct TripActivityView: View {
    let glance: TripGlance
    let isStale: Bool

    @Environment(\.activityFamily) private var family

    var body: some View {
        switch family {
        case .small:
            WristActivityView(glance: glance, isStale: isStale)
                .activityBackgroundTint(glance.progress.map { $0.standing.tint.opacity(0.22) })
        default:
            lockScreen
                .activityBackgroundTint(glance.progress.map { $0.standing.tint.opacity(0.16) })
        }
    }

    /// iOS gives a Lock Screen Live Activity 160 points and cuts off whatever doesn't fit, top and bottom
    /// alike. Four rows fit: the standing, the bar, the step, and the departures as one line of times.
    /// With a choice of ways onward, the two of them are buttons here: the bar slims down, the step goes onto
    /// one line and the departures (which the buttons say better) make way, so it all still fits.
    /// The next three vehicles from the boarding at hand take the same room, and come before either: tap the one
    /// you get on.
    /// The other manual buttons are the Dynamic Island's; there's no room for them here.
    private var lockScreen: some View {
        let boarding = glance.isFinished ? nil : glance.boarding
        let decision = glance.isFinished || boarding != nil ? nil : glance.decision
        let isCompact = decision != nil || boarding != nil
        return VStack(alignment: .leading, spacing: isCompact ? 6 : 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    StandingLabel(glance: glance)
                        .font(glance.progress == nil ? .system(.title3, design: .rounded, weight: .bold) : .headline)
                    Spacer(minLength: 0)
                    Group {
                        if isStale, !glance.isFinished {
                            Text("Open Commute to update")
                                .foregroundStyle(.secondary)
                        } else if let progress = glance.progress {
                            Text("\(progress.deltaDescription) · by \(progress.target.clockTime)")
                                .foregroundStyle(progress.standing.tint)
                        } else {
                            Text(glance.destination)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                }
                if let progress = glance.progress {
                    ArriveByTrack(progress: progress, height: isCompact ? 6 : 10, labels: .none)
                }
            }
            if let boarding {
                BoardingHeaderRow(boarding: boarding, instruction: glance.instruction)
                BoardingButtons(boarding: boarding)
            } else if let decision {
                if decision.isAssumed { AssumedRow() } else { CompactInstructionRow(instruction: glance.instruction) }
                BranchButtons(decision: decision)
            } else {
                // The departures stand in for the instruction's detail, which they say more usefully
                // ("then Q" becomes when each Q goes).
                InstructionRow(instruction: glance.instruction, showsDetail: glance.connections == nil)
                if let board = glance.connections {
                    ConnectionBoardRow(board: board, showsHeading: false)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, isCompact ? 10 : 12)
        .opacity(isStale && !glance.isFinished ? 0.6 : 1)
    }
}

/// "On Time" against an arrival time; without one, the arrival time itself stands in.
private struct StandingLabel: View {
    let glance: TripGlance

    var body: some View {
        if let progress = glance.progress {
            Label(progress.isFinal ? "Arrived" : progress.standing.label, systemImage: progress.standing.symbol)
                .labelStyle(TintedIconLabelStyle(tint: progress.standing.tint))
                .lineLimit(1)
        } else {
            Text(glance.isFinished ? "Arrived \(glance.arrival.clockTime)" : "Arrive \(glance.arrival.clockTime)")
                .lineLimit(1)
        }
    }
}

/// The manual backup to the geofences and the location: say you're at the station or aboard, or that
/// it left without you, from the Dynamic Island.
private struct TripActionsRow: View {
    let glance: TripGlance

    var body: some View {
        if !glance.actions.isEmpty, !glance.isFinished {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ForEach(glance.actions, id: \.self) { action in
                    Button(intent: TripActionIntent(action)) {
                        Label(action.title(for: glance.vehicle), systemImage: action.symbol(for: glance.vehicle))
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(action == .missed ? .secondary : .accentColor)
                }
            }
        }
    }
}

private struct TintedIconLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(tint)
            configuration.title
        }
    }
}

private struct InstructionRow: View {
    let instruction: TripInstruction
    var showsDetail = true

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            InstructionIcon(instruction: instruction, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(instruction.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityLabel(instruction.spokenTitle)
                DeadlineText(instruction: instruction)
                    .font(.footnote)
                    .lineLimit(1)
                if showsDetail, let detail = instruction.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// Shown aboard by the clock alone: say so where the step would be, so the buttons under it read as the question they are.
private struct AssumedRow: View {
    var body: some View {
        Label("Going by the clock. Which are you on?", systemImage: "clock.badge.questionmark")
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// The step on one line, where the ways onward need the room under it.
private struct CompactInstructionRow: View {
    let instruction: TripInstruction

    var body: some View {
        HStack(spacing: 6) {
            InstructionIcon(instruction: instruction, size: 18)
            Text(instruction.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityLabel(instruction.spokenTitle)
            Spacer(minLength: 4)
            if let deadline = instruction.deadline {
                Text(deadline.clockTime)
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(instruction.deadlineLabel.map { "\($0) \(deadline.clockTime)" } ?? deadline.clockTime)
            }
        }
    }
}

/// The two best ways on from the next boarding, each a button: the lines it rides, when the first leaves and
/// when it gets there. Tapping one takes it, without opening the app.
private struct BranchButtons: View {
    let decision: DecisionGlance

    var body: some View {
        HStack(spacing: 8) {
            ForEach(decision.options) { option in
                Button(intent: ChooseBranchIntent(option.id)) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 3) {
                            ForEach(Array(option.routes.enumerated()), id: \.offset) { index, route in
                                if index > 0 {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                RouteLabelBadge(route: route, height: 17)
                            }
                        }
                        // No green for a live time here: the card behind is tinted green as often as not.
                        Text(!decision.isAssumed ? "\(option.departs.clockTime) → \(option.arrival.clockTime)"
                             : option.id == decision.options.first?.id ? "Yes, on this" : "On this instead")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.12), in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(decision.isAssumed
                    ? "I'm on the \(option.routes.first?.name ?? "") from \(decision.station)"
                    : "Take \(option.routes.map(\.name).joined(separator: ", then ")) from \(decision.station). Leaves \(option.departs.clockTime), arrives \(option.arrival.clockTime).")
            }
        }
    }
}

/// What the three buttons under it are for. Aboard a vehicle with a change coming, the stop to get off at
/// stays; otherwise the step's place, and the ask.
private struct BoardingHeaderRow: View {
    let boarding: BoardingGlance
    let instruction: TripInstruction

    var body: some View {
        if boarding.isAboard {
            Label("Which \((boarding.vehicle ?? .train).title.lowercased()) are you on?", systemImage: "hand.tap")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        } else if instruction.kind == .ride {
            CompactInstructionRow(instruction: instruction)
        } else {
            HStack(spacing: 6) {
                InstructionIcon(instruction: instruction, size: 18)
                Text(instruction.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityLabel(instruction.spokenTitle)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                Text("Tap the one you board")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }
}

/// The next three vehicles going the rider's way, soonest first, each a button: the line, how long until it
/// leaves (counting down by itself between the app's updates) and when. Tapping one says it is the one boarded.
private struct BoardingButtons: View {
    let boarding: BoardingGlance

    var body: some View {
        HStack(spacing: 6) {
            ForEach(boarding.options) { option in
                Button(intent: BoardVehicleIntent(option.id)) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            RouteLabelBadge(route: option.route, height: 17)
                            Spacer(minLength: 0)
                            if option.isPicked {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                            } else if option.isRealtime {
                                Image(systemName: "dot.radiowaves.up.forward")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Countdown(to: option.departs, countsSeconds: false).text
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                        Text(option.departs.clockTime)
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(option.isPicked ? 0.3 : 0.12), in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(option.isPicked ? "Getting on" : "I'm getting on") the \(option.departs.clockTime) \(option.route.name)\(option.headsign.map { " toward \($0)" } ?? "") from \(boarding.station)\(option.isRealtime ? ", live" : "")")
            }
        }
    }
}

#Preview("Lock Screen", as: .content, using: TripActivityAttributes(destination: "Office")) {
    TripLiveActivity()
} contentStates: {
    TripGlance(destination: "Office",
               instruction: TripInstruction(kind: .board, mode: .transit, title: "Board at Canal St",
                                            route: RouteLabel(name: "Q", colorHex: "FCCC0A", textColorHex: "000000"), deadline: .now + 190),
               arrival: .now + 1_800, arriveBy: .now + 2_040,
               boarding: BoardingGlance(station: "Canal St", options: [
                   .init(id: "n1", route: RouteLabel(name: "N", colorHex: "FCCC0A", textColorHex: "000000"), departs: .now + 130, isRealtime: true),
                   .init(id: "q1", route: RouteLabel(name: "Q", colorHex: "FCCC0A", textColorHex: "000000"), departs: .now + 310, isRealtime: true, isPicked: true),
                   .init(id: "q2", route: RouteLabel(name: "Q", colorHex: "FCCC0A", textColorHex: "000000"), departs: .now + 790),
               ]))
    TripGlance(destination: "205 Third Ave",
               instruction: TripInstruction(kind: .travel, mode: .walk, title: "Walk to LaGuardia Terminal B", deadline: .now + 240),
               arrival: .now + 3_000, arriveBy: .now + 3_000,
               decision: DecisionGlance(station: "LaGuardia Terminal B", options: [
                   BranchGlance(id: "q70", routes: [RouteLabel(name: "Q70-SBS", colorHex: "00AEEF", textColorHex: "FFFFFF"),
                                                    RouteLabel(name: "E", colorHex: "0039A6", textColorHex: "FFFFFF"),
                                                    RouteLabel(name: "6", colorHex: "00933C", textColorHex: "FFFFFF")],
                                departs: .now + 300, arrival: .now + 3_000, isRealtime: true),
                   BranchGlance(id: "m60", routes: [RouteLabel(name: "M60-SBS", colorHex: "00AEEF", textColorHex: "FFFFFF"),
                                                    RouteLabel(name: "N", colorHex: "FCCC0A", textColorHex: "000000")],
                                departs: .now + 420, arrival: .now + 3_240),
               ]))
    TripGlance(destination: "Office",
               instruction: TripInstruction(kind: .board, mode: .transit, title: "Board at Canal St", detail: "toward 96 St · on time",
                                            route: RouteLabel(name: "Q", colorHex: "FCCC0A", textColorHex: "000000"), deadline: .now + 190),
               arrival: .now + 1_800, arriveBy: .now + 2_040)
    TripGlance(destination: "Office",
               instruction: TripInstruction(kind: .travel, mode: .drive, title: "Drive to Metropark", detail: "Then NEC 8:42 AM · tight", deadline: .now + 600),
               arrival: .now + 3_600, arriveBy: .now + 3_100)
    TripGlance(destination: "Office",
               instruction: TripInstruction(kind: .ride, mode: .transit, title: "Exit at Canal St", detail: "2 stops · then Q",
                                            route: RouteLabel(name: "6", colorHex: "00933C", textColorHex: "FFFFFF"), deadline: .now + 240),
               arrival: .now + 1_500, arriveBy: .now + 1_560,
               connections: ConnectionBoard(station: "Canal St", toward: "57 St", departures: [
                   .init(route: RouteLabel(name: "N", colorHex: "FCCC0A", textColorHex: "000000"), time: .now + 360, isRealtime: true),
                   .init(route: RouteLabel(name: "Q", colorHex: "FCCC0A", textColorHex: "000000"), time: .now + 540, isRealtime: true, isPlanned: true),
                   .init(route: RouteLabel(name: "Q", colorHex: "FCCC0A", textColorHex: "000000"), time: .now + 1_020),
               ]))
    TripGlance(destination: "Office",
               instruction: TripInstruction(kind: .ride, mode: .transit, title: "Exit at 57 St", detail: "3 stops · then walk to Office",
                                            route: RouteLabel(name: "Q", colorHex: "FCCC0A", textColorHex: "000000"), deadline: .now + 540),
               arrival: .now + 900)
}
