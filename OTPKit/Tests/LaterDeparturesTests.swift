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

/// Later departures: asking the server for the rides after one, when the rail offers
/// them, and keeping them fresh while it does.
///
/// `graphql_plan_leg_ids.json` is a live Puget Sound plan: walk, the 33, walk, the D Line,
/// walk, each walk ending as the next ride leaves. `graphql_later_departures.json` is the
/// same server's answer for the three rides after that 33, from its stop to its stop: a
/// 24, a 33, a 24. `graphql_later_departures_live.json` is its answer for a Link ride from
/// Westlake that afternoon, with predictions.
@Suite("Later departures")
@MainActor
struct LaterDeparturesTests {

    // MARK: - Fixtures

    /// - Parameter withLegIDs: False gives what a server before OTP 2.7 sends: the same
    ///   plan, without leg ids.
    /// - Parameter nonstopRides: True gives the same rides with no stops on the way.
    private func plannedItinerary(withLegIDs: Bool = true, nonstopRides: Bool = false) throws -> Itinerary {
        var data = Fixtures.loadData(file: "graphql_plan_leg_ids.json")
        if !withLegIDs || nonstopRides {
            var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            var plan = try #require((json["data"] as? [String: Any])?["plan"] as? [String: Any])
            var itineraries = try #require(plan["itineraries"] as? [[String: Any]])
            var legs = try #require(itineraries[0]["legs"] as? [[String: Any]])
            for index in legs.indices {
                if !withLegIDs { legs[index]["id"] = nil }
                if nonstopRides { legs[index]["intermediatePlaces"] = nil }
            }
            itineraries[0]["legs"] = legs
            plan["itineraries"] = itineraries
            json["data"] = ["plan": plan]
            data = try JSONSerialization.data(withJSONObject: json)
        }
        let envelope = try JSONDecoder.otpDecoder().decode(GraphQLEnvelope<GraphQLPlanData>.self, from: data)
        return try #require(envelope.data?.plan?.toPlan().itineraries.first)
    }

    private static let walkToBus = 0, bus33 = 1, walkToDLine = 2, dLine = 3

    /// The plan with the ride at `index` running `seconds` late, as live trip times make
    /// it before the trip begins: the walks next to it move with it, the other ride
    /// doesn't.
    private func itinerary(rideAt index: Int, late seconds: TimeInterval) throws -> Itinerary {
        let planned = try plannedItinerary()
        let ride = planned.legs[index]
        let times = LegTimes(
            startTime: ride.startTime.addingTimeInterval(seconds),
            endTime: ride.endTime.addingTimeInterval(seconds),
            realTime: true,
            departureDelay: Int(seconds),
            arrivalDelay: Int(seconds),
            intermediateStops: nil
        )
        return planned.updating(with: [try #require(ride.id): times], now: planned.startTime.addingTimeInterval(-60))
    }

    /// The 33 late: the walk after it ends after the D Line leaves.
    private func itinerary(bus33Late seconds: TimeInterval) throws -> Itinerary {
        try itinerary(rideAt: Self.bus33, late: seconds)
    }

    private func service(answering json: Data) -> (GraphQLAPIService, AnsweringDataLoader) {
        let loader = AnsweringDataLoader(answer: json)
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)
        return (service, loader)
    }

    private func laterDepartures(file: String = "graphql_later_departures.json") async throws -> [Leg] {
        let (service, _) = service(answering: Fixtures.loadData(file: file))
        return try await service.fetchLaterDepartures(after: "leg", count: 3)
    }

    // MARK: - Asking the Server

    @Test("Asks for the rides after one by its id, from exactly its stops")
    func requestAsksByLegID() async throws {
        let (service, loader) = service(answering: Fixtures.loadData(file: "graphql_later_departures.json"))
        _ = try await service.fetchLaterDepartures(after: "the-33", count: 3)

        let body = try #require(loader.bodies.first)
        let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let variables = try #require(payload["variables"] as? [String: Any])
        let query = try #require(payload["query"] as? String)
        #expect(variables["id"] as? String == "the-33")
        #expect(variables["count"] as? Int == 3)
        #expect(query.contains("leg(id: $id)"))
        #expect(query.contains("nextLegs(numberOfLegs: $count)"))
        // Another platform of the same station is somewhere else to wait.
        #expect(!query.contains("ModesWithParentStation"))
    }

    @Test("The rides after one go from its stop to its stop, on any route, soonest first")
    func laterDeparturesDecode() async throws {
        let bus = try plannedItinerary().legs[Self.bus33]
        let departures = try await laterDepartures()

        #expect(departures.map(\.route) == ["24", "33", "24"])
        #expect(departures.allSatisfy { $0.from.stopId == bus.from.stopId && $0.to.stopId == bus.to.stopId })
        #expect(departures.allSatisfy { $0.transitLeg == true && $0.id != nil })
        #expect(departures.map(\.startTime) == departures.map(\.startTime).sorted())
        #expect(try #require(departures.first).startTime > bus.startTime)
    }

    @Test("An answer out of order comes back soonest first")
    func outOfOrderAnswerIsSorted() async throws {
        var json = try #require(try JSONSerialization.jsonObject(
            with: Fixtures.loadData(file: "graphql_later_departures.json")
        ) as? [String: Any])
        var leg = try #require((json["data"] as? [String: Any])?["leg"] as? [String: Any])
        leg["nextLegs"] = Array(try #require(leg["nextLegs"] as? [Any]).reversed())
        json["data"] = ["leg": leg]
        let (service, _) = service(answering: try JSONSerialization.data(withJSONObject: json))

        let departures = try await service.fetchLaterDepartures(after: "leg", count: 3)
        // The routes read the same both ways; the times don't.
        let starts = departures.map(\.startTime)
        #expect(starts.count == 3)
        #expect(starts == starts.sorted())
    }

    @Test("Each ride after one carries its own prediction")
    func laterDeparturesCarryPredictions() async throws {
        let departures = try await laterDepartures(file: "graphql_later_departures_live.json")

        #expect(departures.map(\.route) == ["2 Line", "1 Line", "2 Line"])
        // 114, 23 and 164 seconds late.
        #expect(departures.map(\.departureStatus) == [.late(minutes: 2), .onTime, .late(minutes: 3)])
    }

    @Test("A ride the server can no longer find has no rides after it")
    func goneRideHasNone() async throws {
        let (service, _) = service(answering: Data(#"{"data":{"leg":null}}"#.utf8))
        let departures = try await service.fetchLaterDepartures(after: "gone", count: 3)
        #expect(departures.isEmpty)
    }

    @Test("An answer without data fails with the server's message")
    func errorWithoutDataThrows() async throws {
        let (service, _) = service(answering: Data(#"{"errors":[{"message":"Not available"}]}"#.utf8))
        await #expect(throws: OTPKitError.self) {
            try await service.fetchLaterDepartures(after: "leg", count: 3)
        }
    }

    @Test("GraphQL errors with null or empty leg data throw instead of returning empty")
    func errorWithNullOrEmptyDataThrows() async throws {
        let payloads = [
            (#"{"data":{"leg":null},"errors":[{"message":"Internal error"}]}"#, "Internal error"),
            (#"{"data":{"leg":{"nextLegs":null}},"errors":[{"message":"Timeout"}]}"#, "Timeout"),
            (#"{"data":{"leg":{"nextLegs":[]}},"errors":[{"message":"Upstream failure"}]}"#, "Upstream failure")
        ]

        for (body, expectedMessage) in payloads {
            let (service, _) = service(answering: Data(body.utf8))
            do {
                _ = try await service.fetchLaterDepartures(after: "leg", count: 3)
                Issue.record("Expected apiError(\(expectedMessage)) for payload: \(body)")
            } catch let error as OTPKitError {
                guard case .apiError(let message, _) = error else {
                    Issue.record("Expected .apiError, got \(error)")
                    continue
                }
                #expect(message == expectedMessage)
            }
        }
    }

    @Test("Partial GraphQL errors keep returned departures")
    func partialErrorWithDeparturesKeepsDepartures() async throws {
        var json = try #require(try JSONSerialization.jsonObject(
            with: Fixtures.loadData(file: "graphql_later_departures.json")
        ) as? [String: Any])
        json["errors"] = [["message": "Partial warning"]]
        let (service, _) = service(answering: try JSONSerialization.data(withJSONObject: json))

        let departures = try await service.fetchLaterDepartures(after: "leg", count: 3)
        #expect(departures.count == 3)
    }

    @Test("A GraphQL error with null leg keeps cached departures and backs off")
    func graphQLErrorWithNullLegKeepsCachedDeparturesAndBacksOff() async throws {
        let loader = AnsweringDataLoader(answers: [
            Fixtures.loadData(file: "graphql_later_departures.json"),
            Data(#"{"data":{"leg":null},"errors":[{"message":"Internal error"}]}"#.utf8)
        ])
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)
        var store: LaterDepartures?
        var waits: [Duration] = []
        var cachedCounts: [Int?] = []
        var environment = LiveTripTimesEnvironment.fixed(now: .now)
        environment.sleep = { duration in
            waits.append(duration)
            cachedCounts.append(store?.departures(after: "the-33", now: .distantPast)?.count)
            if waits.count == 2 { throw CancellationError() }
        }
        let laterDepartures = LaterDepartures(service: service, environment: environment)
        store = laterDepartures

        await laterDepartures.keepFresh(after: "the-33")

        #expect(waits == [.seconds(30), .seconds(60)])
        #expect(cachedCounts == [3, 3])
    }

    // MARK: - When the Rail Offers Them

    @Test("A plan's own times never miss a connection")
    func plannedTimesMissNothing() throws {
        let planned = try plannedItinerary()
        let progress = TripProgress(itinerary: planned, now: planned.startTime)
        #expect(progress.legs.indices.allSatisfy { !progress.missesConnection(boardingLegAt: $0) })
    }

    @Test("Reaching the stop up to a minute after the ride leaves is no warning, and later is")
    func missedConnectionMargin() throws {
        let start = try plannedItinerary().startTime

        let minuteLate = TripProgress(itinerary: try itinerary(bus33Late: 60), now: start)
        #expect(!minuteLate.missesConnection(boardingLegAt: Self.dLine))

        let later = TripProgress(itinerary: try itinerary(bus33Late: 61), now: start)
        #expect(later.missesConnection(boardingLegAt: Self.dLine))
        #expect(!later.missesConnection(boardingLegAt: Self.bus33))
    }

    @Test("A missed connection is offered once the rider is on the ride before it")
    func missedConnectionOnTheRideBefore() throws {
        let late = try itinerary(bus33Late: 180)
        let bus = late.legs[Self.bus33]

        let walkingToBus = TripProgress(itinerary: late, now: bus.startTime.addingTimeInterval(-30))
        #expect(walkingToBus.phase == .walking(legIndex: Self.walkToBus))
        #expect(walkingToBus.laterDeparturesReason(forLegAt: Self.dLine) == nil)

        let onBus = TripProgress(itinerary: late, now: bus.startTime.addingTimeInterval(120))
        #expect(onBus.laterDeparturesReason(forLegAt: Self.dLine) == .missedConnection)

        let onTime = TripProgress(itinerary: try plannedItinerary(), now: bus.startTime.addingTimeInterval(120))
        #expect(onTime.laterDeparturesReason(forLegAt: Self.dLine) == nil)
    }

    @Test("While the rider waits at the stop, the ride's later departures are offered")
    func waitingAtTheStop() throws {
        // The D Line two minutes late, the 33 on time: a wait opens at the D Line's stop.
        let dLine = try plannedItinerary().legs[Self.dLine]
        let live = try itinerary(rideAt: Self.dLine, late: 120)

        let waiting = TripProgress(itinerary: live, now: dLine.startTime.addingTimeInterval(60))
        #expect(waiting.phase == .waiting(boardingLegIndex: Self.dLine))
        #expect(waiting.laterDeparturesReason(forLegAt: Self.dLine) == .waiting)
        #expect(waiting.laterDeparturesReason(forLegAt: Self.bus33) == nil)
    }

    @Test("Just after a ride leaves, its later departures are offered until it reaches its next stop")
    func departedUntilTheNextStop() throws {
        let planned = try plannedItinerary()
        let dLine = planned.legs[Self.dLine]
        let firstStopLeaves = try #require(dLine.intermediateStops?.first?.departure)

        let justLeft = TripProgress(itinerary: planned, now: dLine.startTime.addingTimeInterval(1))
        #expect(justLeft.phase == .riding(legIndex: Self.dLine))
        #expect(justLeft.laterDeparturesReason(forLegAt: Self.dLine) == .departed)

        let pastFirstStop = TripProgress(itinerary: planned, now: firstStopLeaves.addingTimeInterval(1))
        #expect(pastFirstStop.phase == .riding(legIndex: Self.dLine))
        #expect(pastFirstStop.laterDeparturesReason(forLegAt: Self.dLine) == nil)
    }

    @Test("A ride with no stops on the way has just left for two minutes, not until it arrives")
    func nonstopRideJustLeft() throws {
        let planned = try plannedItinerary(nonstopRides: true)
        let dLine = planned.legs[Self.dLine]
        #expect(dLine.intermediateStops?.isEmpty != false)

        let justLeft = TripProgress(itinerary: planned, now: dLine.startTime.addingTimeInterval(119))
        #expect(justLeft.phase == .riding(legIndex: Self.dLine))
        #expect(justLeft.laterDeparturesReason(forLegAt: Self.dLine) == .departed)

        let aboard = TripProgress(itinerary: planned, now: dLine.startTime.addingTimeInterval(120))
        #expect(aboard.phase == .riding(legIndex: Self.dLine))
        #expect(aboard.laterDeparturesReason(forLegAt: Self.dLine) == nil)
    }

    @Test("A ride the rider reached the stop too late for is offered for as long as it runs")
    func missedRideStaysOffered() throws {
        let late = try itinerary(bus33Late: 180)
        let reachedStop = late.legs[Self.walkToDLine].endTime
        let dLine = late.legs[Self.dLine]
        #expect(try #require(dLine.intermediateStops?.first?.departure) < reachedStop)

        // The clock says riding: the walk is over and the D Line is still running.
        let missed = TripProgress(itinerary: late, now: reachedStop.addingTimeInterval(30))
        #expect(missed.phase == .riding(legIndex: Self.dLine))
        #expect(missed.laterDeparturesReason(forLegAt: Self.dLine) == .departed)

        let onTime = TripProgress(itinerary: try plannedItinerary(), now: reachedStop.addingTimeInterval(30))
        #expect(onTime.phase == .riding(legIndex: Self.dLine))
        #expect(onTime.laterDeparturesReason(forLegAt: Self.dLine) == nil)
    }

    @Test("Walks, and rides without a leg id, are never offered")
    func needsATransitLegWithAnID() throws {
        let planned = try plannedItinerary(withLegIDs: false)
        let dLine = planned.legs[Self.dLine]
        let departed = TripProgress(itinerary: planned, now: dLine.startTime.addingTimeInterval(1))
        #expect(departed.laterDeparturesReason(forLegAt: Self.dLine) == nil)

        let walking = TripProgress(itinerary: try plannedItinerary(), now: dLine.startTime.addingTimeInterval(-30))
        #expect(walking.laterDeparturesReason(forLegAt: Self.walkToDLine) == nil)
    }

    // MARK: - On the Rail

    /// The later departures a rail row would draw, found by type, or nil when it has none.
    private func section<V: View>(in view: V) -> LaterDeparturesSection? {
        try? view.inspect().find(LaterDeparturesSection.self).actualView()
    }

    @Test("Each reason draws them on the card of the ride they belong to")
    func railRowsCarryThem() throws {
        let late = try itinerary(bus33Late: 180)
        let onBus = TripProgress(itinerary: late, now: late.legs[Self.bus33].startTime.addingTimeInterval(120))
        let upcoming = section(in: BoardRowContent(progress: onBus, legIndex: Self.dLine, state: .upcoming, isFocused: false))
        let focused = section(in: BoardRowContent(progress: onBus, legIndex: Self.dLine, state: .upcoming, isFocused: true))
        let upcomingReason = upcoming?.reason
        let upcomingLegID = upcoming?.leg.id
        let focusedReason = focused?.reason
        #expect(upcomingReason == .missedConnection)
        #expect(upcomingLegID == late.legs[Self.dLine].id)
        #expect(focusedReason == .missedConnection)
        #expect(section(in: RideRowContent(progress: onBus, legIndex: Self.bus33)) == nil)

        let waitingAt = try itinerary(rideAt: Self.dLine, late: 120)
        let waiting = TripProgress(itinerary: waitingAt, now: try plannedItinerary().legs[Self.dLine].startTime.addingTimeInterval(60))
        let waitingReason = section(in: BoardRowContent(progress: waiting, legIndex: Self.dLine, state: .current, isFocused: false))?.reason
        #expect(waitingReason == .waiting)

        let planned = try plannedItinerary()
        let justLeft = TripProgress(itinerary: planned, now: planned.legs[Self.dLine].startTime.addingTimeInterval(1))
        let departedReason = section(in: RideRowContent(progress: justLeft, legIndex: Self.dLine))?.reason
        #expect(departedReason == .departed)
    }

    /// The state of the row `id` on the rail.
    private func state(of id: String, in progress: TripProgress) throws -> RailRow.State {
        try #require(progress.rows.first { $0.id == id }).state
    }

    @Test("A ride that leaves before the rider reaches its stop keeps its warning, and isn't boarded")
    func rideLeavesWithoutTheRider() throws {
        let late = try itinerary(bus33Late: 180)
        let dLine = late.legs[Self.dLine]
        let walk = late.legs[Self.walkToDLine]

        let onBus = TripProgress(itinerary: late, now: dLine.startTime.addingTimeInterval(30))
        #expect(onBus.phase == .riding(legIndex: Self.bus33))
        let walking = TripProgress(itinerary: late, now: walk.startTime.addingTimeInterval(60))
        #expect(walking.phase == .walking(legIndex: Self.walkToDLine))

        for progress in [onBus, walking] {
            #expect(progress.now > dLine.startTime)
            let state = try state(of: "board-3", in: progress)
            #expect(state == .upcoming)
            for isFocused in [false, true] {
                let row = BoardRowContent(progress: progress, legIndex: Self.dLine, state: state, isFocused: isFocused)
                let reason = section(in: row)?.reason
                #expect(reason == .missedConnection)
            }
        }

        // Once the walk ends the clock says riding, and the ride's own card takes over.
        let atStop = TripProgress(itinerary: late, now: walk.endTime.addingTimeInterval(1))
        #expect(try state(of: "board-3", in: atStop) == .done)
        #expect(section(in: RideRowContent(progress: atStop, legIndex: Self.dLine))?.reason == .departed)
    }

    @Test("A ride that ends before the rider reaches its stop is still ahead of them")
    func rideEndsWithoutTheRider() throws {
        let late = try itinerary(bus33Late: 900)
        let progress = TripProgress(itinerary: late, now: late.legs[Self.dLine].endTime.addingTimeInterval(10))
        #expect(progress.phase == .riding(legIndex: Self.bus33))
        #expect(try state(of: "board-3", in: progress) == .upcoming)
        #expect(try state(of: "getoff-3", in: progress) == .upcoming)
    }

    @Test("Downstream walks and progress segments stay upcoming while an earlier ride runs late")
    func downstreamWalkAndSegmentsStayUpcomingWhenEarlierRideRunsLate() throws {
        let late = try itinerary(bus33Late: 1560)
        let finalWalk = try #require(late.legs.last)
        let progress = TripProgress(itinerary: late, now: finalWalk.endTime.addingTimeInterval(10))
        #expect(progress.phase == .riding(legIndex: Self.bus33))
        #expect(try state(of: "walk-4", in: progress) == .upcoming)
        #expect(progress.segments[Self.dLine].fillFraction == 0)
        #expect(progress.segments[4].fillFraction == 0)
    }

    @Test("On time, no card draws them")
    func onTimeRailHasNone() throws {
        let planned = try plannedItinerary()
        let onBus = TripProgress(itinerary: planned, now: planned.legs[Self.bus33].startTime.addingTimeInterval(120))
        #expect(section(in: BoardRowContent(progress: onBus, legIndex: Self.dLine, state: .upcoming, isFocused: false)) == nil)
        #expect(section(in: RideRowContent(progress: onBus, legIndex: Self.bus33)) == nil)
    }

    @Test("The list reads each later ride's route, time and prediction, under the heading for its reason")
    func listReadsTheRides() async throws {
        let ride = try plannedItinerary().legs[Self.dLine]
        let departures = try await laterDepartures(file: "graphql_later_departures_live.json")

        let missed = try LaterDeparturesList(leg: ride, reason: .departed, departures: departures).inspect()
        let texts = missed.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        #expect(texts.first == OTPLoc("rail.missed_it_later_departures", comment: ""))
        #expect(missed.findAll(LaterDepartureRow.self).count == 3)
        for departure in departures {
            #expect(texts.contains(Formatters.formatDateToTime(departure.startTime)))
        }
        #expect(texts.contains(RealTimeStatus.late(minutes: 2).localizedDescription))
        #expect(texts.contains(RealTimeStatus.onTime.localizedDescription))

        let waiting = try LaterDeparturesList(leg: ride, reason: .waiting, departures: departures).inspect()
        let waitingTitle = try waiting.findAll(ViewType.Text.self).first?.string()
        #expect(waitingTitle == OTPLoc("rail.later_departures", comment: ""))
    }

    @Test("A missed connection is warned of before any later ride is known, and nothing else draws until one is")
    func warningComesFirst() throws {
        let ride = try plannedItinerary().legs[Self.dLine]
        let warning = OTPLoc("rail.missed_connection_fmt", comment: "", RailText.routeName(ride))

        let missed = try LaterDeparturesList(leg: ride, reason: .missedConnection, departures: []).inspect()
        let missedTexts = missed.findAll(ViewType.Text.self).compactMap { try? $0.string() }
        #expect(missedTexts == [warning])

        let waiting = try LaterDeparturesList(leg: ride, reason: .waiting, departures: []).inspect()
        #expect(waiting.findAll(ViewType.Text.self).isEmpty)
    }

    // MARK: - Keeping Them Fresh

    @Test("Shows the rides that haven't left, and fetches again every 30 seconds")
    func keepsFresh() async throws {
        let departures = try await laterDepartures()
        let service = ScriptedLaterDeparturesService(answers: [.success(departures), .success(departures)])
        var waits: [Duration] = []
        var environment = LiveTripTimesEnvironment.fixed(now: .now)
        environment.sleep = { duration in
            waits.append(duration)
            if waits.count == 2 { throw CancellationError() }
        }
        let laterDepartures = LaterDepartures(service: service, environment: environment)
        #expect(laterDepartures.departures(after: "the-33", now: .now) == nil)

        await laterDepartures.keepFresh(after: "the-33")

        #expect(service.requestedIDs == ["the-33", "the-33"])
        #expect(waits == [.seconds(30), .seconds(30)])
        let first = try #require(departures.first)
        let shown = try #require(laterDepartures.departures(after: "the-33", now: first.startTime))
        #expect(shown.map(\.route) == ["33", "24"])
    }

    @Test("A failed fetch keeps the last rides and waits longer, until a fetch works again")
    func failureKeepsLastAnswer() async throws {
        let departures = try await laterDepartures()
        let service = ScriptedLaterDeparturesService(answers: [
            .success(departures), .failure(URLError(.timedOut)), .success(Array(departures.prefix(1)))
        ])
        var store: LaterDepartures?
        var waits: [Duration] = []
        var shownCounts: [Int?] = []
        var environment = LiveTripTimesEnvironment.fixed(now: .now)
        environment.sleep = { duration in
            waits.append(duration)
            shownCounts.append(store?.departures(after: "the-33", now: .distantPast)?.count)
            if waits.count == 3 { throw CancellationError() }
        }
        let laterDepartures = LaterDepartures(service: service, environment: environment)
        store = laterDepartures

        await laterDepartures.keepFresh(after: "the-33")

        #expect(waits == [.seconds(30), .seconds(60), .seconds(30)])
        #expect(shownCounts == [3, 3, 1])
    }

    @Test("An answer that comes after the rail stopped showing the ride is dropped", .timeLimit(.minutes(5)))
    func cancelledAnswerIsDropped() async throws {
        let service = ScriptedLaterDeparturesService(answers: [.success(try await laterDepartures())])
        service.holdsAnswers = true
        var environment = LiveTripTimesEnvironment.fixed(now: .now)
        environment.sleep = { _ in try await Task.sleep(for: .seconds(3600)) }
        let laterDepartures = LaterDepartures(service: service, environment: environment)

        let showing = Task { await laterDepartures.keepFresh(after: "the-33") }
        await service.waitForRequest()
        showing.cancel()
        service.releaseAnswers()
        await showing.value

        #expect(laterDepartures.departures(after: "the-33", now: .distantPast) == nil)
    }

    // MARK: - The Planner

    @Test("A GraphQL planner offers later departures, and a REST one doesn't")
    func plannerOffersThemOnlyWithAServerThatHasThem() {
        let graphQL = makeViewModel(apiService: LaterDeparturesAPIService())
        let rest = makeViewModel(apiService: PlanOnlyAPIService())
        #expect(graphQL.laterDepartures != nil)
        #expect(rest.laterDepartures == nil)
    }

    @Test("Ending a trip forgets its rides' later departures")
    func resetForgetsThem() async throws {
        let planner = makeViewModel(apiService: LaterDeparturesAPIService())
        let laterDepartures = try #require(planner.laterDepartures)
        await laterDepartures.keepFresh(after: "the-33")
        #expect(laterDepartures.departures(after: "the-33", now: .now) != nil)

        planner.resetTripPlanner()

        #expect(laterDepartures.departures(after: "the-33", now: .now) == nil)
    }

    private func makeViewModel(apiService: APIService) -> TripPlannerViewModel {
        TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(enabledModes: [.transit, .walk]),
            apiService: apiService,
            mapCoordinator: MapCoordinator(mapProvider: MockMapProvider()),
            notificationCenter: NotificationCenter(),
            currentLocationProvider: { nil },
            liveTimesEnvironment: .fixed(now: .now)
        )
    }
}

// MARK: - Test Doubles

/// Answers each request with the next queued payload (or repeats the last), and keeps each request's body.
private final class AnsweringDataLoader: NSObject, URLDataLoader {
    private var answers: [Data]
    private(set) var bodies: [Data] = []

    convenience init(answer: Data) {
        self.init(answers: [answer])
    }

    init(answers: [Data]) {
        self.answers = answers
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
        let payload = answers.count > 1 ? answers.removeFirst() : answers[0]
        return (payload, response)
    }
}

/// Answers in order, and keeps the ids asked about. With `holdsAnswers`, each answer
/// waits for `releaseAnswers()`.
@MainActor
private final class ScriptedLaterDeparturesService: LaterDeparturesService {
    private var answers: [Result<[Leg], Error>]
    private(set) var requestedIDs: [String] = []
    var holdsAnswers = false

    private var requestWaiter: CheckedContinuation<Void, Never>?
    private var heldAnswers: [CheckedContinuation<Void, Never>] = []

    init(answers: [Result<[Leg], Error>]) {
        self.answers = answers
    }

    func fetchLaterDepartures(after legID: String, count: Int) async throws -> [Leg] {
        requestedIDs.append(legID)
        requestWaiter?.resume()
        requestWaiter = nil
        if holdsAnswers {
            await withCheckedContinuation { heldAnswers.append($0) }
        }
        guard !answers.isEmpty else { return [] }
        return try answers.removeFirst().get()
    }

    /// Returns once a request has come in.
    func waitForRequest() async {
        guard requestedIDs.isEmpty else { return }
        await withCheckedContinuation { requestWaiter = $0 }
    }

    func releaseAnswers() {
        let held = heldAnswers
        heldAnswers = []
        held.forEach { $0.resume() }
    }
}

/// A planning service that can also find later departures, as `GraphQLAPIService` can.
@MainActor
private final class LaterDeparturesAPIService: APIService, LaterDeparturesService {
    func fetchPlan(_ request: TripPlanRequest) async throws -> OTPResponse {
        throw OTPKitError.invalidResponse()
    }

    func fetchLaterDepartures(after legID: String, count: Int) async throws -> [Leg] {
        []
    }
}

/// A planning service that can't, as `RestAPIService` can't.
@MainActor
private final class PlanOnlyAPIService: APIService {
    func fetchPlan(_ request: TripPlanRequest) async throws -> OTPResponse {
        throw OTPKitError.invalidResponse()
    }
}
