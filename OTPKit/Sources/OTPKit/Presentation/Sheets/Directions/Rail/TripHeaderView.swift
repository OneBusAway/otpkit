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

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(OTPLoc("rail.arrive_at_fmt",
                            comment: "Header label naming the destination", trip.destination.title))
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                arrivalTime
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 1) {
                Text(remainingText)
                Text(transfersText)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// The big arrival number. When the last transit leg is running late the
    /// time turns violet and the original schedule stays visible, struck
    /// through — riders need to know how far off plan they are.
    @ViewBuilder
    private var arrivalTime: some View {
        let status = progress.arrivalStatus
        let isLate = { if case .late = status { return true } else { return false } }()

        HStack(alignment: .firstTextBaseline, spacing: 8) {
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

    private var transfersText: String {
        let transfers = progress.itinerary.transfers
        return transfers == 1
            ? OTPLoc("rail.transfer_one", comment: "Trip has one transfer")
            : OTPLoc("rail.transfers_fmt", comment: "Number of transfers in the trip", transfers)
    }
}
