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

import CoreLocation
import Foundation

/// Where the vehicle running a transit leg's trip is now, from the server's
/// real-time vehicle positions. Fetched with the leg's live times, so only OTP 2.7
/// and later servers send it, and only for agencies with a vehicle positions feed.
struct LegVehicle: Equatable {
    /// How long a position stays on screen after the vehicle reported it. King County
    /// Metro's positions reach OTP about a minute old, and the trip is fetched every 30
    /// seconds, so anything much older means the feed has stopped for this vehicle.
    static let staleAfter: TimeInterval = 5 * 60

    /// The feed's vehicle id, "kcm:6228".
    let vehicleID: String?

    /// The number riders can see on the vehicle, "6228".
    let label: String?

    let latitude: Double
    let longitude: Double

    /// When the vehicle reported this position. Nil only until `LiveTripTimes` stamps
    /// a position the feed sent without a time with the time it arrived.
    let lastUpdated: Date?

    /// How many stops the vehicle still makes before the rider's boarding stop,
    /// counted from the one it is at or heading to: 0 when that one is the boarding
    /// stop. Nil once it has passed the boarding stop, and when the server didn't say
    /// which stop it is near.
    let stopsAway: Int?

    /// True while the vehicle is standing at the stop `stopsAway` counts from.
    let isStopped: Bool

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// Whether the position is recent enough to show at `now`.
    func isCurrent(at now: Date) -> Bool {
        guard let lastUpdated else { return false }
        return now.timeIntervalSince(lastUpdated) <= Self.staleAfter
    }

    /// This position with `time` as its report time, when the feed sent none.
    func stamped(at time: Date) -> LegVehicle {
        guard lastUpdated == nil else { return self }
        return LegVehicle(
            vehicleID: vehicleID,
            label: label,
            latitude: latitude,
            longitude: longitude,
            lastUpdated: time,
            stopsAway: stopsAway,
            isStopped: isStopped
        )
    }

    /// When a trip makes its stops, to tell its visits to one stop apart.
    struct Timetable {
        /// The scheduled departure from each of the trip's stops, in seconds, in order.
        let departures: [Int]

        /// How long after the vehicle's report the rider's ride leaves the boarding
        /// stop. Negative once it has left.
        let untilBoarding: TimeInterval

        /// How far the report is from the time the vehicle is heading to, or standing
        /// at, its visit at `index`: from when it leaves the stop before until it leaves
        /// this one. 0 within it. The ride boards at the visit at `boardingIndex`, and
        /// its live departure carries the vehicle's delay.
        func distance(to index: Int, boardingAt boardingIndex: Int) -> TimeInterval {
            let report = TimeInterval(departures[boardingIndex]) - untilBoarding
            let start = index > 0 ? TimeInterval(departures[index - 1]) : -.infinity
            let end = TimeInterval(departures[index])
            return max(start - report, report - end, 0)
        }
    }

    /// How many stops a vehicle at or heading to `vehicleStopID` makes before it
    /// reaches `boardingStopID`, along the trip's stops in order. Nil when the boarding
    /// stop is behind the vehicle, or either stop isn't on the trip.
    ///
    /// A stop can appear twice on a loop. The rider boards at the visit that
    /// `nextStopIDs`, their ride's stops after it, follow. OTP names the vehicle's stop
    /// but not which visit to it, so that is the one `timetable` has the vehicle making
    /// when it reported, or closest to it. When those don't say, this takes the nearest
    /// visits, with the boarding stop at or after the vehicle.
    static func stopsAway(
        from vehicleStopID: String,
        to boardingStopID: String,
        then nextStopIDs: [String] = [],
        along stopIDs: [String],
        timetable: Timetable? = nil
    ) -> Int? {
        let vehicleIndices = stopIDs.indices.filter { stopIDs[$0] == vehicleStopID }
        let visits = stopIDs.indices.filter { stopIDs[$0] == boardingStopID }
        let riddenVisits = visits.filter { stopIDs[($0 + 1)...].starts(with: nextStopIDs) }
        let boardingIndices = riddenVisits.isEmpty ? visits : riddenVisits

        if vehicleIndices.count > 1, boardingIndices.count == 1, let boardingIndex = boardingIndices.first,
           let timetable, timetable.departures.count == stopIDs.count,
           let vehicleIndex = vehicleIndices.min(by: {
               timetable.distance(to: $0, boardingAt: boardingIndex) < timetable.distance(to: $1, boardingAt: boardingIndex)
           }) {
            return vehicleIndex <= boardingIndex ? boardingIndex - vehicleIndex : nil
        }

        var nearest: Int?
        for vehicleIndex in vehicleIndices {
            for boardingIndex in boardingIndices where boardingIndex >= vehicleIndex {
                let count = boardingIndex - vehicleIndex
                if count < nearest ?? .max {
                    nearest = count
                }
            }
        }
        return nearest
    }
}
