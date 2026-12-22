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

/// One stop the rider passes on a ride: an intermediate stop, or the stop where
/// they get off.
struct RideStop: Equatable {
    let place: Place

    /// When the vehicle reaches the stop. Nil when the server sent no times.
    let time: Date?

    /// When the vehicle pulls away, which is when the stop is behind the rider.
    let leaves: Date?

    /// True for the last stop of the ride, where the rider gets off.
    let isAlighting: Bool

    init(intermediate place: Place) {
        self.place = place
        self.time = place.arrival ?? place.departure
        self.leaves = place.departure ?? place.arrival
        self.isAlighting = false
    }

    init(alightingAt place: Place, time: Date) {
        self.place = place
        self.time = time
        self.leaves = time
        self.isAlighting = true
    }
}

extension TripProgress {
    /// Every stop the rider passes on leg `index`, in order, ending with the stop
    /// where they get off. Empty for a leg that isn't transit.
    func rideStops(onLegAt index: Int) -> [RideStop] {
        guard index >= 0, index < legs.count, legs[index].transitLeg == true else { return [] }
        let leg = legs[index]
        let intermediate = (leg.intermediateStops ?? []).map { RideStop(intermediate: $0) }
        return intermediate + [RideStop(alightingAt: leg.to, time: leg.endTime)]
    }

    /// The stops still ahead on leg `index`, the stop where the rider gets off
    /// last. They count down with the clock: by each stop's time when the server
    /// sent times, by the elapsed-time estimate otherwise.
    func upcomingStops(onLegAt index: Int) -> [RideStop] {
        guard let remaining = stopsRemaining(onLegAt: index) else { return [] }
        return Array(rideStops(onLegAt: index).suffix(remaining))
    }

    /// The stops still ahead on leg `index`, counted from their times, or nil
    /// when any stop lacks a time and progress has to be estimated instead.
    func timedStopsRemaining(onLegAt index: Int) -> Int? {
        let stops = rideStops(onLegAt: index)
        guard !stops.isEmpty, stops.allSatisfy({ $0.leaves != nil }) else { return nil }
        return stops.filter { ($0.leaves ?? now) > now }.count
    }
}
