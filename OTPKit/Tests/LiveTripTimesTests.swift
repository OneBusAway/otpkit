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
import Testing
import UIKit
@testable import OTPKit

/// Live trip times: asking for leg ids, planning without them on a server that lacks
/// them, fetching a trip's legs again, moving its other legs with its rides, and
/// keeping a started trip's times current.
///
/// `graphql_plan_leg_ids.json` is a live Puget Sound answer to the plan query: walk,
/// the 33, walk, the D Line, walk. `graphql_leg_times.json` is the same server's answer
/// for those two rides 75 seconds later, when the 33 was due 30 seconds earlier and the
/// D Line 18 seconds later.
@Suite("Live trip times")
@MainActor
struct LiveTripTimesTests {

    // MARK: - Fixtures

    private static func ms(_ milliseconds: Double) -> Date {
        Date(timeIntervalSince1970: milliseconds / 1000)
    }

    /// Before the trip: the first walk starts at 1797971071000.
    private static let beforeTrip = ms(1_797_970_000_000)

    /// Halfway along the first walk.
    private static let duringFirstWalk = ms(1_797_971_200_000)

    /// The planned trip, with its rides' leg ids.
    private func plannedItinerary() throws -> Itinerary {
        let data = Fixtures.loadData(file: "graphql_plan_leg_ids.json")
        let envelope = try JSONDecoder.otpDecoder().decode(GraphQLEnvelope<GraphQLPlanData>.self, from: data)
        return try #require(envelope.data?.plan?.toPlan().itineraries.first)
    }

    /// The rides' leg ids, in trip order: the 33, then the D Line.
    private func rideIDs(_ itinerary: Itinerary) throws -> (bus33: String, dLine: String) {
        let ids = itinerary.legs.compactMap(\.id)
        try #require(ids.count == 2)
        return (ids[0], ids[1])
    }

    /// The two rides' times from the leg times fixture, as the service decodes them.
    private func fetchedTimes(answer: Data? = nil) async throws -> [String: LegTimes] {
        let itinerary = try plannedItinerary()
        let loader = RecordingDataLoader { _ in answer ?? Fixtures.loadData(file: "graphql_leg_times.json") }
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)
        return try await service.fetchLegTimes(ids: itinerary.legs.compactMap(\.id))
    }

    private func planRequest() -> TripPlanRequest {
        TestFixtures.makeTripPlanRequest(
            origin: CLLocationCoordinate2D(latitude: 47.6205, longitude: -122.3493),
            destination: CLLocationCoordinate2D(latitude: 47.6687, longitude: -122.3847),
            date: DateFormatter.tripDateFormatter.date(from: "12-22-2026")!,
            time: DateFormatter.tripAPITimeFormatter.date(from: "12:24")!,
            transportModes: [.transit, .walk],
            maxWalkDistance: 1609
        )
    }

    /// The query of a recorded GraphQL request.
    private static func query(of body: Data) throws -> String {
        let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try #require(payload["query"] as? String)
    }

    private static let legIDLine = "legs {\n        id\n        startTime"

    // MARK: - Asking for Leg Ids

    @Test("Plans ask for each leg's id, and the document without it is otherwise the same")
    func planQueryAsksForLegIDs() {
        let withIDs = GraphQLAPIService.planQuery(includingVia: false)
        let withoutIDs = GraphQLAPIService.planQuery(includingVia: false, includingLegIDs: false)

        #expect(withIDs.contains(Self.legIDLine))
        #expect(!withoutIDs.contains("\n        id\n"))
        #expect(withIDs.replacingOccurrences(of: Self.legIDLine, with: "legs {\n        startTime") == withoutIDs)
    }

    @Test("A plan's rides carry their leg ids, and its walks none")
    func rideLegsCarryIDs() throws {
        let legs = try plannedItinerary().legs
        #expect(legs.map(\.mode) == ["WALK", "BUS", "WALK", "BUS", "WALK"])
        #expect(legs.map { $0.id != nil } == [false, true, false, true, false])
    }

    @Test("A REST leg has no id, and a leg encoded with one reads it back")
    func restAndEncodedLegIDs() throws {
        let json = """
        {"startTime": 1753000000000, "endTime": 1753000900000, "mode": "BUS", "route": "7",
         "from": {"name": "A", "lon": -117.16, "lat": 32.71, "vertexType": "TRANSIT"},
         "to": {"name": "B", "lon": -117.13, "lat": 32.74, "vertexType": "TRANSIT"},
         "legGeometry": {"points": "AA@@", "length": 4}, "distance": 3000, "transitLeg": true, "duration": 900}
        """
        let restLeg = try JSONDecoder.otpDecoder().decode(Leg.self, from: Data(json.utf8))
        #expect(restLeg.id == nil)

        let ride = try plannedItinerary().legs[1]
        let decoded = try JSONDecoder().decode(Leg.self, from: JSONEncoder().encode(ride))
        #expect(ride.id != nil)
        #expect(decoded.id == ride.id)
    }

    @Test("A leg id that isn't a string costs only the id, never the plan")
    func nonStringLegIDIsDropped() throws {
        let json = """
        {"id": 42, "startTime": 1753000000000, "endTime": 1753000900000, "mode": "BUS",
         "from": {"name": "A", "lon": -117.16, "lat": 32.71, "vertexType": "TRANSIT"},
         "to": {"name": "B", "lon": -117.13, "lat": 32.74, "vertexType": "TRANSIT"},
         "legGeometry": {"points": "AA@@", "length": 4}, "distance": 3000, "transitLeg": true, "duration": 900}
        """
        let leg = try JSONDecoder.otpDecoder().decode(Leg.self, from: Data(json.utf8))
        #expect(leg.id == nil)
        #expect(leg.mode == "BUS")
    }

    @Test("A ride joined from two legs has no id of its own")
    func mergedRideHasNoID() throws {
        let legs = try plannedItinerary().legs
        let merged = Leg.mergeLegs(leg1: legs[1], leg2: legs[3])
        #expect(merged.id == nil)
    }

    // MARK: - Servers Before OTP 2.7

    @Test("A server without Leg.id is planned again without it, and every plan after leaves it out")
    func serverWithoutLegIDsPlansWithout() async throws {
        let loader = RecordingDataLoader { request in
            let asksForIDs = (try? Self.query(of: request.httpBody ?? Data()))?.contains(Self.legIDLine) == true
            return Fixtures.loadData(file: asksForIDs ? "graphql_plan_leg_id_undefined.json" : "graphql_plan_success.json")
        }
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        let first = try await service.fetchPlan(planRequest())
        let second = try await service.fetchPlan(planRequest())

        let asked = try loader.bodies.map { try Self.query(of: $0).contains(Self.legIDLine) }
        #expect(asked == [true, false, false])
        #expect(await service.supportsLegIDs == false)
        #expect(first.plan?.itineraries.isEmpty == false)
        #expect(second.plan?.itineraries.flatMap(\.legs).allSatisfy { $0.id == nil } == true)
    }

    @Test("Any other error still fails the plan, and later plans still ask for leg ids")
    func otherErrorsStillFail() async throws {
        let answer = #"{"errors": [{"message": "Validation error (FieldUndefined@[plan/itineraries/legs/fareProducts]) : Field 'fareProducts' in type 'Leg' is undefined"}]}"#
        let loader = RecordingDataLoader { _ in Data(answer.utf8) }
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        await #expect(throws: OTPKitError.self) {
            _ = try await service.fetchPlan(planRequest())
        }
        #expect(loader.bodies.count == 1)
        #expect(await service.supportsLegIDs == true)
    }

    // MARK: - Fetching Legs

    @Test("Fetching legs sends one request, each leg under its own alias")
    func fetchLegsRequest() async throws {
        let loader = RecordingDataLoader { _ in Fixtures.loadData(file: "graphql_leg_times.json") }
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        _ = try await service.fetchLegTimes(ids: ["first", "second"])

        let body = try #require(loader.bodies.first)
        #expect(loader.bodies.count == 1)
        let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(payload["query"] as? String == GraphQLAPIService.legTimesQuery(legCount: 2))
        let variables = try #require(payload["variables"] as? [String: String])
        #expect(variables == ["leg0": "first", "leg1": "second"])
    }

    @Test("The leg query asks for each leg's times, its stops' times, and its trip's vehicles")
    func legTimesQueryDocument() {
        #expect(GraphQLAPIService.legTimesQuery(legCount: 2) == """
        query LegTimes($leg0: String!, $leg1: String!) {
          leg0: leg(id: $leg0) { ...LiveLegTimes }
          leg1: leg(id: $leg1) { ...LiveLegTimes }
        }

        fragment LiveLegTimes on Leg {
          startTime
          endTime
          realTime
          departureDelay
          arrivalDelay
          intermediatePlaces { name lon lat vertexType arrivalTime departureTime stop { gtfsId code } }
          from { stop { gtfsId } }
          to { stop { gtfsId } }
          trip {
            gtfsId
            stoptimes { scheduledDeparture }
            pattern {
              stops { gtfsId }
              vehiclePositions { vehicleId label lat lon lastUpdated stopRelationship { status stop { gtfsId } } trip { gtfsId } }
            }
          }
        }
        """)
    }

    @Test("A fetched leg's times, delays and stop times decode")
    func fetchedLegTimesDecode() async throws {
        let ids = try rideIDs(try plannedItinerary())
        let times = try await fetchedTimes()

        let bus33 = try #require(times[ids.bus33])
        #expect(bus33.startTime == Self.ms(1_797_971_356_000))
        #expect(bus33.endTime == Self.ms(1_797_971_637_000))
        #expect(bus33.realTime == true)
        #expect(bus33.departureDelay == 339)
        #expect(bus33.arrivalDelay == 339)
        let stops = try #require(bus33.intermediateStops)
        #expect(stops.count == 6)
        #expect(stops.allSatisfy { $0.arrival != nil && $0.stopId != nil })

        let dLine = try #require(times[ids.dLine])
        #expect(dLine.startTime == Self.ms(1_797_971_807_000))
        #expect(dLine.departureDelay == 131)
    }

    @Test("A leg the server can no longer find is left out")
    func missingLegIsLeftOut() async throws {
        let ids = try rideIDs(try plannedItinerary())
        var json = try #require(try JSONSerialization.jsonObject(
            with: Fixtures.loadData(file: "graphql_leg_times.json")
        ) as? [String: Any])
        var legs = try #require(json["data"] as? [String: Any])
        legs["leg1"] = NSNull()
        json["data"] = legs

        let times = try await fetchedTimes(answer: try JSONSerialization.data(withJSONObject: json))

        #expect(times[ids.bus33] != nil)
        #expect(times[ids.dLine] == nil)
    }

    @Test("An answer with no data fails the fetch")
    func answerWithoutDataThrows() async throws {
        await #expect(throws: OTPKitError.self) {
            _ = try await fetchedTimes(answer: Data(#"{"errors": [{"message": "Something went wrong"}]}"#.utf8))
        }
    }

    /// Every leg null, as a server that fails each `leg(id:)` answers.
    private static let noLegsAnswered = #"{"data": {"leg0": null, "leg1": null}"#

    @Test("An answer with errors and not one leg fails the fetch", .timeLimit(.minutes(5)))
    func noLegsWithErrorsThrows() async throws {
        let answer = Self.noLegsAnswered + #", "errors": [{"message": "Exception while fetching data (/leg0)"}]}"#
        await #expect(throws: OTPKitError.self) {
            _ = try await fetchedTimes(answer: Data(answer.utf8))
        }
    }

    @Test("An answer with no legs and no errors is empty: the server has none of them any more", .timeLimit(.minutes(5)))
    func noLegsWithoutErrorsIsEmpty() async throws {
        #expect(try await fetchedTimes(answer: Data((Self.noLegsAnswered + "}").utf8)).isEmpty)
    }

    @Test("Fetching no legs sends nothing")
    func noLegsNoRequest() async throws {
        let loader = RecordingDataLoader { _ in Data() }
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        #expect(try await service.fetchLegTimes(ids: []).isEmpty)
        #expect(loader.bodies.isEmpty)
    }

    // MARK: - Moving the Trip's Legs

    @Test("A ride takes the server's times and keeps its id, route and shape")
    func rideTakesServerTimes() async throws {
        let planned = try plannedItinerary()
        let times = try await fetchedTimes()
        let updated = planned.updating(with: times, now: Self.beforeTrip)

        let ride = updated.legs[1]
        #expect(ride.startTime == Self.ms(1_797_971_356_000))
        #expect(ride.endTime == Self.ms(1_797_971_637_000))
        #expect(ride.duration == 281)
        #expect(ride.departureDelay == 339)
        #expect(ride.id == planned.legs[1].id)
        #expect(ride.route == "33")
        #expect(ride.legGeometry == planned.legs[1].legGeometry)
        let stops = try #require(ride.intermediateStops)
        #expect(stops == times[try rideIDs(planned).bus33]?.intermediateStops)
        #expect(stops != planned.legs[1].intermediateStops)
    }

    @Test("A late ride the server sends without its stops still has them ahead", .timeLimit(.minutes(5)))
    func rideWithoutStopTimesKeepsStopsAhead() throws {
        let planned = try plannedItinerary()
        let ride = planned.legs[3]
        let late: TimeInterval = 600
        let times = [try rideIDs(planned).dLine: LegTimes(
            startTime: ride.startTime.addingTimeInterval(late), endTime: ride.endTime.addingTimeInterval(late),
            realTime: true, departureDelay: 600, arrivalDelay: 600, intermediateStops: nil
        )]

        let updated = planned.updating(with: times, now: Self.beforeTrip)

        let plannedArrivals = try #require(ride.intermediateStops).map(\.arrival)
        #expect(updated.legs[3].intermediateStops?.map(\.arrival) == plannedArrivals.map { $0?.addingTimeInterval(late) })
        // At the planned end the ride is 144 seconds in, past the first of its seven stops.
        let progress = TripProgress(itinerary: updated, now: ride.endTime)
        #expect(progress.timedStopsRemaining(onLegAt: 3) == 7)
    }

    @Test("Stops the server sends no times for spread over a ride that takes longer", .timeLimit(.minutes(5)))
    func rideWithoutStopTimesSpreadsStops() throws {
        let ride = try plannedItinerary().legs[3]
        let length = ride.endTime.timeIntervalSince(ride.startTime)

        // Leaves on time and takes twice as long.
        let slower = ride.with(LegTimes(
            startTime: ride.startTime, endTime: ride.endTime.addingTimeInterval(length), realTime: true,
            departureDelay: 0, arrivalDelay: Int(length), intermediateStops: nil
        ))

        let offsets = try #require(ride.intermediateStops).map { $0.departure?.timeIntervalSince(ride.startTime) }
        #expect(slower.intermediateStops?.map { $0.departure?.timeIntervalSince(ride.startTime) } == offsets.map { $0.map { $0 * 2 } })
    }

    @Test("Before the trip, the walk to the first stop leaves as much earlier as the first ride")
    func firstWalkMovesBeforeTheTrip() async throws {
        let planned = try plannedItinerary()
        let updated = planned.updating(with: try await fetchedTimes(), now: Self.beforeTrip)

        #expect(updated.legs[0].startTime == planned.legs[0].startTime.addingTimeInterval(-30))
        #expect(updated.legs[0].endTime == planned.legs[0].endTime.addingTimeInterval(-30))
        #expect(updated.legs[0].duration == planned.legs[0].duration)
    }

    @Test("A walk the rider has begun stays where it is")
    func begunWalkStays() async throws {
        let planned = try plannedItinerary()
        let updated = planned.updating(with: try await fetchedTimes(), now: Self.duringFirstWalk)

        #expect(updated.legs[0] == planned.legs[0])
        #expect(updated.legs[1].startTime == Self.ms(1_797_971_356_000))
    }

    @Test("A walk after a ride starts when that ride ends")
    func walksFollowTheirRide() async throws {
        let planned = try plannedItinerary()
        let updated = planned.updating(with: try await fetchedTimes(), now: Self.beforeTrip)

        #expect(updated.legs[2].startTime == updated.legs[1].endTime)
        #expect(updated.legs[2].endTime == planned.legs[2].endTime.addingTimeInterval(-30))
        #expect(updated.legs[4].startTime == updated.legs[3].endTime)
        #expect(updated.legs[4].endTime == planned.legs[4].endTime.addingTimeInterval(18))
    }

    @Test("A walk after a ride moves by how late the ride ends, not how late it starts")
    func walkFollowsTheRideEnd() async throws {
        let planned = try plannedItinerary()
        let ids = try rideIDs(planned)
        var times = try await fetchedTimes()
        let dLine = try #require(times[ids.dLine])
        // Held up on the way: due at the first stop 18 seconds late, at the last 78.
        times[ids.dLine] = LegTimes(
            startTime: dLine.startTime, endTime: dLine.endTime.addingTimeInterval(60), realTime: true,
            departureDelay: 131, arrivalDelay: 191, intermediateStops: dLine.intermediateStops
        )

        let updated = planned.updating(with: times, now: Self.beforeTrip)

        #expect(updated.legs[4].startTime == planned.legs[4].startTime.addingTimeInterval(78))
        #expect(updated.legs[3].arrivalDelay == 191)
    }

    @Test("A walk after a ride that turned late once its planned end had passed moves with the ride", .timeLimit(.minutes(5)))
    func walkAfterLateRideMoves() throws {
        let planned = try plannedItinerary()
        let ids = try rideIDs(planned)
        let bus = planned.legs[1]
        // Back from the background a minute after the 33 was due at the transfer, to
        // find it three minutes late: the rider is still aboard, not on the walk.
        let now = bus.endTime.addingTimeInterval(60)
        let times = [ids.bus33: LegTimes(
            startTime: bus.startTime, endTime: bus.endTime.addingTimeInterval(180), realTime: true,
            departureDelay: 0, arrivalDelay: 180, intermediateStops: nil
        )]

        let updated = planned.updating(with: times, now: now)

        #expect(updated.legs[2].startTime == updated.legs[1].endTime)
        #expect(updated.legs[2].duration == planned.legs[2].duration)
        #expect(updated.legs[0] == planned.legs[0])
    }

    @Test("The trip's ride and wait times follow its legs, and its walk time stays", .timeLimit(.minutes(5)))
    func tripTotalsFollowLegs() async throws {
        let planned = try plannedItinerary()
        let ids = try rideIDs(planned)
        var times = try await fetchedTimes()
        let dLine = try #require(times[ids.dLine])
        // The 33 runs 30 seconds early end to end; the D Line leaves 18 seconds late
        // and arrives 78 late, a minute longer aboard.
        times[ids.dLine] = LegTimes(
            startTime: dLine.startTime, endTime: dLine.endTime.addingTimeInterval(60), realTime: true,
            departureDelay: 131, arrivalDelay: 191, intermediateStops: dLine.intermediateStops
        )

        let updated = planned.updating(with: times, now: Self.beforeTrip)

        #expect(updated.duration == planned.duration + 108)
        #expect(updated.transitTime == planned.transitTime + 60)
        // The transfer wait: off the 33 30 seconds sooner, onto the D Line 18 later.
        #expect(updated.waitingTime == planned.waitingTime + 48)
        #expect(updated.walkTime == planned.walkTime)
    }

    @Test("A wait lost while a late ride overlapped the next one comes back when the ride recovers", .timeLimit(.minutes(5)))
    func waitComesBackAfterOverlap() throws {
        let planned = try plannedItinerary()
        let bus33 = try rideIDs(planned).bus33
        let bus = planned.legs[1]
        func times(late seconds: TimeInterval) -> [String: LegTimes] {
            [bus33: LegTimes(
                startTime: bus.startTime.addingTimeInterval(seconds), endTime: bus.endTime.addingTimeInterval(seconds),
                realTime: true, departureDelay: Int(seconds), arrivalDelay: Int(seconds), intermediateStops: nil
            )]
        }

        // A minute early leaves a minute's wait for the D Line; ten minutes late, the
        // walk to it ends after it has left.
        let early = planned.updating(with: times(late: -60), now: Self.beforeTrip)
        let late = early.updating(with: times(late: 600), now: Self.beforeTrip)
        let recovered = late.updating(with: times(late: -60), now: Self.beforeTrip)

        #expect(early.waitingTime == planned.waitingTime + 60)
        #expect(late.waitingTime == planned.waitingTime)
        #expect(recovered.waitingTime == early.waitingTime)
    }

    @Test("The trip's start, end and length follow its legs")
    func tripTimesFollowLegs() async throws {
        let planned = try plannedItinerary()
        let updated = planned.updating(with: try await fetchedTimes(), now: Self.beforeTrip)

        #expect(updated.startTime == Self.ms(1_797_971_041_000))
        #expect(updated.endTime == Self.ms(1_797_973_189_000))
        #expect(updated.duration == 2148)
        #expect(updated.transfers == planned.transfers)
    }

    @Test("A ride the server didn't answer keeps its planned times, and so does the walk after it")
    func unansweredRideKeepsPlannedTimes() async throws {
        let planned = try plannedItinerary()
        let ids = try rideIDs(planned)
        let times = try await fetchedTimes().filter { $0.key == ids.bus33 }

        let updated = planned.updating(with: times, now: Self.beforeTrip)

        #expect(updated.legs[3] == planned.legs[3])
        #expect(updated.legs[4] == planned.legs[4])
        #expect(updated.endTime == planned.endTime)
    }

    @Test("The same times applied twice change nothing more, and no times change nothing")
    func updatingIsIdempotent() async throws {
        let planned = try plannedItinerary()
        let times = try await fetchedTimes()
        let once = planned.updating(with: times, now: Self.beforeTrip)

        #expect(once.updating(with: times, now: Self.beforeTrip) == once)
        #expect(planned.updating(with: [:], now: Self.beforeTrip) == planned)
    }

    @Test("An inverted live timing update retains prior timing instead of producing a negative duration")
    func invertedLegTimesIgnored() throws {
        let planned = try plannedItinerary()
        let bus = planned.legs[1]
        let busID = try #require(bus.id)
        let inverted = LegTimes(
            startTime: bus.startTime,
            endTime: bus.startTime.addingTimeInterval(-60),
            realTime: true,
            departureDelay: 0,
            arrivalDelay: -60,
            intermediateStops: nil
        )

        #expect(bus.with(inverted) == bus)
        #expect(planned.updating(with: [busID: inverted], now: Self.beforeTrip) == planned)
    }

    @Test("Clamping the non-gap wait baseline prevents negative waitingTime and stays path-independent")
    func waitingTimeClampedAtBaseline() {
        let base = Self.ms(1_797_971_000_000)
        let first = Leg(
            startTime: base, endTime: base.addingTimeInterval(600),
            mode: "BUS", routeType: .bus, routeColor: nil, routeTextColor: nil, route: "1", agencyName: "Metro",
            from: Place(name: "A", lon: -122.3, lat: 47.6, vertexType: "TRANSIT", stopId: "1"),
            to: Place(name: "B", lon: -122.31, lat: 47.61, vertexType: "TRANSIT", stopId: "2"),
            legGeometry: LegGeometry(points: "", length: 0), distance: 1000, transitLeg: true, duration: 600,
            realTime: false, streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil,
            id: "r1"
        )
        let second = Leg(
            startTime: base.addingTimeInterval(900), endTime: base.addingTimeInterval(1500),
            mode: "BUS", routeType: .bus, routeColor: nil, routeTextColor: nil, route: "2", agencyName: "Metro",
            from: Place(name: "B", lon: -122.31, lat: 47.61, vertexType: "TRANSIT", stopId: "2"),
            to: Place(name: "C", lon: -122.32, lat: 47.62, vertexType: "TRANSIT", stopId: "3"),
            legGeometry: LegGeometry(points: "", length: 0), distance: 1000, transitLeg: true, duration: 600,
            realTime: false, streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil,
            id: "r2"
        )
        func times(delay seconds: TimeInterval) -> [String: LegTimes] {
            [
                "r1": LegTimes(
                    startTime: first.startTime.addingTimeInterval(seconds),
                    endTime: first.endTime.addingTimeInterval(seconds),
                    realTime: seconds != 0, departureDelay: Int(seconds), arrivalDelay: Int(seconds), intermediateStops: nil
                )
            ]
        }

        let now = base.addingTimeInterval(-60)

        // Consistent plan: 300s waitingTime matches the 300s gap between rides.
        let consistent = Itinerary(
            duration: 1500, startTime: first.startTime, endTime: second.endTime,
            walkTime: 0, transitTime: 1200, waitingTime: 300, walkDistance: 0,
            walkLimitExceeded: false, elevationLost: 0, elevationGained: 0, transfers: 1,
            legs: [first, second]
        )
        let consistentDelayed = consistent.updating(with: times(delay: 300), now: now)
        let consistentRecovered = consistentDelayed.updating(with: times(delay: 0), now: now)
        #expect(consistentDelayed.waitingTime == 0)
        #expect(consistentRecovered.waitingTime == 300)

        // Inconsistent plan: server reported 0 waitingTime despite a 300s gap.
        let inconsistent = Itinerary(
            duration: 1500, startTime: first.startTime, endTime: second.endTime,
            walkTime: 0, transitTime: 1200, waitingTime: 0, walkDistance: 0,
            walkLimitExceeded: false, elevationLost: 0, elevationGained: 0, transfers: 1,
            legs: [first, second]
        )
        let closed = inconsistent.updating(with: times(delay: 300), now: now)
        let partial = inconsistent.updating(with: times(delay: 200), now: now)
        let recoveredFromClosed = closed.updating(with: times(delay: 0), now: now)
        let recoveredFromPartial = partial.updating(with: times(delay: 0), now: now)
        let direct = inconsistent.updating(with: times(delay: 0), now: now)

        #expect(closed.waitingTime == 0)
        #expect(partial.waitingTime == 100)
        #expect(recoveredFromClosed.waitingTime == 300)
        #expect(recoveredFromPartial.waitingTime == 300)
        #expect(direct.waitingTime == 300)
    }

    // MARK: - Keeping Times Current

    @Test("Every ride is fetched until it has been over for the grace period")
    func pendingRides() throws {
        let planned = try plannedItinerary()
        let ids = try rideIDs(planned)
        let busEnd = planned.legs[1].endTime
        let dLineEnd = planned.legs[3].endTime
        let grace = LiveTripTimes.gracePeriod

        #expect(LiveTripTimes.pendingLegIDs(in: planned, now: Self.beforeTrip) == [ids.bus33, ids.dLine])
        #expect(LiveTripTimes.pendingLegIDs(in: planned, now: busEnd.addingTimeInterval(grace - 1)) == [ids.bus33, ids.dLine])
        #expect(LiveTripTimes.pendingLegIDs(in: planned, now: busEnd.addingTimeInterval(grace)) == [ids.dLine])
        #expect(LiveTripTimes.pendingLegIDs(in: planned, now: dLineEnd.addingTimeInterval(grace)).isEmpty)
    }

    @Test("The wait doubles with each failure in a row, up to five minutes")
    func backoff() {
        let delays = (0...5).map { LiveTripTimes.delay(afterFailures: $0) }
        #expect(delays == [.seconds(30), .seconds(60), .seconds(120), .seconds(240), .seconds(300), .seconds(300)])
        #expect(LiveTripTimes.delay(afterFailures: 40) == .seconds(300))
    }

    @Test("A trip whose first ride is more than an hour away fetches nothing until it is an hour away")
    func farRideWaits() async throws {
        let planned = try plannedItinerary()
        let firstRide = planned.legs[1].startTime
        let threeHoursBefore = firstRide.addingTimeInterval(-3 * 60 * 60)
        let service = ScriptedLegTimesService(answers: [])
        let far = LiveTripTimes(itinerary: planned, service: service, environment: .fixed(now: threeHoursBefore)) { _ in }

        #expect(await far.refresh() == .seconds(2 * 60 * 60))
        #expect(service.requestedIDs.isEmpty)

        let soon = LiveTripTimes(
            itinerary: planned, service: service, environment: .fixed(now: firstRide.addingTimeInterval(-30 * 60))
        ) { _ in }
        #expect(await soon.refresh() == .seconds(30))
        #expect(service.requestedIDs.count == 1)
    }

    @Test("Fractional waits before the lookahead window round up instead of returning zero")
    func fractionalLookaheadRoundsUpWithoutZeroWait() throws {
        let planned = try plannedItinerary()
        let firstRide = planned.legs[1].startTime
        let boundary = firstRide.addingTimeInterval(-LiveTripTimes.lookahead)

        #expect(LiveTripTimes.waitForLookahead(itinerary: planned, now: boundary) == nil)
        #expect(LiveTripTimes.waitForLookahead(itinerary: planned, now: boundary.addingTimeInterval(-0.001)) == .seconds(1))
        #expect(LiveTripTimes.waitForLookahead(itinerary: planned, now: boundary.addingTimeInterval(-0.25)) == .seconds(1))
        #expect(LiveTripTimes.waitForLookahead(itinerary: planned, now: boundary.addingTimeInterval(-0.49)) == .seconds(1))
        #expect(LiveTripTimes.waitForLookahead(itinerary: planned, now: boundary.addingTimeInterval(-1.4)) == .seconds(2))
    }

    @Test("Starting just before the lookahead boundary sleeps once and fetches instead of spinning", .timeLimit(.minutes(5)))
    func loopDoesNotSpinBeforeLookaheadBoundary() async throws {
        let planned = try plannedItinerary()
        let firstRide = planned.legs[1].startTime
        let justBeforeLookahead = firstRide.addingTimeInterval(-(LiveTripTimes.lookahead + 0.25))
        let service = ScriptedLegTimesService(answers: [.success(try await fetchedTimes())])
        let clock = TestClock(now: justBeforeLookahead)
        var waits: [Duration] = []
        var environment = LiveTripTimesEnvironment()
        environment.now = { clock.now }
        environment.sleep = { delay in
            waits.append(delay)
            if waits.count >= 5 {
                throw CancellationError()
            }
            if service.requestedIDs.isEmpty {
                let seconds = Double(delay.components.seconds) + Double(delay.components.attoseconds) / 1e18
                clock.now = clock.now.addingTimeInterval(seconds)
            } else {
                clock.now = planned.endTime.addingTimeInterval(LiveTripTimes.gracePeriod)
            }
        }
        let times = LiveTripTimes(itinerary: planned, service: service, environment: environment) { _ in }

        times.start()
        await times.runningTask?.value

        #expect(waits == [.seconds(1), .seconds(30)])
        #expect(service.requestedIDs.count == 1)
    }

    @Test("A fetch applies the trip's new times and reports them once")
    func refreshAppliesAndReports() async throws {
        let planned = try plannedItinerary()
        let service = ScriptedLegTimesService(answers: [.success(try await fetchedTimes()), .success(try await fetchedTimes())])
        var reported: [Itinerary] = []
        let times = LiveTripTimes(itinerary: planned, service: service, environment: .fixed(now: Self.beforeTrip)) {
            reported.append($0)
        }

        #expect(await times.refresh() == .seconds(30))
        #expect(await times.refresh() == .seconds(30))

        #expect(service.requestedIDs == [planned.legs.compactMap(\.id), planned.legs.compactMap(\.id)])
        #expect(reported.count == 1)
        #expect(reported.first?.legs[1].startTime == Self.ms(1_797_971_356_000))
        #expect(times.itinerary == reported.first)
    }

    @Test("A failed fetch keeps the times and waits longer, and a good one goes back to 30 seconds")
    func failedFetchBacksOff() async throws {
        let planned = try plannedItinerary()
        let service = ScriptedLegTimesService(answers: [
            .failure(URLError(.notConnectedToInternet)),
            .failure(URLError(.timedOut)),
            .success(try await fetchedTimes())
        ])
        var reported = 0
        let times = LiveTripTimes(itinerary: planned, service: service, environment: .fixed(now: Self.beforeTrip)) { _ in
            reported += 1
        }

        #expect(await times.refresh() == .seconds(60))
        #expect(times.itinerary == planned)
        #expect(await times.refresh() == .seconds(120))
        #expect(await times.refresh() == .seconds(30))
        #expect(reported == 1)
    }

    @Test("An answer with errors and not one leg backs off like any failed fetch", .timeLimit(.minutes(5)))
    func noLegsWithErrorsBacksOff() async throws {
        let planned = try plannedItinerary()
        let answer = Self.noLegsAnswered + #", "errors": [{"message": "Exception while fetching data (/leg0)"}]}"#
        let loader = RecordingDataLoader { _ in Data(answer.utf8) }
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)
        let times = LiveTripTimes(itinerary: planned, service: service, environment: .fixed(now: Self.beforeTrip)) { _ in }

        #expect(await times.refresh() == .seconds(60))
        #expect(await times.refresh() == .seconds(120))
        #expect(times.itinerary == planned)
    }

    @Test("Once every ride is over there is nothing left to fetch")
    func nothingLeftAfterTheTrip() async throws {
        let planned = try plannedItinerary()
        let afterTrip = planned.endTime.addingTimeInterval(LiveTripTimes.gracePeriod)
        let service = ScriptedLegTimesService(answers: [])
        let times = LiveTripTimes(itinerary: planned, service: service, environment: .fixed(now: afterTrip)) { _ in }

        #expect(await times.refresh() == nil)
        #expect(service.requestedIDs.isEmpty)
    }

    @Test("A fetch still out when the trip stops is dropped")
    func stoppedFetchIsDropped() async throws {
        let planned = try plannedItinerary()
        let service = ScriptedLegTimesService(answers: [.success(try await fetchedTimes())])
        service.holdsAnswers = true
        var reported = 0
        let times = LiveTripTimes(itinerary: planned, service: service, environment: .fixed(now: Self.beforeTrip)) { _ in
            reported += 1
        }

        let refresh = Task { await times.refresh() }
        await service.waitForRequest()
        times.stop()
        service.releaseAnswers()

        #expect(await refresh.value == nil)
        #expect(reported == 0)
        #expect(times.itinerary == planned)
    }

    @Test("A trip with no leg the server can fetch never starts fetching")
    func tripWithoutIDsNeverStarts() {
        let walk = TestHelpers.itinerary()
        let service = ScriptedLegTimesService(answers: [])
        let times = LiveTripTimes(itinerary: walk, service: service, environment: .fixed(now: walk.startTime)) { _ in }

        times.start()

        #expect(!times.isRunning)
        #expect(service.requestedIDs.isEmpty)
    }

    // The time limits below only stop a test that never ends. They are generous because
    // a busy CI runner can keep the main actor from these tests for two minutes.
    @Test("Started, it fetches at once, waits, and ends when the trip is over", .timeLimit(.minutes(5)))
    func loopRunsUntilTheTripIsOver() async throws {
        let planned = try plannedItinerary()
        let service = ScriptedLegTimesService(answers: [.success(try await fetchedTimes())])
        let clock = TestClock(now: Self.beforeTrip)
        var waits: [Duration] = []
        var environment = LiveTripTimesEnvironment()
        environment.now = { clock.now }
        environment.sleep = { delay in
            waits.append(delay)
            clock.now = planned.endTime.addingTimeInterval(LiveTripTimes.gracePeriod)
        }
        let times = LiveTripTimes(itinerary: planned, service: service, environment: environment) { _ in }

        times.start()
        await times.runningTask?.value

        #expect(service.requestedIDs.count == 1)
        #expect(waits == [.seconds(30)])
        #expect(!times.isRunning)
    }

    @Test("In the background it waits, and coming back fetches at once", .timeLimit(.minutes(5)))
    func backgroundPausesAndForegroundFetches() async throws {
        let planned = try plannedItinerary()
        let times30 = try await fetchedTimes()
        let service = ScriptedLegTimesService(answers: [.success(times30), .success(times30)])
        let center = NotificationCenter()
        var environment = LiveTripTimesEnvironment.fixed(now: Self.beforeTrip)
        environment.lifecycleCenter = center
        environment.sleep = { _ in try await Task.sleep(for: .seconds(3600)) }
        let times = LiveTripTimes(itinerary: planned, service: service, environment: environment) { _ in }

        times.start()
        await service.waitForRequest()
        #expect(times.isRunning)

        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        try #require(!times.isRunning)

        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        try #require(times.isRunning)
        await service.waitForRequest()
        #expect(service.requestedIDs.count == 2)

        times.stop()
        #expect(!times.isRunning)
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        #expect(!times.isRunning)
    }

    @Test("Off screen it waits, and back on screen it fetches at once", .timeLimit(.minutes(5)))
    func offScreenPausesAndOnScreenFetches() async throws {
        let planned = try plannedItinerary()
        let times30 = try await fetchedTimes()
        let service = ScriptedLegTimesService(answers: [.success(times30), .success(times30)])
        let center = NotificationCenter()
        var environment = LiveTripTimesEnvironment.fixed(now: Self.beforeTrip)
        environment.lifecycleCenter = center
        environment.sleep = { _ in try await Task.sleep(for: .seconds(3600)) }
        let times = LiveTripTimes(itinerary: planned, service: service, environment: environment) { _ in }

        times.start()
        await service.waitForRequest()

        times.setOnScreen(false)
        #expect(!times.isRunning)
        // Coming back to the app doesn't bring the directions back with it.
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        #expect(!times.isRunning)

        times.setOnScreen(true)
        try #require(times.isRunning)
        await service.waitForRequest()
        #expect(service.requestedIDs.count == 2)

        // Nor do the directions coming back while the app is in the background.
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        times.setOnScreen(false)
        times.setOnScreen(true)
        #expect(!times.isRunning)
        times.stop()
    }

    // MARK: - The Planner

    private func makeViewModel(apiService: APIService, sleep: @escaping (Duration) async throws -> Void) -> TripPlannerViewModel {
        var environment = LiveTripTimesEnvironment.fixed(now: Self.beforeTrip)
        environment.sleep = sleep
        environment.lifecycleCenter = NotificationCenter()
        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(enabledModes: [.transit, .walk]),
            apiService: apiService,
            mapCoordinator: MapCoordinator(mapProvider: MockMapProvider()),
            notificationCenter: NotificationCenter(),
            currentLocationProvider: { nil },
            liveTimesEnvironment: environment
        )
        viewModel.selectedOrigin = TestHelpers.location(title: "Seattle Center", lat: 47.6205, lon: -122.3493)
        viewModel.selectedDestination = TestHelpers.location(title: "Ballard", lat: 47.6687, lon: -122.3847)
        return viewModel
    }

    @Test("Starting a trip fetches its times, and only that trip reads them", .timeLimit(.minutes(5)))
    func startedTripGetsLiveTimes() async throws {
        let planned = try plannedItinerary()
        let service = LiveTimesAPIService(answers: [.success(try await fetchedTimes())])
        let viewModel = makeViewModel(apiService: service) { _ in throw CancellationError() }

        viewModel.handleTripStarted(planned)
        await viewModel.liveTimesTask?.value

        #expect(service.requestedIDs == [planned.legs.compactMap(\.id)])
        let live = viewModel.itineraryWithLiveTimes(planned)
        #expect(live.legs[1].startTime == Self.ms(1_797_971_356_000))
        #expect(viewModel.selectedItinerary == planned)
        if case .directions(let trip) = viewModel.activeSheet {
            #expect(trip.itinerary == planned)
        } else {
            Issue.record("Starting a trip should present its directions")
        }

        // Another of the plan's trips, the one the rider looked at before starting this one.
        let otherTrip = TestHelpers.itinerary()
        #expect(viewModel.itineraryWithLiveTimes(otherTrip) == otherTrip)
    }

    @Test("A REST server's trips keep their planned times")
    func restTripsKeepPlannedTimes() throws {
        let planned = try plannedItinerary()
        let viewModel = makeViewModel(apiService: TestFixtures.MockAPIService()) { _ in throw CancellationError() }

        viewModel.handleTripStarted(planned)

        #expect(viewModel.liveTimesTask == nil)
        #expect(viewModel.itineraryWithLiveTimes(planned) == planned)
    }

    @Test("Ending the trip stops fetching and drops its live times", .timeLimit(.minutes(5)))
    func endingTheTripStops() async throws {
        let planned = try plannedItinerary()
        let service = LiveTimesAPIService(answers: [.success(try await fetchedTimes())])
        let viewModel = makeViewModel(apiService: service) { _ in try await Task.sleep(for: .seconds(3600)) }

        viewModel.handleTripStarted(planned)
        await service.waitForRequest()
        #expect(viewModel.liveTimesTask != nil)

        await viewModel.endTrip()

        #expect(viewModel.liveTimesTask == nil)
        #expect(viewModel.liveItinerary == nil)
        #expect(viewModel.itineraryWithLiveTimes(planned) == planned)
    }

    @Test("Directions off screen stop fetching, and back on screen fetch at once", .timeLimit(.minutes(5)))
    func directionsOffScreenPause() async throws {
        let planned = try plannedItinerary()
        let times = try await fetchedTimes()
        let service = LiveTimesAPIService(answers: [.success(times), .success(times)])
        let viewModel = makeViewModel(apiService: service) { _ in try await Task.sleep(for: .seconds(3600)) }

        viewModel.handleTripStarted(planned)
        defer { viewModel.resetTripPlanner() }
        await service.waitForRequest()

        viewModel.setLiveTimesOnScreen(false)
        try #require(viewModel.liveTimesTask == nil)

        viewModel.setLiveTimesOnScreen(true)
        try #require(viewModel.liveTimesTask != nil)
        await service.waitForRequest()
        #expect(service.requestedIDs.count == 2)
    }

    @Test("Changing the trip's endpoints stops fetching", .timeLimit(.minutes(5)))
    func invalidatingStops() async throws {
        let planned = try plannedItinerary()
        let service = LiveTimesAPIService(answers: [.success(try await fetchedTimes())])
        let viewModel = makeViewModel(apiService: service) { _ in try await Task.sleep(for: .seconds(3600)) }

        viewModel.handleTripStarted(planned)
        await service.waitForRequest()

        viewModel.setLocation(TestHelpers.location(title: "Fremont", lat: 47.6510, lon: -122.3500), for: .destination)

        #expect(viewModel.liveTimesTask == nil)
        #expect(viewModel.liveItinerary == nil)
    }
}

// MARK: - Test Doubles

extension LiveTripTimesEnvironment {
    /// A clock stopped at `now`, and waits that end the fetch loop.
    static func fixed(now: Date) -> LiveTripTimesEnvironment {
        var environment = LiveTripTimesEnvironment()
        environment.now = { now }
        environment.sleep = { _ in throw CancellationError() }
        environment.lifecycleCenter = NotificationCenter()
        return environment
    }
}

/// A settable clock.
private final class TestClock {
    var now: Date
    init(now: Date) { self.now = now }
}

/// Answers every request with `respond`, and keeps each request's body.
private final class RecordingDataLoader: NSObject, URLDataLoader {
    private let respond: (URLRequest) -> Data
    private(set) var bodies: [Data] = []

    init(respond: @escaping (URLRequest) -> Data) {
        self.respond = respond
    }

    func dataTask(
        with request: URLRequest,
        completionHandler: @escaping @Sendable (Data?, URLResponse?, Error?) -> Void
    ) -> URLSessionDataTask {
        fatalError("Not used: the services load with data(for:)")
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        bodies.append(request.httpBody ?? Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (respond(request), response)
    }
}

/// Answers leg fetches in order, and keeps the ids each asked for. With `holdsAnswers`,
/// each answer waits for `releaseAnswers()`.
@MainActor
private final class ScriptedLegTimesService: LegTimesService {
    private var answers: [Result<[String: LegTimes], Error>]
    private(set) var requestedIDs: [[String]] = []
    var holdsAnswers = false

    private var requestWaiters: [CheckedContinuation<Void, Never>] = []
    private var heldAnswers: [CheckedContinuation<Void, Never>] = []
    private var requestsSeen = 0
    private var requestsAwaited = 0

    init(answers: [Result<[String: LegTimes], Error>]) {
        self.answers = answers
    }

    func fetchLegTimes(ids: [String]) async throws -> [String: LegTimes] {
        requestedIDs.append(ids)
        requestsSeen += 1
        let waiters = requestWaiters
        requestWaiters = []
        waiters.forEach { $0.resume() }

        if holdsAnswers {
            await withCheckedContinuation { heldAnswers.append($0) }
        }
        guard !answers.isEmpty else { return [:] }
        return try answers.removeFirst().get()
    }

    /// Returns once a request has come in that no earlier call waited for.
    func waitForRequest() async {
        requestsAwaited += 1
        if requestsSeen >= requestsAwaited { return }
        await withCheckedContinuation { requestWaiters.append($0) }
    }

    func releaseAnswers() {
        let held = heldAnswers
        heldAnswers = []
        held.forEach { $0.resume() }
    }
}

/// A planning service that can also fetch legs, as `GraphQLAPIService` can. These tests
/// start trips without planning them.
@MainActor
private final class LiveTimesAPIService: APIService, LegTimesService {
    private let legs: ScriptedLegTimesService

    init(answers: [Result<[String: LegTimes], Error>]) {
        legs = ScriptedLegTimesService(answers: answers)
    }

    func fetchPlan(_ request: TripPlanRequest) async throws -> OTPResponse {
        throw OTPKitError.invalidResponse()
    }

    var requestedIDs: [[String]] {
        legs.requestedIDs
    }

    func waitForRequest() async {
        await legs.waitForRequest()
    }

    func fetchLegTimes(ids: [String]) async throws -> [String: LegTimes] {
        try await legs.fetchLegTimes(ids: ids)
    }
}
