//
//  TripShareText.swift
//  OTPKit
//
//  Copyright © Open Transit Software Foundation
//  This source code is licensed under the Apache 2.0 license found in the
//  LICENSE file in the root directory of this source tree.
//

import Foundation

/// A trip as plain text, for a rider to send to someone who may not have the app:
/// where it goes, the day, when to leave and arrive, then one numbered step per leg.
///
/// The steps are the legs the trip's directions show (`Itinerary.relevantLegs`), in the
/// directions' own words and formatters, so the message can't disagree with the screen.
/// It carries nothing the rider can't see there: no coordinates, and no stop or trip IDs.
/// The times are the ones in `itinerary`, so during a trip, pass its live times.
struct TripShareText {
    /// "Home to Airport", the message's first line and an email's subject.
    let title: String

    /// The whole message, starting with `title`.
    let text: String

    init(origin: Location?, destination: Location?, itinerary: Itinerary) {
        let legs = itinerary.relevantLegs
        let destinationName = Self.sharedName(of: destination)
        let to = destinationName ?? OTPLoc("map.destination", comment: "The destination of a trip")
        title = Self.sharedName(of: origin).map {
            OTPLoc("share.title_fmt", comment: "Shared trip's title: where it starts, then where it ends", $0, to)
        } ?? OTPLoc("share.title_to_fmt", comment: "Shared trip's title when its start means nothing to the reader", to)

        // The same leave and arrive times as the trip's directions.
        let leave = legs.first?.startTime ?? itinerary.startTime
        let times = [
            OTPLoc("rail.leave_at_fmt", comment: "Pre-trip instruction: when to leave", Formatters.formatDateToTime(leave)),
            OTPLoc("rail.arrive_time_fmt", comment: "Trailing arrival time", Formatters.formatDateToTime(itinerary.endTime))
        ]
        var sections = [[title, Formatters.formatTripDates(from: leave, to: itinerary.endTime), times.joined(separator: " · ")]]

        let steps = legs.indices.map { index in
            Self.lines(for: legs[index],
                       after: index > 0 ? legs[index - 1] : nil,
                       endName: index == legs.count - 1 ? destinationName : nil)
        }
        if !steps.isEmpty {
            sections.append(steps.enumerated().map {
                Formatters.formatStepNumber($0 + 1) + ". " + $1.joined(separator: "\n   ")
            })
        }
        // Walking and cycling don't run to a timetable.
        if legs.contains(where: \.isTransitRide) {
            sections.append([OTPLoc("share.times_may_change", comment: "Last line of a shared trip: its times may change")])
        }
        text = sections.map { $0.joined(separator: "\n") }.joined(separator: "\n\n")
    }

    /// An endpoint's name, or nil when it would mean nothing to the reader: missing, or the
    /// sender's own position, which only the sender's screen can call "Current Location".
    private static func sharedName(of location: Location?) -> String? {
        guard let location, !location.isCurrentLocation else { return nil }
        let name = location.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// A place's name as the directions show it, its stop code when it has no name, or nil
    /// when it has neither: "Unknown Location" would tell the reader nothing.
    private static func name(of place: Place) -> String? {
        let name = Leg.riderFacingName(of: place)
        if !name.isEmpty { return name }
        if let code = place.stopCode, !code.isEmpty {
            return OTPLoc("rail.stop_code_fmt", comment: "Agency stop code", code)
        }
        return nil
    }

    /// One step: a line for most legs, and for a ride, where to get off on the next.
    /// `endName` is the trip's destination, for the last leg: OTP names a street address
    /// at the end of a trip only "Destination", in English.
    private static func lines(for leg: Leg, after previous: Leg?, endName: String?) -> [String] {
        let to = leg.to.vertexType == "NORMAL" ? endName ?? name(of: leg.to) : name(of: leg.to)
        let distance = Formatters.formatDistance(Int(leg.distance))
        let duration = Formatters.spokenDuration(leg.duration)
        let distanceAndDuration = OTPLoc("rail.ride_distance_duration_fmt",
                                         comment: "Distance, then approximate duration of the rental ride", distance, duration)

        if leg.isTransitRide {
            return rideLines(for: leg, after: previous, to: to)
        }
        if leg.isRentalRide, LegMode(otpMode: leg.mode) == .bicycle {
            // The directions' words even to a place without a name: "Bike" alone would
            // leave out that it's a rental.
            let dock = to ?? OTPLoc("location.unknown_place", comment: "Title for a place whose street address can't be resolved")
            return [OTPLoc("leg.ride_rental_bike_to", comment: "Instruction to ride a rental bike to a place", dock)
                    + " · " + distanceAndDuration]
        }
        // To a place without a name, the mode, how far and how long: "Walk · 300 m, about 4 minutes".
        let unnamed = leg.modeDisplayName + " · " + distanceAndDuration
        if !leg.isRentalRide, LegMode(otpMode: leg.mode) == .bicycle {
            return [to.map { OTPLoc("leg.bike_to", comment: "Instruction to bike to a place", $0) + " · " + distanceAndDuration }
                    ?? unnamed]
        }
        if leg.walkMode {
            return [to.map {
                OTPLoc("rail.walk_fmt", comment: "Walking instruction: distance, then destination", distance, $0)
                    + " · " + OTPLoc("rail.about_duration_fmt", comment: "Approximate duration of a walking leg", duration)
            } ?? unnamed]
        }
        // A mode the directions have no row for, as the trip results name it: "Car: 15 minutes".
        return [PlannerSpeech.legChip(leg)]
    }

    /// "Bus 8 at 6:02 PM · Toward Downtown", then "Get off at Westlake · 6:15 PM". A ride
    /// that continues on the same route is one leg here, so it says where to get off at
    /// the end. The boarding stop is named only when the step before doesn't end there.
    /// A stop with neither a name nor a code goes unnamed: the time is what's left to use.
    private static func rideLines(for leg: Leg, after previous: Leg?, to: String?) -> [String] {
        var boarding = OTPLoc("share.ride_fmt", comment: "A ride in a shared trip: the route, then when it leaves",
                              PlannerSpeech.route(leg), Formatters.formatDateToTime(leg.startTime))
        if let headsign = leg.headsign?.trimmingCharacters(in: .whitespacesAndNewlines), !headsign.isEmpty {
            boarding += " · " + OTPLoc("rail.toward_fmt", comment: "Vehicle headsign", headsign)
        }

        var lines = [boarding]
        if previous.map({ endsWhere($0, leg.from) }) != true, let stop = name(of: leg.from) {
            lines.append(OTPLoc("rail.at_stop_fmt", comment: "The stop the rider boards at", stop))
        }
        let off = Formatters.formatDateToTime(leg.endTime)
        lines.append(to.map { OTPLoc("rail.get_off_at_fmt", comment: "The stop where the rider gets off", $0) + " · " + off }
                     ?? OTPLoc("rail.arrive_time_fmt", comment: "Trailing arrival time", off))
        return lines
    }

    /// True when `leg` ends at `place`: the same stop, or for places without one, the same name.
    private static func endsWhere(_ leg: Leg, _ place: Place) -> Bool {
        if let stop = leg.to.stopId, let other = place.stopId { return stop == other }
        return name(of: leg.to) == name(of: place)
    }
}
