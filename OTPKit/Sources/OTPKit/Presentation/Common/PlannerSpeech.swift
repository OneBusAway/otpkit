//
//  PlannerSpeech.swift
//  OTPKit
//
//  Copyright © Open Transit Software Foundation
//  This source code is licensed under the Apache 2.0 license found in the
//  LICENSE file in the root directory of this source tree.
//

import Foundation

/// Which chip a trip result draws for a leg.
enum LegChipKind {
    case walk, bike, vehicle, unknown

    init(_ leg: Leg) {
        if leg.walkMode {
            self = .walk
        } else if leg.isRentalRide || LegMode(otpMode: leg.mode) == .bicycle {
            self = .bike
        } else if let routeType = leg.routeType, routeType != .nonTransit {
            self = .vehicle
        } else {
            self = .unknown
        }
    }
}

/// VoiceOver labels for planner views whose screen text reads badly as one line.
enum PlannerSpeech {
    /// A transit route with its mode, "Bus 2", where the screen shows only "2".
    /// A route named after its mode ("Monorail", "Link light rail") reads once.
    static func route(_ leg: Leg) -> String {
        let mode = leg.modeDisplayName
        guard let name = leg.routeName else { return mode }
        if name.localizedCaseInsensitiveContains(mode) { return name }
        return OTPLoc("leg.mode_route_fmt",
                      comment: "A transit route read aloud: mode name, then route name, as in \"Bus 2\"",
                      mode, name)
    }

    /// One leg chip of a trip result: "Walk: 4 minutes", or "Bus 2".
    static func legChip(_ leg: Leg) -> String {
        switch LegChipKind(leg) {
        case .vehicle:
            return route(leg)
        case .walk, .bike, .unknown:
            return OTPLoc("leg.mode_duration", comment: "Transit mode followed by its duration",
                          leg.modeDisplayName, Formatters.spokenDuration(leg.duration))
        }
    }

    /// A trip result as one label: "21 minutes, Depart: 11:25 AM, Arrive: 11:46 AM,
    /// Walk: 4 minutes, Bus 1, Walk: 4 minutes". The label replaces everything the row
    /// would say, so it ends with the row's service alert badge and wheelchair line,
    /// in the row's order, whenever the row shows them.
    static func itineraryRow(_ itinerary: Itinerary, wheelchairRouting: Bool) -> String {
        let summary = [
            Formatters.spokenDuration(itinerary.duration),
            OTPLoc("trip_preview.depart_label") + " " + Formatters.formatDateToTime(itinerary.startTime),
            OTPLoc("trip_preview.arrive_label") + " " + Formatters.formatDateToTime(itinerary.endTime)
        ]
        // The row draws the badge when the alerts have a style, so the label asks the same.
        let alertBadge = ServiceAlertStyle.style(for: itinerary.serviceAlerts).map { _ in
            OTPLoc("service_alerts.badge", comment: "Label for a service alert on a trip, such as a detour or a closed stop")
        }
        let wheelchairLine = WheelchairAccessMark.tripLine(for: itinerary.wheelchairAccess, wheelchairRouting: wheelchairRouting)
        return (summary + itinerary.relevantLegs.map(legChip) + [alertBadge, wheelchairLine].compactMap { $0 })
            .joined(separator: ", ")
    }
}
