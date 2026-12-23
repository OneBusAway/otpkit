//
//  RailRowContentViews.swift
//  OTPKit
//
//  Created by Claude on 7/28/26.
//

import SwiftUI

// swiftlint:disable file_length

// The content column of each rail row kind. The views are state-aware: done
// rows collapse to one line, current boarding/riding rows expand into the
// tinted NowCard, and a focused boarding row shows its full detail inside the
// neutral dark FocusedCard outline.

// MARK: - Shared helpers

enum RailText {
    /// The rider-facing route name for a transit leg ("C Line", "2").
    static func routeName(_ leg: Leg) -> String {
        leg.riderFacingRouteName
    }

    /// The pre-trip instruction: "Start walking at 9:38 PM to catch the C Line"
    /// when the trip opens with a walk toward transit, otherwise plain
    /// "Leave at 9:38 PM".
    static func leaveInstruction(_ progress: TripProgress) -> String {
        let startTime = Formatters.formatDateToTime(progress.legs.first?.startTime ?? progress.itinerary.startTime)
        if let firstLeg = progress.legs.first, firstLeg.transitLeg != true,
           let firstTransit = progress.legs.first(where: { $0.transitLeg == true }) {
            return OTPLoc("rail.start_walking_fmt",
                          comment: "Pre-trip instruction: when to start walking and which route it catches",
                          startTime, routeName(firstTransit))
        }
        return OTPLoc("rail.leave_at_fmt", comment: "Pre-trip instruction: when to leave", startTime)
    }

    /// What to say while waiting to board: a live countdown when the data is
    /// real-time, the scheduled departure otherwise. That gate is a product
    /// rule, so it lives here once.
    static func boardingCountdown(for leg: Leg, now: Date) -> SpokenText {
        let seconds = leg.startTime.timeIntervalSince(now)
        if seconds > 0, leg.realTime == true {
            return .countdown(seconds) {
                OTPLoc("rail.arriving_in_fmt",
                       comment: "Countdown until the vehicle arrives at the rider's stop", $0)
            }
        }
        return SpokenText(OTPLoc("rail.departs_at_fmt",
                                 comment: "Scheduled departure time of the vehicle",
                                 Formatters.formatDateToTime(leg.startTime)))
    }

    /// The tip's countdown before the trip: "1m" on screen, "Leave in 1 minute" spoken.
    static func leaveCountdown(seconds: TimeInterval) -> SpokenText {
        let text = SpokenText.countdown(seconds)
        return SpokenText(shown: text.shown,
                          spoken: OTPLoc("rail.leave_in_fmt", comment: "Countdown until the rider must leave", text.spoken))
    }

    /// The tip's countdown on a walk: "2m" on screen, "2 minutes left" spoken.
    static func timeLeft(seconds: TimeInterval) -> SpokenText {
        let text = SpokenText.countdown(seconds)
        return SpokenText(shown: text.shown,
                          spoken: OTPLoc("rail.time_left_fmt", comment: "Time remaining until arrival", text.spoken))
    }

    /// The rider-facing name of a rental place, or nil when the feed sent a known
    /// placeholder that must never reach the UI. Same predicate as
    /// `Leg.riderFacingName(of:)`, different policy: these rows hide the line
    /// instead of substituting a generic.
    static func rentalPlaceName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.isRentalPlaceholderName else { return nil }
        return trimmed
    }

    /// "12 stops" / "1 stop".
    static func stops(_ count: Int) -> String {
        count == 1
            ? OTPLoc("rail.stop_one", comment: "A ride of exactly one stop")
            : OTPLoc("rail.stops_fmt", comment: "Number of stops on a transit ride", count)
    }

    /// Where the rider's vehicle is, from its live position: "3 stops away",
    /// "1 stop away", "Your stop is next" or "At your stop". Nil once it has passed
    /// the rider's stop, or when the server didn't say which stop it is near.
    static func vehicleStatus(_ vehicle: LegVehicle) -> String? {
        guard let stopsAway = vehicle.stopsAway else { return nil }
        switch stopsAway {
        case 0 where vehicle.isStopped:
            return OTPLoc("rail.vehicle_at_stop", comment: "The rider's vehicle is standing at the rider's stop")
        case 0:
            return OTPLoc("rail.vehicle_stop_next", comment: "The rider's vehicle is heading to the rider's stop next")
        case 1:
            return OTPLoc("rail.vehicle_one_stop_away", comment: "The rider's vehicle is one stop from the rider's stop")
        default:
            return OTPLoc("rail.vehicle_stops_away_fmt",
                          comment: "How many stops the rider's vehicle is from the rider's stop", stopsAway)
        }
    }

    /// The title of the rider's vehicle on the map: where it is, or, once it has
    /// passed the rider's stop, that its location is live.
    static func vehicleMapTitle(_ vehicle: LegVehicle) -> String {
        vehicleStatus(vehicle)
            ?? OTPLoc("map.vehicle_live", comment: "Map label of a vehicle on the trip drawn at its live location")
    }

    /// "4 stops to go" / "1 stop to go".
    static func stopsToGo(_ count: Int) -> String {
        count == 1
            ? OTPLoc("rail.one_stop_to_go", comment: "One stop until the rider gets off")
            : OTPLoc("rail.stops_to_go_fmt", comment: "Stops until the rider gets off", count)
    }

    /// Wait description after a leg: "Wait 6m for Route 2", using the same-stop
    /// variant when no street crossing is needed.
    static func waitDescription(progress: TripProgress, afterLegAt index: Int) -> SpokenText? {
        guard let wait = progress.waitAfterLeg(at: index),
              index + 1 < progress.legs.count,
              progress.legs[index + 1].transitLeg == true else {
            return nil
        }

        let nextRoute = routeName(progress.legs[index + 1])
        if progress.isSameStopTransfer(fromLegAt: index) {
            return .duration(Int(wait)) {
                OTPLoc("rail.wait_same_stop_fmt",
                       comment: "Wait duration; the next route leaves from the same stop",
                       $0, nextRoute)
            }
        }
        return .duration(Int(wait)) {
            OTPLoc("rail.wait_for_fmt", comment: "Wait duration for the next route", $0, nextRoute)
        }
    }
}

// MARK: - Walk rows

/// "Walk 0.2 mi to Fauntleroy Way SW & SW Myrtle St" — with turn-by-turn
/// sub-steps expanded only when this is the current or focused row.
struct WalkRowContent: View {
    let leg: Leg
    let state: RailRow.State
    let isExpanded: Bool
    @Environment(\.otpTheme) private var theme

    var body: some View {
        if state == .done {
            Text(OTPLoc("rail.walked_done_fmt",
                        comment: "Collapsed row for a finished walking leg",
                        Formatters.formatDistance(Int(leg.distance))))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(OTPLoc("rail.walk_fmt",
                            comment: "Walking instruction: distance, then destination",
                            Formatters.formatDistance(Int(leg.distance)), leg.riderFacingToName))
                    .font(.body.weight(.semibold))

                Text(SpokenText.duration(leg.duration) {
                    OTPLoc("rail.about_duration_fmt", comment: "Approximate duration of a walking leg", $0)
                })
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if isExpanded, let steps = leg.steps, !steps.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                            Text(step.localizedInstruction)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                        }
                    }
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(theme.primaryColor.opacity(0.3))
                            .frame(width: 2)
                    }
                    .padding(.top, 8)
                }
            }
        }
    }

}

// MARK: - Board rows

/// Boarding point of a transit leg: badge + "Board", expanding into the
/// countdown now-card while the rider waits at the stop.
struct BoardRowContent: View {
    let progress: TripProgress
    let legIndex: Int
    let state: RailRow.State
    let isFocused: Bool

    private var leg: Leg { progress.legs[legIndex] }

    var body: some View {
        switch state {
        case .done:
            Text(OTPLoc("rail.boarded_done_fmt",
                        comment: "Collapsed row for a vehicle the rider already boarded",
                        RailText.routeName(leg)))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .current:
            NowCard { waitingDetail }
        case .upcoming:
            if isFocused {
                FocusedCard { focusedDetail }
            } else {
                summary
            }
        }
    }

    /// Two-line summary for an upcoming boarding, with where its vehicle is when it
    /// is the next one the rider boards: on the walk to the stop, that is what matters.
    private var summary: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                RouteBadge(leg: leg)
                Text(OTPLoc("rail.board", comment: "Instruction to board a transit vehicle"))
                    .font(.body.weight(.semibold))
            }
            subtitleLine
            if legIndex == progress.nextBoardingIndex {
                vehicleLine
            }
            laterDepartures
        }
    }

    /// Where this ride's vehicle is, while its live position is current.
    private var vehicleStatus: String? {
        progress.vehicle(onLegAt: legIndex).flatMap(RailText.vehicleStatus)
    }

    /// "3 stops away", with the live location symbol the map draws the vehicle with.
    @ViewBuilder
    private var vehicleLine: some View {
        if let vehicleStatus {
            Label {
                Text(vehicleStatus)
                    .font(.subheadline.weight(.semibold))
            } icon: {
                Image(systemName: OTPAnnotationType.transitVehicle.systemImageName)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The countdown card shown while waiting at the stop. This is where
    /// real-time earns its keep: "Arriving in 1m" instead of "Scheduled at 9:42 PM".
    private var waitingDetail: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                RouteBadge(leg: leg)
                Text(RailText.boardingCountdown(for: leg, now: progress.now))
                    .font(.title3.weight(.semibold))
            }

            vehicleLine
            stopReferenceLine
            rideSummaryLine
            RailAlertsRow(leg: leg)
            laterDepartures
        }
    }

    /// The rides after this one, while the rider waits for it or will reach its stop too
    /// late to catch it.
    @ViewBuilder
    private var laterDepartures: some View {
        if let reason = progress.laterDeparturesReason(forLegAt: legIndex) {
            LaterDeparturesSection(leg: leg, reason: reason, now: progress.now)
        }
    }

    /// Everything OTP knows about the boarding, shown when the rider taps the
    /// row — replaces the old separate detail screen entirely.
    private var focusedDetail: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                RouteBadge(leg: leg)
                Text(OTPLoc("rail.board", comment: "Instruction to board a transit vehicle"))
                    .font(.title3.weight(.semibold))
            }

            stopReferenceLine
            rideSummaryLine

            if legIndex > 0, progress.isSameStopTransfer(fromLegAt: legIndex - 1) {
                Label {
                    Text(OTPLoc("rail.same_stop_note",
                                comment: "The transfer departs from the stop where the rider arrived"))
                        .font(.subheadline)
                } icon: {
                    Image(systemName: "arrow.triangle.turn.up.right.diamond")
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 9))
                .padding(.top, 5)
            }

            RailAlertsRow(leg: leg)
            laterDepartures
        }
    }

    /// Stop name and code in reference position: at the stop, the code is how
    /// you confirm you're at the right pole.
    @ViewBuilder
    private var stopReferenceLine: some View {
        let name = OTPLoc("rail.at_stop_fmt", comment: "The stop the rider boards at", leg.from.name)
        if let code = leg.from.stopCode {
            Text("\(name) · \(OTPLoc("rail.stop_code_fmt", comment: "Agency stop code", code))")
                .font(.subheadline)
        } else {
            Text(name)
                .font(.subheadline)
        }
    }

    @ViewBuilder
    private var rideSummaryLine: some View {
        if let headsign = leg.headsign, let total = progress.totalStops(onLegAt: legIndex) {
            let ride = SpokenText.duration(leg.duration) {
                OTPLoc("rail.ride_stops_duration_fmt",
                       comment: "Stop count and duration of the ride",
                       RailText.stops(total), $0)
            }
            Text(ride.map {
                OTPLoc("rail.toward_stops_fmt", comment: "Vehicle headsign, then ride summary", headsign, $0)
            })
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            subtitleLine
        }
    }

    private var subtitleLine: some View {
        // Without a headsign (some agencies omit it) the stop count or duration
        // still stands on its own — never drop the whole line.
        let stops = progress.totalStops(onLegAt: legIndex).map { SpokenText(RailText.stops($0)) } ??
            SpokenText.duration(leg.duration)
        let text = leg.headsign.map { headsign in
            stops.map { OTPLoc("rail.toward_stops_fmt", comment: "Vehicle headsign, then ride summary", headsign, $0) }
        } ?? stops
        return Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Ride row

/// The synthetic row present only while aboard: "4 stops to go" with the leg's
/// final approach nested inside the now-card, so trip context above and below
/// never disappears.
struct RideRowContent: View {
    let progress: TripProgress
    let legIndex: Int

    private var leg: Leg { progress.legs[legIndex] }

    var body: some View {
        NowCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 9) {
                    RouteBadge(leg: leg)
                    if let remaining = progress.stopsRemaining(onLegAt: legIndex) {
                        Text(RailText.stopsToGo(remaining))
                            .font(.title3.weight(.semibold))
                    }
                }

                Text(OTPLoc("rail.get_off_at_fmt",
                            comment: "The stop where the rider gets off", leg.to.name))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                stopLadder
                RailAlertsRow(leg: leg)

                if let reason = progress.laterDeparturesReason(forLegAt: legIndex) {
                    LaterDeparturesSection(leg: leg, reason: reason, now: progress.now)
                }
            }
        }
    }

    /// The next few stops before alighting, each with its time when the server
    /// sent one. Passed stops drop off as the clock moves, and the final
    /// intermediate stop is emphasized as the "get ready" cue.
    @ViewBuilder
    private var stopLadder: some View {
        let ahead = progress.upcomingStops(onLegAt: legIndex).filter { !$0.isAlighting }
        if !ahead.isEmpty {
            let shown = Array(ahead.prefix(3))
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(shown.enumerated()), id: \.offset) { index, stop in
                    RideStopRow(name: stop.place.name, time: stop.time, emphasized: index == ahead.count - 1)
                }
            }
            .padding(.leading, 12)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill((leg.routeUIColor ?? Color(.systemGray3)).opacity(0.4))
                    .frame(width: 2)
            }
            .padding(.top, 5)
        }
    }
}

/// A transit leg's service alerts at the foot of its card, or nothing when it has none.
/// Inside the rail, the rail holds the sheet; see `OpenServiceAlertsAction`.
struct RailAlertsRow: View {
    let leg: Leg

    @Environment(\.openServiceAlerts) private var openServiceAlerts

    var body: some View {
        if !leg.serviceAlerts.isEmpty {
            ServiceAlertsRow(alerts: leg.serviceAlerts, open: openServiceAlerts)
                .padding(.top, 5)
        }
    }
}

// MARK: - Get off rows

/// "Get off at 3rd Ave & Virginia St", with the wait for the next vehicle as
/// its subtitle.
struct GetOffRowContent: View {
    let progress: TripProgress
    let legIndex: Int
    let state: RailRow.State

    private var leg: Leg { progress.legs[legIndex] }

    var body: some View {
        if state == .done {
            Text(OTPLoc("rail.get_off_at_fmt",
                        comment: "The stop where the rider gets off", leg.to.name))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(OTPLoc("rail.get_off_at_fmt",
                            comment: "The stop where the rider gets off", leg.to.name))
                    .font(.body.weight(.semibold))

                if let wait = RailText.waitDescription(progress: progress, afterLegAt: legIndex) {
                    Text(wait)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                GetOffAlertButton(leg: leg)
            }
        }
    }
}

// MARK: - Rental rows

/// Pickup point of a rental ride: "Pick up rental bike", with the station or
/// vehicle name when the feed provides a real one.
struct PickUpVehicleRowContent: View {
    let leg: Leg
    let state: RailRow.State
    let isExpanded: Bool

    var body: some View {
        if state == .done {
            Text(OTPLoc("rail.picked_up_bike", comment: "Collapsed row for a rental vehicle already picked up"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(OTPLoc("rail.pick_up_bike", comment: "Instruction to pick up the rental bike"))
                    .font(.body.weight(.semibold))

                if let name = RailText.rentalPlaceName(leg.from.name) {
                    Text(name)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if isExpanded {
                    Text(SpokenText.duration(leg.duration) {
                        OTPLoc("rail.ride_distance_duration_fmt",
                               comment: "Distance, then approximate duration of the rental ride",
                               Formatters.formatDistance(Int(leg.distance)), $0)
                    })
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The synthetic row present only while riding a rental: destination and time
/// remaining inside the now-card.
struct RideRentalRowContent: View {
    let progress: TripProgress
    let legIndex: Int

    private var leg: Leg { progress.legs[legIndex] }

    var body: some View {
        NowCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(OTPLoc("rail.ride_bike_to_fmt",
                            comment: "Riding instruction: where the rental ride ends", leg.riderFacingToName))
                    .font(.title3.weight(.semibold))

                Text(SpokenText.duration(leg.duration) {
                    OTPLoc("rail.ride_distance_duration_fmt",
                           comment: "Distance, then approximate duration of the rental ride",
                           Formatters.formatDistance(Int(leg.distance)), $0)
                })
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// "Drop off bike", with the dropoff station named when the ride ends docked.
struct DropOffVehicleRowContent: View {
    let progress: TripProgress
    let legIndex: Int
    let state: RailRow.State

    private var leg: Leg { progress.legs[legIndex] }

    var body: some View {
        if state == .done {
            Text(OTPLoc("rail.drop_off_bike", comment: "Instruction to drop off the rental bike"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(OTPLoc("rail.drop_off_bike", comment: "Instruction to drop off the rental bike"))
                    .font(.body.weight(.semibold))

                if let name = RailText.rentalPlaceName(leg.to.name) {
                    Text(name)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if let wait = RailText.waitDescription(progress: progress, afterLegAt: legIndex) {
                    Text(wait)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Arrive row

/// The final destination row: a solid dark pip and one word.
struct ArriveRowContent: View {
    var body: some View {
        Text(OTPLoc("rail.arrive", comment: "Final row of the trip: arrival at the destination"))
            .font(.body.weight(.semibold))
    }
}

// swiftlint:enable file_length
