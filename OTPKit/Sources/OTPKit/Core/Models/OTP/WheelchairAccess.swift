/*
 * Copyright (C) Open Transit Software Foundation
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import Foundation

/// Whether a rider in a wheelchair can use a stop or a vehicle, as OTP reports it:
/// its `WheelchairBoarding` enum, from GTFS `wheelchair_boarding` for a stop and
/// `wheelchair_accessible` for a trip.
///
/// The raw values are OTP's spellings, so a value OTPKit encodes decodes back the same.
/// Any other value, such as one a newer OTP adds, decodes as `.unknown`: it costs that
/// value, never the trip plan.
public enum WheelchairAccess: String, Codable, Hashable, Sendable {
    case accessible = "POSSIBLE"
    case notAccessible = "NOT_POSSIBLE"
    case unknown = "NO_INFORMATION"

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        do {
            self = WheelchairAccess(rawValue: try container.decode(String.self)) ?? .unknown
        } catch {
            // No OTP version sends anything but a string here.
            self = .unknown
        }
    }

    /// The least accessible of `parts`: not accessible, then unknown, then accessible.
    ///
    /// A part the server left out, next to parts it reported, counts as unknown, so a
    /// gap never reads as accessible. Nil when the server reported none of them.
    static func least(of parts: [WheelchairAccess?]) -> WheelchairAccess? {
        let reported = parts.compactMap { $0 }
        if reported.isEmpty {
            return nil
        } else if reported.contains(.notAccessible) {
            return .notAccessible
        } else if reported.count < parts.count || reported.contains(.unknown) {
            return .unknown
        } else {
            return .accessible
        }
    }
}

extension Leg {
    /// How a rider in a wheelchair can make this ride: the least accessible of its
    /// vehicle and the stops where the rider gets on and off. An end that isn't a stop,
    /// like a flex ride's pickup point, has nothing to report and doesn't count. Nil for
    /// a leg that isn't a transit ride, and when the server reported none of its parts
    /// (OTP's REST API never does).
    public var wheelchairAccess: WheelchairAccess? {
        guard isTransitRide else { return nil }
        let stops = [from, to].filter(\.isStop)
        return WheelchairAccess.least(of: [tripWheelchairAccessible] + stops.map(\.wheelchairBoarding))
    }
}

extension Itinerary {
    /// How a rider in a wheelchair can make this trip: its least accessible ride. Nil
    /// when the trip has no ride, or the server reported nothing about any of them.
    public var wheelchairAccess: WheelchairAccess? {
        WheelchairAccess.least(of: legs.filter(\.isTransitRide).map(\.wheelchairAccess))
    }
}
