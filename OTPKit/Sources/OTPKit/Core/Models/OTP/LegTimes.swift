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

/// A transit leg's times as the server has them now, fetched again while the rider
/// takes the trip.
struct LegTimes: Equatable {
    let startTime: Date
    let endTime: Date
    let realTime: Bool?
    let departureDelay: Int?
    let arrivalDelay: Int?

    /// The stops between, with their times. Nil when the server sent none.
    let intermediateStops: [Place]?

    /// Where the vehicle running the leg's trip is now. Nil when the server has no
    /// position for it: no vehicle positions feed, or no vehicle on the trip yet.
    /// The itinerary doesn't keep it; `LiveTripTimes` hands it on separately.
    var vehicle: LegVehicle?
}

extension Leg {
    /// This leg with the times the server has for it now. Everything else, its id
    /// and its shape included, stays as planned.
    func with(_ times: LegTimes) -> Leg {
        copy(
            startTime: times.startTime,
            endTime: times.endTime,
            duration: Int(times.endTime.timeIntervalSince(times.startTime).rounded()),
            realTime: times.realTime,
            departureDelay: times.departureDelay,
            arrivalDelay: times.arrivalDelay,
            intermediateStops: times.intermediateStops ?? intermediateStops
        )
    }

    /// This leg moved by `interval`, as long as before.
    func shifted(by interval: TimeInterval) -> Leg {
        guard interval != 0 else { return self }
        return copy(
            startTime: startTime.addingTimeInterval(interval),
            endTime: endTime.addingTimeInterval(interval),
            duration: duration,
            realTime: realTime,
            departureDelay: departureDelay,
            arrivalDelay: arrivalDelay,
            intermediateStops: intermediateStops
        )
    }

    private func copy(
        startTime: Date,
        endTime: Date,
        duration: Int,
        realTime: Bool?,
        departureDelay: Int?,
        arrivalDelay: Int?,
        intermediateStops: [Place]?
    ) -> Leg {
        Leg(
            startTime: startTime,
            endTime: endTime,
            mode: mode,
            routeType: routeType,
            routeColor: routeColor,
            routeTextColor: routeTextColor,
            route: route,
            agencyName: agencyName,
            from: from,
            to: to,
            legGeometry: legGeometry,
            distance: distance,
            transitLeg: transitLeg,
            duration: duration,
            realTime: realTime,
            streetNames: streetNames,
            pathway: pathway,
            steps: steps,
            headsign: headsign,
            intermediateStops: intermediateStops,
            tripWheelchairAccessible: tripWheelchairAccessible,
            departureDelay: departureDelay,
            arrivalDelay: arrivalDelay,
            rentedBike: rentedBike,
            routeLongName: routeLongName,
            alerts: alerts,
            id: id
        )
    }
}

extension Itinerary {
    /// This itinerary with the current times of its transit legs, keyed by leg id.
    ///
    /// The server only times the rides. Every other leg (a walk, a rental bike) moves
    /// with the ride it leads to or follows: one after a ride starts when that ride
    /// ends, and one before the first ride (walking to the stop) leaves as much earlier
    /// or later as that ride does. A leg the rider has begun by `now` stays where it is,
    /// so a late bus never sends a rider already walking back to "not started"; their
    /// wait at the stop grows instead.
    func updating(with times: [String: LegTimes], now: Date) -> Itinerary {
        guard !times.isEmpty, let firstLeg = legs.first, let lastLeg = legs.last else { return self }

        var updatedLegs = legs
        var startShifts: [Int: TimeInterval] = [:]
        var endShifts: [Int: TimeInterval] = [:]
        for index in legs.indices {
            guard let id = legs[index].id, let current = times[id] else { continue }
            startShifts[index] = current.startTime.timeIntervalSince(legs[index].startTime)
            endShifts[index] = current.endTime.timeIntervalSince(legs[index].endTime)
            updatedLegs[index] = legs[index].with(current)
        }

        let rides = legs.indices.filter { legs[$0].transitLeg == true }
        for index in legs.indices where legs[index].transitLeg != true && legs[index].startTime > now {
            let shift: TimeInterval
            if let before = rides.last(where: { $0 < index }) {
                shift = endShifts[before] ?? 0
            } else if let after = rides.first(where: { $0 > index }) {
                shift = startShifts[after] ?? 0
            } else {
                shift = 0
            }
            updatedLegs[index] = legs[index].shifted(by: shift)
        }

        guard let updatedFirst = updatedLegs.first, let updatedLast = updatedLegs.last else { return self }
        let startShift = updatedFirst.startTime.timeIntervalSince(firstLeg.startTime)
        let endShift = updatedLast.endTime.timeIntervalSince(lastLeg.endTime)

        return Itinerary(
            duration: duration + Int((endShift - startShift).rounded()),
            startTime: startTime.addingTimeInterval(startShift),
            endTime: endTime.addingTimeInterval(endShift),
            walkTime: walkTime,
            transitTime: transitTime,
            waitingTime: waitingTime,
            walkDistance: walkDistance,
            walkLimitExceeded: walkLimitExceeded,
            elevationLost: elevationLost,
            elevationGained: elevationGained,
            transfers: transfers,
            legs: updatedLegs
        )
    }
}
