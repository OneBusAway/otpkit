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
import SwiftUI
import Testing
import ViewInspector
@testable import OTPKit

/// Per-stop times on a ride: decoding them, joining a stay-seated ride's halves,
/// counting stops down with the clock, and showing them.
///
/// `graphql_plan_stop_times.json` is a live Puget Sound answer: walk, the 10 to
/// Pine St & 9th Ave, the same bus on as the 10 to Pine St & 4th Ave, walk.
@Suite("Ride stop times")
@MainActor
struct RideStopTimesTests {

    // MARK: - Fixtures

    private static func ms(_ milliseconds: Double) -> Date {
        Date(timeIntervalSince1970: milliseconds / 1000)
    }

    /// The live itinerary, optionally with the times removed from one intermediate
    /// place of the first bus leg.
    private func itinerary(droppingTimesAt stopIndex: Int? = nil) throws -> Itinerary {
        var data = Fixtures.loadData(file: "graphql_plan_stop_times.json")
        if let stopIndex {
            var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            var dataObject = try #require(json["data"] as? [String: Any])
            var plan = try #require(dataObject["plan"] as? [String: Any])
            var itineraries = try #require(plan["itineraries"] as? [[String: Any]])
            var legs = try #require(itineraries[0]["legs"] as? [[String: Any]])
            var places = try #require(legs[1]["intermediatePlaces"] as? [[String: Any]])
            places[stopIndex]["arrivalTime"] = nil
            places[stopIndex]["departureTime"] = nil
            legs[1]["intermediatePlaces"] = places
            itineraries[0]["legs"] = legs
            plan["itineraries"] = itineraries
            dataObject["plan"] = plan
            json["data"] = dataObject
            data = try JSONSerialization.data(withJSONObject: json)
        }
        let envelope = try JSONDecoder.otpDecoder().decode(GraphQLEnvelope<GraphQLPlanData>.self, from: data)
        return try #require(envelope.data?.plan?.toPlan().itineraries.first)
    }

    private func progress(at milliseconds: Double, droppingTimesAt stopIndex: Int? = nil) throws -> TripProgress {
        TripProgress(itinerary: try itinerary(droppingTimesAt: stopIndex), now: Self.ms(milliseconds))
    }

    /// An OTP 1.x REST transit leg with two intermediate stops, as San Diego sends it.
    private func restLeg(withTimes: Bool) throws -> Leg {
        let times = withTimes ? #", "arrival": 1753000300000, "departure": 1753000330000"# : ""
        let json = """
        {
            "startTime": 1753000000000, "endTime": 1753000900000, "mode": "BUS", "route": "7",
            "from": {"name": "A", "lon": -117.16, "lat": 32.71, "vertexType": "TRANSIT", "stopId": "MTS:1",
                     "arrival": 1753000000000, "departure": 1753000000000},
            "to": {"name": "D", "lon": -117.13, "lat": 32.74, "vertexType": "TRANSIT", "stopId": "MTS:4"},
            "intermediateStops": [
                {"name": "B", "lon": -117.15, "lat": 32.72, "vertexType": "TRANSIT", "stopId": "MTS:2",
                 "stopIndex": 1, "stopSequence": 2\(times)},
                {"name": "C", "lon": -117.14, "lat": 32.73, "vertexType": "TRANSIT", "stopId": "MTS:3"}
            ],
            "legGeometry": {"points": "AA@@", "length": 4},
            "distance": 3000, "transitLeg": true, "interlineWithPreviousLeg": false, "duration": 900
        }
        """
        return try JSONDecoder.otpDecoder().decode(Leg.self, from: Data(json.utf8))
    }

    private func busLeg(route: String, from: Place, to: Place, start: Date, stops: [Place]?, sameVehicle: Bool? = nil) -> Leg {
        Leg(
            startTime: start, endTime: start.addingTimeInterval(300), mode: "BUS",
            routeType: .bus, routeColor: nil, routeTextColor: nil, route: route, agencyName: "Metro Transit",
            from: from, to: to, legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 1000, transitLeg: true, duration: 300, realTime: false,
            streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: stops,
            interlineWithPreviousLeg: sameVehicle
        )
    }

    private func stop(_ name: String, id: String) -> Place {
        Place(name: name, lon: -122.33, lat: 47.61, vertexType: "TRANSIT", stopId: id)
    }

    // MARK: - Decoding

    @Test("REST intermediate stops decode their arrival and departure")
    func restStopTimes() throws {
        let stops = try #require(try restLeg(withTimes: true).intermediateStops)
        #expect(stops[0].arrival == Self.ms(1_753_000_300_000))
        #expect(stops[0].departure == Self.ms(1_753_000_330_000))
        #expect(stops[1].arrival == nil)
    }

    @Test("REST intermediate stops without times still decode")
    func restStopsWithoutTimes() throws {
        let stops = try #require(try restLeg(withTimes: false).intermediateStops)
        #expect(stops.map(\.name) == ["B", "C"])
        #expect(stops.allSatisfy { $0.arrival == nil && $0.departure == nil })
    }

    @Test("GraphQL intermediate places decode arrivalTime and departureTime")
    func graphQLStopTimes() throws {
        let leg = try itinerary().legs[1]
        let first = try #require(leg.intermediateStops?.first)
        #expect(first.name == "15th Ave E & E Thomas St")
        #expect(first.arrival == Self.ms(1_797_974_520_000))
        #expect(first.departure == Self.ms(1_797_974_520_000))
    }

    @Test("GraphQL intermediate places without times still decode")
    func graphQLStopsWithoutTimes() throws {
        let data = Fixtures.loadData(file: "graphql_plan_success.json")
        let plan = try #require(try JSONDecoder.otpDecoder().decode(GraphQLEnvelope<GraphQLPlanData>.self, from: data).data?.plan)
        let stops = try #require(plan.toPlan().itineraries[1].legs[1].intermediateStops)
        #expect(stops.count == 4)
        #expect(stops.allSatisfy { $0.arrival == nil && $0.departure == nil })
    }

    @Test("The plan query asks for each intermediate place's times")
    func queryRequestsStopTimes() {
        #expect(GraphQLAPIService.planQuery(includingVia: false)
            .contains("intermediatePlaces { name lon lat vertexType arrivalTime departureTime"))
    }

    // MARK: - Merging a stay-seated ride

    @Test("Staying aboard joins both halves' stops, with the stop between them once")
    func mergedRideJoinsStops() throws {
        let itinerary = try itinerary()
        let first = itinerary.legs[1]
        let second = itinerary.legs[2]
        let merged = try #require(itinerary.relevantLegs.first { $0.transitLeg == true })
        let stops = try #require(merged.intermediateStops)

        #expect(itinerary.relevantLegs.filter { $0.transitLeg == true }.count == 1)
        try #require(stops.count == 7 + 1 + 1)
        #expect(stops.filter { $0.name == "Pine St & 9th Ave" }.count == 1)
        #expect(stops[6].name == "E Pine St & Bellevue Ave")
        #expect(stops[7].name == "Pine St & 9th Ave")
        #expect(stops[7].arrival == first.endTime)
        #expect(stops[7].departure == second.startTime)
        #expect(stops[8].name == "Pine St & 5th Ave")
        #expect(merged.to.name == "Pine St & 4th Ave")
    }

    @Test("A merged ride whose halves list no stops keeps no list")
    func mergedRideWithoutStopLists() {
        let pine = stop("Pine St & 9th Ave", id: "kcm:1085")
        let start = Date(timeIntervalSince1970: 1_753_000_000)
        let first = busLeg(route: "10", from: stop("A", id: "kcm:1"), to: pine, start: start, stops: nil)
        let second = busLeg(route: "10", from: pine, to: stop("B", id: "kcm:2"), start: start.addingTimeInterval(300), stops: nil)

        #expect(Leg.mergeLegs(leg1: first, leg2: second).intermediateStops == nil)
    }

    @Test("The same route boarded at a different stop is a second ride, not one")
    func sameRouteFromAnotherStopIsNotMerged() {
        let start = Date(timeIntervalSince1970: 1_753_000_000)
        let first = busLeg(route: "10", from: stop("A", id: "kcm:1"), to: stop("Pine St & 9th Ave", id: "kcm:1085"),
                           start: start, stops: nil)
        let second = busLeg(route: "10", from: stop("Pine St & 9th Ave, far side", id: "kcm:1086"),
                            to: stop("B", id: "kcm:2"), start: start.addingTimeInterval(400), stops: nil)

        #expect(!Leg.shouldMergeLegs(leg1: first, leg2: second))
        // The control: continuing from the stop where the first leg ends merges.
        let continuing = busLeg(route: "10", from: stop("Pine St & 9th Ave", id: "kcm:1085"),
                                to: stop("B", id: "kcm:2"), start: start.addingTimeInterval(300), stops: nil)
        #expect(Leg.shouldMergeLegs(leg1: first, leg2: continuing))
    }

    /// Two trips of the 7 at Rainier Beach: the first ends there, and the rider waits for the next.
    private func sameRouteRides(sameVehicle: Bool?) -> [Leg] {
        let henderson = stop("Rainier Ave S & S Henderson St", id: "kcm:3")
        let start = Date(timeIntervalSince1970: 1_753_000_000)
        return [
            busLeg(route: "7", from: stop("A", id: "kcm:1"), to: henderson, start: start, stops: nil),
            busLeg(route: "7", from: henderson, to: stop("B", id: "kcm:2"), start: start.addingTimeInterval(900),
                   stops: nil, sameVehicle: sameVehicle)
        ]
    }

    private func itinerary(of legs: [Leg]) -> Itinerary {
        Itinerary(
            duration: 1200, startTime: legs[0].startTime, endTime: legs[1].endTime, walkTime: 0, transitTime: 600,
            waitingTime: 600, walkDistance: 0, walkLimitExceeded: false, elevationLost: 0, elevationGained: 0,
            transfers: 1, legs: legs
        )
    }

    @Test("Changing to another vehicle of the same route at the same stop stays two rides")
    func sameRouteOnAnotherVehicleIsNotMerged() {
        let transfer = itinerary(of: sameRouteRides(sameVehicle: false))
        #expect(transfer.relevantLegs.map(\.to.name) == ["Rainier Ave S & S Henderson St", "B"])

        #expect(itinerary(of: sameRouteRides(sameVehicle: true)).relevantLegs.count == 1)
        // A server that doesn't say merges, as before.
        #expect(itinerary(of: sameRouteRides(sameVehicle: nil)).relevantLegs.count == 1)
    }

    @Test("New live times don't turn a change of vehicle into one ride")
    func liveTimesKeepVehicleChange() {
        let rides = sameRouteRides(sameVehicle: false)
        let updated = rides[1].with(LegTimes(
            startTime: rides[1].startTime.addingTimeInterval(120), endTime: rides[1].endTime.addingTimeInterval(120),
            realTime: true, departureDelay: 120, arrivalDelay: 120, intermediateStops: nil
        ))
        #expect(!Leg.shouldMergeLegs(leg1: rides[0], leg2: updated))
    }

    @Test("REST and GraphQL legs decode whether the rider stays aboard")
    func decodesInterlining() throws {
        let legs = try itinerary().legs
        #expect(legs[1].interlineWithPreviousLeg == false)
        #expect(legs[2].interlineWithPreviousLeg == true)
        #expect(try restLeg(withTimes: true).interlineWithPreviousLeg == false)
        #expect(GraphQLAPIService.planQuery(includingVia: false).contains("interlineWithPreviousLeg"))
    }

    // MARK: - Counting down

    /// The bus leaves 15th Ave E & E Republican St at ...463000 and reaches
    /// Pine St & 4th Ave at ...360000; just after ...880000 it has passed five stops.
    private let afterBroadway = 1_797_974_881_000.0

    @Test("Before boarding, every stop of the ride is ahead")
    func beforeBoarding() throws {
        let progress = try self.progress(at: 1_797_974_400_000)
        #expect(progress.stopsRemaining(onLegAt: 1) == 10)
        #expect(progress.upcomingStops(onLegAt: 1).count == 10)
    }

    @Test("Mid-ride, stops count down by their times")
    func midRideByTimes() throws {
        let progress = try self.progress(at: afterBroadway)
        #expect(progress.phase == .riding(legIndex: 1))
        // The elapsed-time estimate would say 6 here.
        #expect(progress.stopsRemaining(onLegAt: 1) == 5)
        #expect(progress.upcomingStops(onLegAt: 1).map(\.place.name) == [
            "E Pine St & Belmont Ave", "E Pine St & Bellevue Ave", "Pine St & 9th Ave",
            "Pine St & 5th Ave", "Pine St & 4th Ave"
        ])
        #expect(progress.upcomingStops(onLegAt: 1).last?.isAlighting == true)
    }

    @Test("Past the last stop, nothing is ahead")
    func pastTheLastStop() throws {
        let progress = try self.progress(at: 1_797_975_400_000)
        #expect(progress.stopsRemaining(onLegAt: 1) == 0)
        #expect(progress.upcomingStops(onLegAt: 1).isEmpty)
    }

    @Test("A stop without a time falls back to the elapsed-time estimate")
    func missingTimeFallsBack() throws {
        let progress = try self.progress(at: afterBroadway, droppingTimesAt: 2)
        #expect(progress.stopsRemaining(onLegAt: 1) == 6)
        #expect(progress.upcomingStops(onLegAt: 1).first?.place.name == "E Pine St & Broadway")
    }

    // MARK: - Views

    @Test("The riding ladder shows the next three stops with their times, and drops passed ones")
    func ladderCountsDown() throws {
        let view = try RideRowContent(progress: progress(at: afterBroadway), legIndex: 1).inspect()

        #expect(throws: Never.self) { try view.find(text: "E Pine St & Belmont Ave") }
        #expect(throws: Never.self) { try view.find(text: "Pine St & 9th Ave") }
        #expect(throws: Never.self) {
            try view.find(text: Formatters.formatDateToTime(Self.ms(1_797_974_954_000)))
        }
        #expect(throws: (any Error).self) { try view.find(text: "E Pine St & Broadway") }
        #expect(throws: (any Error).self) { try view.find(text: "Pine St & 5th Ave") }
        #expect(throws: Never.self) { try view.find(text: "5 stops to go") }
    }

    @Test("Without times the ladder still lists the stops ahead")
    func ladderWithoutTimes() throws {
        let view = try RideRowContent(progress: progress(at: afterBroadway, droppingTimesAt: 2), legIndex: 1).inspect()

        #expect(throws: Never.self) { try view.find(text: "E Pine St & Broadway") }
        #expect(throws: (any Error).self) { try view.find(text: "E Pine St & 13th Ave") }
    }

    @Test("A ride's directions offer its stops, each with its time")
    func directionsListStops() throws {
        let view = try DirectionLegVehicleView(leg: itinerary().legs[1]).inspect()

        #expect(throws: Never.self) { try view.find(text: "Ride 8 stops") }
        #expect(throws: Never.self) { try view.find(text: "15th Ave E & E Thomas St") }
        #expect(throws: Never.self) {
            try view.find(text: Formatters.formatDateToTime(Self.ms(1_797_974_520_000)))
        }
        #expect(try view.find(ViewType.DisclosureGroup.self).isExpanded() == false)
    }

    @Test("A ride with no stops between boarding and getting off offers no list")
    func directionsWithoutStops() throws {
        let start = Date(timeIntervalSince1970: 1_753_000_000)
        let leg = busLeg(route: "10", from: stop("A", id: "kcm:1"), to: stop("B", id: "kcm:2"), start: start, stops: [])
        let view = try DirectionLegVehicleView(leg: leg).inspect()

        #expect(throws: (any Error).self) { try view.find(ViewType.DisclosureGroup.self) }
    }

    @Test("A stop row shows the stop and its time, and no time when it has none")
    func stopRow() throws {
        let time = Self.ms(1_797_974_520_000)
        let row = try RideStopRow(name: "15th Ave E & E Thomas St", time: time).inspect()
        #expect(throws: Never.self) { try row.find(text: "15th Ave E & E Thomas St") }
        #expect(throws: Never.self) { try row.find(text: Formatters.formatDateToTime(time)) }

        let untimed = try RideStopRow(name: "15th Ave E & E Thomas St", time: nil).inspect()
        #expect(untimed.findAll(ViewType.Text.self).count == 1)
    }
}
