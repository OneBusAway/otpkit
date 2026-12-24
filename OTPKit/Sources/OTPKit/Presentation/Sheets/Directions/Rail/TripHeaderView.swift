//
//  TripHeaderView.swift
//  OTPKit
//
//  Created by Claude on 7/28/26.
//

import SwiftUI

/// The destination header pinned above the rail: name + arrival + duration.
/// It never scrolls, because it's the only thing a rider checks more than once —
/// it is always the answer to "am I going to make it."
struct TripHeaderView: View {
    let trip: Trip
    let progress: TripProgress

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if LargeTextLayout.stacksControls(at: dynamicTypeSize) {
                // Over the end of the arrival row, which keeps it free: beside the whole
                // header, the button took the width of a destination already cut short.
                ZStack(alignment: Alignment(horizontal: .trailing, vertical: .arrivalRow)) {
                    summary(stackedLayout)
                    shareButton
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    summary(rowLayout)
                    shareButton
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// The header as one element for VoiceOver. The share button stays out of it: the
    /// combined element would swallow it.
    private func summary(_ layout: some View) -> some View {
        layout
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
    }

    /// Shares the times the rail shows, live ones included.
    private var shareButton: some View {
        TripShareLink(origin: trip.origin, destination: trip.destination, itinerary: progress.itinerary,
                      iconOnly: true)
    }

    private var rowLayout: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                destinationLabel

                arrivalTime(stacked: false)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 1) {
                Text(remainingText)
                Text(transfersText)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    /// At accessibility sizes one row split the times themselves ("9:3 7"), so each
    /// part gets the full width: destination, arrival, then the trip summary.
    private var stackedLayout: some View {
        VStack(alignment: .leading, spacing: 2) {
            destinationLabel

            HStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    arrivalTime(stacked: false)
                    arrivalTime(stacked: true)
                }
                Spacer(minLength: 0)
                // Keeps the share button's width free, and none of its height: the
                // button may stand a little taller than the time it sits beside.
                TripShareLink.icon
                    .hidden()
                    .frame(height: 0)
            }
            .alignmentGuide(.arrivalRow) { $0[VerticalAlignment.center] }

            Text(summaryLine)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var destinationLabel: some View {
        Text(OTPLoc("rail.arrive_at_fmt",
                    comment: "Header label naming the destination", trip.destination.title))
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    /// The big arrival number. When the last transit leg is running late the
    /// time turns violet and the original schedule stays visible, struck
    /// through — riders need to know how far off plan they are.
    /// `stacked` puts the original time under the new one, for when the two
    /// don't fit on one line.
    @ViewBuilder
    private func arrivalTime(stacked: Bool) -> some View {
        let status = progress.arrivalStatus
        let isLate = { if case .late = status { return true } else { return false } }()
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        layout {
            Text(Formatters.formatDateToTime(progress.itinerary.endTime))
                .font(.title.bold())
                .foregroundStyle(isLate ? status.color : Color.primary)

            if isLate, let delay = progress.legs.last(where: { $0.transitLeg == true })?.arrivalDelay {
                let scheduled = Formatters.formatDateToTime(progress.itinerary.endTime.addingTimeInterval(-Double(delay)))
                Text(scheduled)
                    .font(.body)
                    .strikethrough()
                    .foregroundStyle(.secondary)
                    // The strikethrough is what says this time was the plan.
                    .accessibilityLabel(OTPLoc("rail.scheduled_arrival_fmt",
                                               comment: "Spoken label of the struck-through time a late trip was scheduled to arrive at", scheduled))
            }
        }
    }

    private var remainingText: SpokenText {
        switch progress.phase {
        case .notStarted:
            return .duration(progress.itinerary.duration)
        case .arrived:
            return SpokenText(OTPLoc("rail.arrived", comment: "The rider has reached the destination"))
        default:
            return .duration(Int(progress.secondsRemaining)) {
                OTPLoc("rail.time_left_fmt", comment: "Time remaining until arrival", $0)
            }
        }
    }

    /// The stacked layout's one summary line: "12m · 1 transfer" on screen, and
    /// "12 minutes, 1 transfer" for VoiceOver, as the row layout's two lines read.
    private var summaryLine: SpokenText {
        SpokenText(shown: "\(remainingText.shown) · \(transfersText)",
                   spoken: "\(remainingText.spoken), \(transfersText)")
    }

    private var transfersText: String {
        let transfers = progress.itinerary.transfers
        return transfers == 1
            ? OTPLoc("rail.transfer_one", comment: "Trip has one transfer")
            : OTPLoc("rail.transfers_fmt", comment: "Number of transfers in the trip", transfers)
    }
}

private extension VerticalAlignment {
    /// The arrival time's row, where the share button sits at the accessibility sizes.
    enum ArrivalRow: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat {
            context[VerticalAlignment.center]
        }
    }

    static var arrivalRow: VerticalAlignment { VerticalAlignment(ArrivalRow.self) }
}
