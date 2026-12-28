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

/// Which way a page of trips lies from the trips on screen, by departure time.
enum ResultsPageDirection: Hashable, Sendable {
    case earlier
    case later
}

/// The planner's inputs when a plan was made. OTP honours a page cursor only with the
/// request it came from, so paging stops the moment any of these changes, including
/// through setters that leave the results on screen.
struct PlanInputs: Equatable {
    let originLatitude: Double
    let originLongitude: Double
    let destinationLatitude: Double
    let destinationLongitude: Double
    let transportMode: TransportMode
    let viaLatitude: Double?
    let viaLongitude: Double?
    let timePreference: TimePreference
    /// Nil for "leave now", which plans from the moment the rider asked.
    let departureDate: Date?
    /// Nil for "leave now", as above.
    let departureTime: Date?
    let wheelchairAccessible: Bool
    let maxWalkingDistance: WalkingDistance
    let routePreference: RoutePreference
}

/// Earlier and later trips for the plan on screen, loaded one page at a time with
/// OTP 2's page cursors. OTP 1 servers send no cursors, so they get no pages.
struct ItineraryPaging: Equatable {
    /// What to say beside a button after its last load.
    enum Note: Equatable {
        /// The page added no trips the rider isn't already seeing.
        case noneFound
        /// The page could not be loaded. The trips on screen stay, and so does the
        /// cursor, so trying again asks for the same page.
        case failed
    }

    /// The plan these pages belong to. A page that arrives after a newer plan is dropped.
    let planID: UUID

    /// The first page's request. Every page is asked for as this request plus a cursor,
    /// never rebuilt from the planner's current inputs.
    let request: TripPlanRequest

    /// The planner's inputs when the plan was made.
    let inputs: PlanInputs

    private(set) var earlierCursor: String?
    private(set) var laterCursor: String?

    /// The page being loaded, if any. One at a time.
    var loading: ResultsPageDirection?

    /// The note beside each direction's button, cleared when it loads again.
    var notes: [ResultsPageDirection: Note] = [:]

    init(planID: UUID = UUID(), request: TripPlanRequest, inputs: PlanInputs, response: OTPResponse) {
        self.planID = planID
        self.request = request
        self.inputs = inputs
        self.earlierCursor = response.previousPageCursor
        self.laterCursor = response.nextPageCursor
    }

    func cursor(for direction: ResultsPageDirection) -> String? {
        switch direction {
        case .earlier: earlierCursor
        case .later: laterCursor
        }
    }

    /// Takes the cursor for the next step in `direction` from that direction's page.
    /// OTP pages step one window at a time from the newest response, so only that
    /// direction's cursor moves. A page without one ends paging that way.
    mutating func takeCursor(for direction: ResultsPageDirection, from page: OTPResponse) {
        switch direction {
        case .earlier: earlierCursor = page.previousPageCursor
        case .later: laterCursor = page.nextPageCursor
        }
    }

    // MARK: - Where trips go

    /// The direction whose trips go above the list. OTP orders a depart-at page earliest
    /// first, so earlier trips go above; it orders an arrive-by page latest departure
    /// first (checked on Puget Sound and Adelaide), so there later trips go above. Either
    /// way the list keeps reading in one direction, in the server's own order.
    static func topDirection(arriveBy: Bool) -> ResultsPageDirection {
        arriveBy ? .later : .earlier
    }

    /// `shown` with `page`'s new trips added as a block: above for `topDirection`, below
    /// otherwise, in the page's own order. Rows already shown never move. A page trip
    /// that is already shown is left out, and the shown one kept.
    static func merged(
        _ shown: [Itinerary],
        page: [Itinerary],
        direction: ResultsPageDirection,
        arriveBy: Bool
    ) -> (itineraries: [Itinerary], added: Int) {
        var seen = Set(shown.map(ItinerarySignature.init))
        let new = page.filter { seen.insert(ItinerarySignature($0)).inserted }
        let itineraries = direction == topDirection(arriveBy: arriveBy) ? new + shown : shown + new
        return (itineraries, new.count)
    }
}

/// What makes two trips the same trip, even fetched a minute apart: each leg's mode,
/// route, stops (falling back to coordinates when stop IDs are absent), stop pattern and
/// scheduled times. Not `Itinerary ==`, because live delays, and the walks timed around
/// them, can change between fetches. A walk leg's times follow the ride after it, so a
/// walk counts by its ends only.
struct ItinerarySignature: Hashable {
    enum PlaceKey: Hashable {
        case stop(String)
        case coordinate(name: String, lat: Double, lon: Double)

        init(_ place: Place) {
            if let stopId = place.stopId, !stopId.isEmpty {
                self = .stop(stopId)
            } else {
                // Round to 1e-6 degrees (~0.11m) to avoid spurious float jitter.
                self = .coordinate(
                    name: place.name,
                    lat: (place.lat * 1_000_000).rounded(),
                    lon: (place.lon * 1_000_000).rounded()
                )
            }
        }
    }

    struct Leg: Hashable {
        let mode: String
        let route: String?
        let from: PlaceKey
        let to: PlaceKey
        let intermediateStops: [PlaceKey]
        let scheduledStart: Date?
        let scheduledEnd: Date?
    }

    let legs: [Leg]

    init(_ itinerary: Itinerary) {
        legs = itinerary.legs.map { leg in
            let isTransit = leg.isTransitRide
            let arrivalDelay = leg.arrivalDelay ?? leg.departureDelay ?? 0
            return Leg(
                mode: leg.mode,
                route: leg.route,
                from: PlaceKey(leg.from),
                to: PlaceKey(leg.to),
                intermediateStops: isTransit
                    ? (leg.intermediateStops?.map(PlaceKey.init) ?? [])
                    : [],
                scheduledStart: isTransit
                    ? leg.startTime.addingTimeInterval(-TimeInterval(leg.departureDelay ?? 0))
                    : nil,
                scheduledEnd: isTransit
                    ? leg.endTime.addingTimeInterval(-TimeInterval(arrivalDelay))
                    : nil
            )
        }
    }
}
