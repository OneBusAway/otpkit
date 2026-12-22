//
//  TipContentView.swift
//  OTPKit
//
//  Created by Claude on 7/28/26.
//

import SwiftUI

/// The 160pt tip detent: one instruction, a live countdown, and trip progress.
/// The map above does the wayfinding; this stays glanceable at arm's length.
///
/// The ‹ › stepper keeps the one thing riders already knew from the old pager —
/// stepping leg by leg — but as a real hit target. The progress bar doubles as
/// the stepper's track: elapsed fill shows where `currentLeg` is, the outlined
/// segment is `focusedLeg`, so the two cursors are never ambiguous.
struct TipContentView: View {
    let trip: Trip
    let progress: TripProgress
    @Binding var focusedLegIndex: Int?
    /// Set by the sheet when a button that had VoiceOver's focus collapsed it to
    /// this view and disappeared; the instruction takes the focus instead.
    var focusInstruction: Binding<Bool> = .constant(false)

    @AccessibilityFocusState private var instructionFocused: Bool

    @Environment(\.otpTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility sizes the detent grows (see TipDetent), and anything
        // still taller scrolls rather than clips.
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView { tipBody }
        } else {
            tipBody
        }
    }

    private var tipBody: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                stepperButton(systemImage: "chevron.left",
                              label: OTPLoc("rail.previous_step", comment: "Steps the trip panel back one leg"),
                              enabled: canStepBack) {
                    step(by: -1)
                }

                instructionContent
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityFocused($instructionFocused)

                stepperButton(systemImage: "chevron.right",
                              label: OTPLoc("rail.next_step", comment: "Steps the trip panel forward one leg"),
                              enabled: canStepForward) {
                    step(by: 1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            Spacer(minLength: 8)

            VStack(spacing: 7) {
                TripProgressBarView(progress: progress, focusedLegIndex: focusedLegIndex)

                LargeTextStack {
                    Text(footerLeadingText)
                        .foregroundStyle(.secondary)
                    Spacer()
                    footerTrailing
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.footnote)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
        }
        .onAppear(perform: takeRequestedFocus)
    }

    // MARK: - Instruction

    /// Two lines keep the bar short. At the accessibility sizes the bar is taller and
    /// two lines hold only a few words, so there the whole instruction shows.
    private var titleLineLimit: Int? {
        LargeTextLayout.stacksControls(at: dynamicTypeSize) ? nil : 2
    }

    @ViewBuilder
    private var instructionContent: some View {
        if let focusedLegIndex, focusedLegIndex < progress.legs.count {
            legPreview(progress.legs[focusedLegIndex])
        } else {
            liveInstruction
        }
    }

    /// What to do right now, driven by the trip phase.
    @ViewBuilder
    private var liveInstruction: some View {
        switch progress.phase {
        case .notStarted:
            TipInstructionRow {
                walkIcon
                title(RailText.leaveInstruction(progress),
                      subtitle: trip.destination.title)
                trailingCountdown(RailText.leaveCountdown(seconds: progress.secondsUntilStart), color: theme.primaryColor)
            }

        case .walking(let index):
            let leg = progress.legs[index]
            TipInstructionRow {
                walkIcon
                title(OTPLoc("rail.walk_fmt",
                             comment: "Walking instruction: distance, then destination",
                             Formatters.formatDistance(Int(leg.distance)), leg.riderFacingToName),
                      subtitle: progress.currentStep(onLegAt: index)?.localizedInstruction)
                trailingCountdown(RailText.timeLeft(seconds: leg.endTime.timeIntervalSince(progress.now)), color: theme.primaryColor)
            }

        case .waiting(let index):
            let leg = progress.legs[index]
            if leg.isRentalRide {
                TipInstructionRow {
                    bikeIcon
                    title(OTPLoc("rail.pick_up_bike", comment: "Instruction to pick up the rental bike"),
                          subtitle: RailText.rentalPlaceName(leg.from.name))
                    trailingTime(leg.startTime, status: nil)
                }
            } else {
                TipInstructionRow {
                    RouteBadge(leg: leg)
                    title(RailText.boardingCountdown(for: leg, now: progress.now),
                          subtitle: SpokenText(OTPLoc("rail.at_stop_fmt",
                                                      comment: "The stop the rider boards at", leg.from.name)))
                    trailingTime(leg.startTime, status: leg.departureStatus)
                }
            }

        case .riding(let index):
            let leg = progress.legs[index]
            if leg.isRentalRide {
                TipInstructionRow {
                    bikeIcon
                    title(OTPLoc("rail.ride_bike_to_fmt",
                                 comment: "Riding instruction: where the rental ride ends",
                                 leg.riderFacingToName),
                          subtitle: OTPLoc("rail.drop_off_bike",
                                           comment: "Instruction to drop off the rental bike"))
                    trailingTime(leg.endTime, status: nil)
                }
            } else {
                TipInstructionRow {
                    RouteBadge(leg: leg)
                    title(progress.stopsRemaining(onLegAt: index).map(RailText.stopsToGo) ?? RailText.routeName(leg),
                          subtitle: OTPLoc("rail.get_off_at_fmt",
                                           comment: "The stop where the rider gets off", leg.to.name))
                    trailingTime(leg.endTime, status: leg.arrivalStatus)
                }
            }

        case .arrived:
            TipInstructionRow {
                walkIcon
                title(OTPLoc("rail.arrived", comment: "The rider has reached the destination"),
                      subtitle: trip.destination.title)
            }
        }
    }

    /// The focused (previewed) leg, when the stepper has moved off "now".
    @ViewBuilder
    private func legPreview(_ leg: Leg) -> some View {
        TipInstructionRow {
            if leg.transitLeg == true {
                RouteBadge(leg: leg).accessibilityHidden(true) // The title says the route.
                title(SpokenText(shown: RailText.routeName(leg), spoken: PlannerSpeech.route(leg)),
                      subtitle: SpokenText(leg.headsign.map {
                          OTPLoc("rail.toward_fmt", comment: "Vehicle headsign", $0)
                      } ?? leg.to.name))
            } else if leg.isRentalRide {
                bikeIcon
                title(SpokenText(OTPLoc("rail.ride_bike_to_fmt",
                                        comment: "Riding instruction: where the rental ride ends",
                                        leg.riderFacingToName)),
                      subtitle: .duration(leg.duration) {
                          OTPLoc("rail.about_duration_fmt", comment: "Approximate duration of a walking leg", $0)
                      })
            } else {
                walkIcon
                title(SpokenText(OTPLoc("rail.walk_fmt",
                                        comment: "Walking instruction: distance, then destination",
                                        Formatters.formatDistance(Int(leg.distance)), leg.riderFacingToName)),
                      subtitle: .duration(leg.duration) {
                          OTPLoc("rail.about_duration_fmt", comment: "Approximate duration of a walking leg", $0)
                      })
            }
            trailingTime(leg.startTime, status: nil)
        }
    }

    // MARK: - Pieces

    private var walkIcon: some View {
        modeIcon("figure.walk", background: Color(.label))
    }

    private var bikeIcon: some View {
        modeIcon("bicycle", background: .otpRentalPurple)
    }

    private func modeIcon(_ systemName: String, background: Color) -> some View {
        Image(systemName: systemName)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            // At least 32 points: at the largest text sizes the symbol outgrows that.
            .frame(minWidth: 32, minHeight: 32)
            .background(background, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }

    private func title(_ text: SpokenText, subtitle: SpokenText?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(text)
                .font(.title3.weight(.semibold))
                .lineLimit(titleLineLimit)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(titleLineLimit)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func trailingCountdown(_ text: SpokenText, color: Color) -> some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .foregroundStyle(color)
            .fixedSize()
    }

    private func trailingTime(_ time: Date, status: RealTimeStatus?) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(Formatters.formatDateToTime(time))
                .font(.title3.weight(.semibold))
            if let status {
                Text(status.localizedDescription)
                    .font(.caption)
                    .foregroundStyle(status.color)
            }
        }
        .fixedSize()
    }

    private func stepperButton(systemImage: String, label: String, enabled: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(width: 30, height: 30)
                .background(
                    enabled ? theme.primaryColor.opacity(0.12) : Color(.systemGray5),
                    in: Circle()
                )
                .foregroundStyle(enabled ? theme.primaryColor : Color(.systemGray3))
        }
        .frame(width: 44, height: 44)
        .accessibilityLabel(label)
        .disabled(!enabled)
        .padding(.top, 2)
    }

    // MARK: - Stepper Logic

    private var currentLegIndex: Int? {
        switch progress.phase {
        case .notStarted:
            return progress.legs.isEmpty ? nil : 0
        case .arrived:
            return progress.legs.isEmpty ? nil : progress.legs.count - 1
        default:
            return progress.phase.legIndex
        }
    }

    /// ‹ is dimmed at the current leg rather than wrapping — a rider mid-trip
    /// has no reason to step backward into completed legs.
    private var canStepBack: Bool {
        guard let currentLegIndex else { return false }
        return (focusedLegIndex ?? currentLegIndex) > currentLegIndex
    }

    private var canStepForward: Bool {
        guard let currentLegIndex else { return false }
        return (focusedLegIndex ?? currentLegIndex) < progress.legs.count - 1
    }

    private func step(by delta: Int) {
        guard let currentLegIndex else { return }
        // Only prevent stepping backward into completed legs; stepping forward
        // from an already-focused past leg should still advance back toward now.
        let minIndex = delta < 0 ? currentLegIndex : 0
        let next = (focusedLegIndex ?? currentLegIndex) + delta
        guard next >= minIndex, next < progress.legs.count else { return }
        focusedLegIndex = next == currentLegIndex ? nil : next
    }
}

// MARK: - VoiceOver

private extension TipContentView {
    /// Takes the focus the sheet asked for, a turn later, so the instruction
    /// is in the accessibility tree by then.
    func takeRequestedFocus() {
        guard focusInstruction.wrappedValue else { return }
        focusInstruction.wrappedValue = false
        DispatchQueue.main.async { instructionFocused = true }
    }

    /// A title and subtitle with no duration in them.
    func title(_ text: String, subtitle: String?) -> some View {
        title(SpokenText(text), subtitle: subtitle.map { SpokenText($0) })
    }
}

// MARK: - Footer & Copy

private extension TipContentView {
    var footerLeadingText: SpokenText {
        let current = currentLegIndex ?? 0
        let stepNumber = (focusedLegIndex ?? current) + 1

        if focusedLegIndex != nil {
            return SpokenText(OTPLoc("rail.step_of_previewing_fmt",
                                     comment: "Stepper position while previewing a future leg",
                                     stepNumber, progress.legs.count))
        }

        // Name the next boarding so the footer answers "what's next."
        if let nextTransitIndex = progress.nextBoardingIndex {
            let nextLeg = progress.legs[nextTransitIndex]
            return currentActivity.map {
                OTPLoc("rail.next_leg_fmt",
                       comment: "Current activity, then the next route and its time",
                       $0,
                       RailText.routeName(nextLeg),
                       Formatters.formatDateToTime(nextLeg.startTime))
            }
        }
        return SpokenText(OTPLoc("rail.last_step", comment: "The rider is on the trip's final step"))
    }

    /// The footer's leading word: the live activity, or the leave-in countdown
    /// before the trip starts — pre-trip, nobody is "Walking" yet.
    var currentActivity: SpokenText {
        if progress.phase == .notStarted {
            return .countdown(progress.secondsUntilStart) {
                OTPLoc("rail.leave_in_fmt", comment: "Countdown until the rider must leave", $0)
            }
        }
        return SpokenText(progress.localizedActivityName
            ?? OTPLoc("rail.now_walking", comment: "The rider is currently walking"))
    }

    @ViewBuilder
    var footerTrailing: some View {
        if focusedLegIndex != nil {
            Button {
                focusedLegIndex = nil
            } label: {
                Text(OTPLoc("rail.back_to_now", comment: "Returns the panel to the rider's current step"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(theme.primaryColor)
            }
        } else {
            Text(arrivalFooterText)
                .foregroundStyle(.secondary)
        }
    }

    /// "Arrive 10:29 PM" with the time bolded in place, so locales that put
    /// the placeholder first (e.g. zh-Hans "%@ 到达") keep their word order.
    var arrivalFooterText: AttributedString {
        let time = Formatters.formatDateToTime(progress.itinerary.endTime)
        var text = AttributedString(
            OTPLoc("rail.arrive_time_fmt", comment: "Trailing arrival time", time)
        )
        if let range = text.range(of: time) {
            text[range].font = .footnote.bold()
        }
        return text
    }

}
