//
//  LiveVehicleTests.swift
//  OTPKitTests
//

import CoreLocation
import Foundation
import SwiftUI
import Testing
import UIKit
import ViewInspector
@testable import OTPKit

@Suite("Live vehicles")
@MainActor
struct LiveVehicleTests {

    // MARK: - Fixtures

    private static func seconds(_ seconds: Double) -> Date {
        Date(timeIntervalSince1970: seconds)
    }

    /// `graphql_leg_vehicles.json`, fetched from Puget Sound's OTP on 2026-12-22 at
    /// about 17:40 PST for two rides: the 28 (trip kcm:693954151, boarding at
    /// kcm:6237) with vehicle 8076 heading to kcm:619, eight stops before the boarding
    /// stop, and a later D Line (trip kcm:803816831) whose pattern has five vehicles,
    /// none of them on it yet.
    private static let reported = seconds(1_797_989_950)

    private func fetchedVehicleTimes() async throws -> [String: LegTimes] {
        let loader = MockDataLoader(testName: "LiveVehicleTests")
        loader.mock(data: Fixtures.loadData(file: "graphql_leg_vehicles.json")) { _ in true }
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)
        return try await service.fetchLegTimes(ids: ["ride", "later"])
    }

    /// The planned 33 and D Line trip, with its rides' leg ids. The walk to the 33
    /// starts at 1797971071, and the 33 at 1797971386.
    private func plannedItinerary() throws -> Itinerary {
        let data = Fixtures.loadData(file: "graphql_plan_leg_ids.json")
        let envelope = try JSONDecoder.otpDecoder().decode(GraphQLEnvelope<GraphQLPlanData>.self, from: data)
        return try #require(envelope.data?.plan?.toPlan().itineraries.first)
    }

    /// Before the trip, and within an hour of its first ride.
    private static let beforeTrip = seconds(1_797_970_000)

    /// Halfway along the walk to the 33.
    private static let duringFirstWalk = seconds(1_797_971_200)

    private static func vehicle(
        stopsAway: Int?,
        isStopped: Bool = false,
        lastUpdated: Date? = beforeTrip.addingTimeInterval(-60),
        latitude: Double = 47.6185
    ) -> LegVehicle {
        LegVehicle(
            vehicleID: "kcm:8076",
            label: "8076",
            latitude: latitude,
            longitude: -122.3518,
            lastUpdated: lastUpdated,
            stopsAway: stopsAway,
            isStopped: isStopped
        )
    }

    /// The 33's planned times, with `vehicle`, as a fetch would answer them.
    private static func times(of leg: Leg, vehicle: LegVehicle?) -> LegTimes {
        LegTimes(
            startTime: leg.startTime,
            endTime: leg.endTime,
            realTime: leg.realTime,
            departureDelay: leg.departureDelay,
            arrivalDelay: leg.arrivalDelay,
            intermediateStops: leg.intermediateStops,
            vehicle: vehicle
        )
    }

    // MARK: - Decoding

    @Test("The vehicle on the rider's trip decodes with its position, report time and stops away")
    func riderVehicleDecodes() async throws {
        let times = try await fetchedVehicleTimes()

        let vehicle = try #require(times["ride"]?.vehicle)
        #expect(vehicle == LegVehicle(
            vehicleID: "kcm:8076",
            label: "8076",
            latitude: 47.5985184,
            longitude: -122.3290024,
            lastUpdated: Self.reported,
            stopsAway: 8,
            isStopped: false
        ))
    }

    @Test("Vehicles on the pattern's other trips are not the rider's")
    func otherTripsVehiclesAreLeftOut() async throws {
        let times = try await fetchedVehicleTimes()

        let later = try #require(times["later"])
        #expect(later.realTime == true)
        #expect(later.vehicle == nil)
    }

    @Test("An answer without trips, as from before vehicles were asked for, has no vehicles")
    func answerWithoutTripsHasNoVehicles() async throws {
        let loader = MockDataLoader(testName: "LiveVehicleTests")
        loader.mock(data: Fixtures.loadData(file: "graphql_leg_times.json")) { _ in true }
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)

        let times = try await service.fetchLegTimes(ids: ["first", "second"])

        #expect(times.count == 2)
        #expect(times.values.allSatisfy { $0.vehicle == nil })
    }

    @Test("Of two positions on the rider's trip, the latest report wins, and standing at a stop is read")
    func latestPositionWins() throws {
        let json = """
        {"startTime": 1797990781000, "endTime": 1797991627000, "realTime": true,
         "from": {"stop": {"gtfsId": "kcm:6237"}},
         "trip": {"gtfsId": "kcm:1", "pattern": {
           "stops": [{"gtfsId": "kcm:619"}, {"gtfsId": "kcm:6237"}],
           "vehiclePositions": [
             {"vehicleId": "kcm:old", "label": "old", "lat": 47.6, "lon": -122.3, "lastUpdated": 1797989000,
              "stopRelationship": {"status": "IN_TRANSIT_TO", "stop": {"gtfsId": "kcm:619"}}, "trip": {"gtfsId": "kcm:1"}},
             {"vehicleId": "kcm:new", "label": "new", "lat": 47.61, "lon": -122.31, "lastUpdated": 1797989900,
              "stopRelationship": {"status": "STOPPED_AT", "stop": {"gtfsId": "kcm:6237"}}, "trip": {"gtfsId": "kcm:1"}},
             {"vehicleId": "kcm:nowhere", "label": "nowhere", "lastUpdated": 1797989990, "trip": {"gtfsId": "kcm:1"}}
           ]}}}
        """
        let leg = try JSONDecoder.otpDecoder().decode(GraphQLLegTimes.self, from: Data(json.utf8))

        let vehicle = try #require(leg.vehicle)
        #expect(vehicle.vehicleID == "kcm:new")
        #expect(vehicle.stopsAway == 0)
        #expect(vehicle.isStopped)
    }

    @Test("A position the server didn't place near a stop has no count")
    func positionWithoutStop() throws {
        let json = """
        {"startTime": 1797990781000, "endTime": 1797991627000,
         "from": {"stop": {"gtfsId": "kcm:6237"}},
         "trip": {"gtfsId": "kcm:1", "pattern": {"stops": [{"gtfsId": "kcm:6237"}], "vehiclePositions": [
           {"vehicleId": "kcm:8076", "lat": 47.6, "lon": -122.3, "lastUpdated": 1797989950, "trip": {"gtfsId": "kcm:1"}}
         ]}}}
        """
        let leg = try JSONDecoder.otpDecoder().decode(GraphQLLegTimes.self, from: Data(json.utf8))

        let vehicle = try #require(leg.vehicle)
        #expect(vehicle.stopsAway == nil)
        #expect(!vehicle.isStopped)
    }

    // MARK: - Stops Away

    @Test("Stops away counts from the vehicle's stop to the boarding stop")
    func stopsAwayCounts() {
        let stops = ["a", "b", "c", "d"]
        #expect(LegVehicle.stopsAway(from: "b", to: "d", along: stops) == 2)
        #expect(LegVehicle.stopsAway(from: "d", to: "d", along: stops) == 0)
    }

    @Test("A boarding stop behind the vehicle, or a stop not on the trip, has no count")
    func stopsAwayUnknown() {
        let stops = ["a", "b", "c", "d"]
        #expect(LegVehicle.stopsAway(from: "c", to: "a", along: stops) == nil)
        #expect(LegVehicle.stopsAway(from: "x", to: "d", along: stops) == nil)
        #expect(LegVehicle.stopsAway(from: "a", to: "x", along: stops) == nil)
    }

    @Test("On a loop, the count is to the nearest boarding stop ahead of the vehicle")
    func stopsAwayOnLoop() {
        let loop = ["a", "b", "c", "a", "b", "c"]
        #expect(LegVehicle.stopsAway(from: "c", to: "b", along: loop) == 2)
        #expect(LegVehicle.stopsAway(from: "a", to: "c", along: loop) == 2)
        #expect(LegVehicle.stopsAway(from: "b", to: "b", along: loop) == 0)
        // The vehicle's stop comes round again just before the boarding stop.
        #expect(LegVehicle.stopsAway(from: "x", to: "z", along: ["x", "p", "q", "x", "z"]) == 1)
    }

    @Test("A loop's second visit to the boarding stop isn't the rider's when they ride from the first")
    func stopsAwayFromTheRidersVisit() {
        let loop = ["a", "b", "c", "a", "d"]
        #expect(LegVehicle.stopsAway(from: "c", to: "a", then: ["b"], along: loop) == nil)
        #expect(LegVehicle.stopsAway(from: "c", to: "a", then: ["d"], along: loop) == 1)
        #expect(LegVehicle.stopsAway(from: "b", to: "a", then: ["d"], along: loop) == 2)
        // The ride's stops aren't on the pattern: the nearest visit ahead, as before.
        #expect(LegVehicle.stopsAway(from: "c", to: "a", then: ["x"], along: loop) == 1)
    }

    @Test("The answer's own stops along the ride say which visit the rider boards at")
    func loopVehiclePastTheRiderDecodes() throws {
        let json = """
        {"startTime": 1797990781000, "endTime": 1797991627000,
         "from": {"stop": {"gtfsId": "a"}},
         "intermediatePlaces": [{"name": "B", "lat": 47.6, "lon": -122.3, "stop": {"gtfsId": "b"}}],
         "trip": {"gtfsId": "t", "pattern": {
           "stops": [{"gtfsId": "a"}, {"gtfsId": "b"}, {"gtfsId": "c"}, {"gtfsId": "a"}, {"gtfsId": "d"}],
           "vehiclePositions": [{"vehicleId": "v", "lat": 47.6, "lon": -122.3, "lastUpdated": 1797989950,
             "stopRelationship": {"status": "IN_TRANSIT_TO", "stop": {"gtfsId": "c"}}, "trip": {"gtfsId": "t"}}]}}}
        """
        let leg = try JSONDecoder.otpDecoder().decode(GraphQLLegTimes.self, from: Data(json.utf8))

        let vehicle = try #require(leg.vehicle)
        #expect(vehicle.stopsAway == nil)
    }

    @Test("A ride with no stops on the way boards at the visit its last stop follows")
    func nonstopRideFromASecondVisit() throws {
        // Heading to c, one stop before the second a. The first a is behind it.
        #expect(try Self.loopVehicle(headingTo: "c", from: "a", to: "d", minutesBeforeBoarding: 6)?.stopsAway == 1)
        // The same vehicle, for a rider who boarded at the first a and got off at b.
        #expect(try Self.loopVehicle(headingTo: "c", from: "a", to: "b", minutesBeforeBoarding: -14)?.stopsAway == nil)
    }

    @Test("A vehicle heading to a stop its loop visits twice is on the visit closest in time")
    func vehicleOnOneOfTwoVisits() throws {
        // The trip leaves the first a at 0:00, b at 0:05, c at 0:15 and the second a at 0:20.
        // The rider boards at the second a, and the vehicle is at the first or the second.
        #expect(try Self.loopVehicle(headingTo: "a", from: "a", to: "d", minutesBeforeBoarding: 21)?.stopsAway == 3)
        #expect(try Self.loopVehicle(headingTo: "a", from: "a", to: "d", minutesBeforeBoarding: 2)?.stopsAway == 0)
        // The vehicle leaves the first a two minutes late.
        #expect(try Self.loopVehicle(headingTo: "a", from: "a", to: "d", minutesBeforeBoarding: 18)?.stopsAway == 3)
        // The rider boards at the first a: it is ahead of the vehicle, then behind it.
        #expect(try Self.loopVehicle(headingTo: "a", from: "a", to: "b", minutesBeforeBoarding: 1)?.stopsAway == 0)
        #expect(try Self.loopVehicle(headingTo: "a", from: "a", to: "b", minutesBeforeBoarding: -18)?.stopsAway == nil)
    }

    /// Three minutes in, the vehicle has left c for the second a, 17 minutes away. The
    /// first a's departure is closer in time, but the vehicle is well past it.
    @Test("A vehicle on a long stretch back to a stop is on the visit it is heading to")
    func vehicleOnTheLongWayBack() throws {
        let departures = [0, 60, 120, 1200, 1500]
        #expect(try Self.loopVehicle(headingTo: "a", from: "a", to: "d", minutesBeforeBoarding: 17, departures: departures)?.stopsAway == 0)
        #expect(try Self.loopVehicle(headingTo: "a", from: "a", to: "b", minutesBeforeBoarding: -3, departures: departures)?.stopsAway == nil)
        // Before the trip starts, it is heading to the first a.
        #expect(try Self.loopVehicle(headingTo: "a", from: "a", to: "d", minutesBeforeBoarding: 21, departures: departures)?.stopsAway == 3)
    }

    @Test("Without a schedule for every stop, a vehicle on a loop takes the nearest visit")
    func vehicleOnALoopWithoutASchedule() throws {
        #expect(try Self.loopVehicle(headingTo: "a", from: "a", to: "d", minutesBeforeBoarding: 21, departures: nil)?.stopsAway == 0)
        #expect(try Self.loopVehicle(headingTo: "a", from: "a", to: "d", minutesBeforeBoarding: 21, departures: [0, 300])?.stopsAway == 0)
    }

    /// The vehicle in an answer for a nonstop ride on a trip that calls at a, b, c, a
    /// again, and d. `minutesBeforeBoarding` is how long before the ride leaves the
    /// vehicle reported.
    private static func loopVehicle(
        headingTo vehicleStop: String,
        from boardingStop: String,
        to lastStop: String,
        minutesBeforeBoarding: Int,
        departures: [Int]? = [0, 300, 900, 1200, 1500]
    ) throws -> LegVehicle? {
        let start = 1_797_990_781
        let stoptimes = departures.map { times in
            "[" + times.map { "{\"scheduledDeparture\": \($0)}" }.joined(separator: ", ") + "]"
        } ?? "null"
        let json = """
        {"startTime": \(start)000, "endTime": \(start + 600)000, "intermediatePlaces": [],
         "from": {"stop": {"gtfsId": "\(boardingStop)"}}, "to": {"stop": {"gtfsId": "\(lastStop)"}},
         "trip": {"gtfsId": "t", "stoptimes": \(stoptimes), "pattern": {
           "stops": [{"gtfsId": "a"}, {"gtfsId": "b"}, {"gtfsId": "c"}, {"gtfsId": "a"}, {"gtfsId": "d"}],
           "vehiclePositions": [{"vehicleId": "v", "lat": 47.6, "lon": -122.3,
             "lastUpdated": \(start - minutesBeforeBoarding * 60),
             "stopRelationship": {"status": "IN_TRANSIT_TO", "stop": {"gtfsId": "\(vehicleStop)"}}, "trip": {"gtfsId": "t"}}]}}}
        """
        return try JSONDecoder.otpDecoder().decode(GraphQLLegTimes.self, from: Data(json.utf8)).vehicle
    }

    // MARK: - Freshness

    @Test("A position stays current for five minutes after it was reported")
    func positionFreshness() {
        let vehicle = Self.vehicle(stopsAway: 3, lastUpdated: Self.reported)

        #expect(vehicle.isCurrent(at: Self.reported.addingTimeInterval(300)))
        #expect(!vehicle.isCurrent(at: Self.reported.addingTimeInterval(301)))
    }

    @Test("A position without a report time takes the time it arrived, and one with a time keeps it")
    func stampingPositions() {
        let unstamped = Self.vehicle(stopsAway: 3, lastUpdated: nil)
        #expect(!unstamped.isCurrent(at: Self.reported))
        #expect(unstamped.stamped(at: Self.reported).lastUpdated == Self.reported)

        let stamped = Self.vehicle(stopsAway: 3, lastUpdated: Self.reported)
        #expect(stamped.stamped(at: Self.beforeTrip).lastUpdated == Self.reported)
    }

    @Test("A ride's vehicle is its own, and only while its position is current")
    func progressVehicle() throws {
        let planned = try plannedItinerary()
        let rideID = try #require(planned.legs[1].id)
        let vehicle = Self.vehicle(stopsAway: 3)
        let progress = TripProgress(itinerary: planned, now: Self.beforeTrip, vehicles: [rideID: vehicle])

        #expect(progress.vehicle(onLegAt: 1) == vehicle)
        #expect(progress.vehicle(onLegAt: 0) == nil)
        #expect(progress.vehicle(onLegAt: 3) == nil)
        #expect(progress.vehicle(onLegAt: 9) == nil)

        let later = TripProgress(itinerary: planned, now: Self.beforeTrip.addingTimeInterval(300), vehicles: [rideID: vehicle])
        #expect(later.vehicle(onLegAt: 1) == nil)
        #expect(TripProgress(itinerary: planned, now: Self.beforeTrip).vehicle(onLegAt: 1) == nil)
    }

    // MARK: - Words

    @Test("The vehicle's place reads as stops away, its stop next, or at the rider's stop")
    func vehicleStatusText() {
        #expect(RailText.vehicleStatus(Self.vehicle(stopsAway: 8)) == "8 stops away")
        #expect(RailText.vehicleStatus(Self.vehicle(stopsAway: 1)) == "1 stop away")
        #expect(RailText.vehicleStatus(Self.vehicle(stopsAway: 0)) == "Your stop is next")
        #expect(RailText.vehicleStatus(Self.vehicle(stopsAway: 0, isStopped: true)) == "At your stop")
        #expect(RailText.vehicleStatus(Self.vehicle(stopsAway: nil)) == nil)
    }

    @Test("On the map, a vehicle past the rider's stop is labeled as a live location")
    func vehicleMapTitle() {
        #expect(RailText.vehicleMapTitle(Self.vehicle(stopsAway: 2)) == "2 stops away")
        #expect(RailText.vehicleMapTitle(Self.vehicle(stopsAway: nil)) == "Live location")
    }

    @Test("The vehicle's map symbol exists")
    func vehicleSymbolExists() {
        #expect(UIImage(systemName: OTPAnnotationType.transitVehicle.systemImageName) != nil)
    }

    // MARK: - Fetching

    @Test("A fetch reports the rides' vehicles once, and the same answer again reports nothing")
    func fetchReportsVehicles() async throws {
        let planned = try plannedItinerary()
        let ride = planned.legs[1]
        let rideID = try #require(ride.id)
        let vehicle = Self.vehicle(stopsAway: 4)
        let service = FixedLegTimesService(answer: [rideID: Self.times(of: ride, vehicle: vehicle)])
        var reports: [[String: LegVehicle]] = []
        let times = LiveTripTimes(
            itinerary: planned,
            service: service,
            environment: .stopped(at: Self.beforeTrip),
            onVehicles: { reports.append($0) },
            onUpdate: { _ in }
        )

        _ = await times.refresh()
        _ = await times.refresh()

        #expect(reports == [[rideID: vehicle]])
        #expect(times.vehicles == [rideID: vehicle])
    }

    @Test("A position the feed sent without a time is stamped with the fetch's time")
    func fetchStampsUntimedPositions() async throws {
        let planned = try plannedItinerary()
        let ride = planned.legs[1]
        let rideID = try #require(ride.id)
        let service = FixedLegTimesService(answer: [rideID: Self.times(of: ride, vehicle: Self.vehicle(stopsAway: 4, lastUpdated: nil))])
        let times = LiveTripTimes(itinerary: planned, service: service, environment: .stopped(at: Self.beforeTrip)) { _ in }

        _ = await times.refresh()

        #expect(times.vehicles[rideID]?.lastUpdated == Self.beforeTrip)
    }

    @Test("A stale position is never shown, and failed fetches keep a position only until it goes stale")
    func stalePositionsGo() async throws {
        let planned = try plannedItinerary()
        let ride = planned.legs[1]
        let rideID = try #require(ride.id)
        let clock = Clock(now: Self.beforeTrip)
        var environment = LiveTripTimesEnvironment.stopped(at: Self.beforeTrip)
        environment.now = { clock.now }
        let stale = Self.vehicle(stopsAway: 4, lastUpdated: Self.beforeTrip.addingTimeInterval(-301))
        let fresh = Self.vehicle(stopsAway: 3)
        let service = FixedLegTimesService(answer: [rideID: Self.times(of: ride, vehicle: stale)])
        var reports: [[String: LegVehicle]] = []
        let times = LiveTripTimes(
            itinerary: planned,
            service: service,
            environment: environment,
            onVehicles: { reports.append($0) },
            onUpdate: { _ in }
        )

        _ = await times.refresh()
        #expect(times.vehicles.isEmpty)
        #expect(reports.isEmpty)

        service.answer = [rideID: Self.times(of: ride, vehicle: fresh)]
        _ = await times.refresh()
        #expect(times.vehicles == [rideID: fresh])

        service.fails = true
        clock.now = Self.beforeTrip.addingTimeInterval(60)
        _ = await times.refresh()
        #expect(times.vehicles == [rideID: fresh])

        clock.now = Self.beforeTrip.addingTimeInterval(300)
        _ = await times.refresh()
        #expect(times.vehicles.isEmpty)
        #expect(reports == [[rideID: fresh], [:]])
    }

    @Test("Each position goes when it turns stale, without another fetch", .timeLimit(.minutes(5)))
    func stalePositionsGoWithoutAFetch() async throws {
        let planned = try plannedItinerary()
        let first = planned.legs[1]
        let second = planned.legs[3]
        let firstID = try #require(first.id)
        let secondID = try #require(second.id)
        let clock = Clock(now: Self.beforeTrip)
        var waits: [Duration] = []
        var environment = LiveTripTimesEnvironment.stopped(at: Self.beforeTrip)
        environment.now = { clock.now }
        environment.sleep = { duration in
            waits.append(duration)
            clock.now += TimeInterval(duration.components.seconds)
        }
        let older = Self.vehicle(stopsAway: 4)
        let newer = Self.vehicle(stopsAway: 9, lastUpdated: Self.beforeTrip)
        let service = FixedLegTimesService(answer: [
            firstID: Self.times(of: first, vehicle: older),
            secondID: Self.times(of: second, vehicle: newer)
        ])
        var reports: [[String: LegVehicle]] = []
        let times = LiveTripTimes(
            itinerary: planned,
            service: service,
            environment: environment,
            onVehicles: { reports.append($0) },
            onUpdate: { _ in }
        )

        _ = await times.refresh()
        while let removal = times.removalTask {
            await removal.value
        }

        // Reported a minute ago and just now: stale a second past five minutes.
        #expect(waits == [.seconds(241), .seconds(60)])
        #expect(reports == [[firstID: older, secondID: newer], [secondID: newer], [:]])
    }

    @Test("Stopping leaves nothing waiting to change the map")
    func stoppingDropsTheRemoval() async throws {
        let planned = try plannedItinerary()
        let ride = planned.legs[1]
        let rideID = try #require(ride.id)
        var environment = LiveTripTimesEnvironment.stopped(at: Self.beforeTrip)
        environment.sleep = { _ in try await Task.sleep(for: .seconds(3600)) }
        let service = FixedLegTimesService(answer: [rideID: Self.times(of: ride, vehicle: Self.vehicle(stopsAway: 4))])
        let times = LiveTripTimes(itinerary: planned, service: service, environment: environment) { _ in }

        _ = await times.refresh()
        let removal = try #require(times.removalTask)
        times.stop()

        #expect(removal.isCancelled)
        #expect(times.removalTask == nil)
    }

    @Test("Once every ride is over, the vehicles go")
    func vehiclesGoAfterTheLastRide() async throws {
        let planned = try plannedItinerary()
        let ride = planned.legs[1]
        let rideID = try #require(ride.id)
        let clock = Clock(now: Self.beforeTrip)
        var environment = LiveTripTimesEnvironment.stopped(at: Self.beforeTrip)
        environment.now = { clock.now }
        let service = FixedLegTimesService(answer: [rideID: Self.times(of: ride, vehicle: Self.vehicle(stopsAway: 4))])
        var reports: [[String: LegVehicle]] = []
        let times = LiveTripTimes(
            itinerary: planned,
            service: service,
            environment: environment,
            onVehicles: { reports.append($0) },
            onUpdate: { _ in }
        )

        _ = await times.refresh()
        clock.now = try #require(planned.legs.last).endTime.addingTimeInterval(LiveTripTimes.gracePeriod + 1)
        let next = await times.refresh()

        #expect(next == nil)
        #expect(times.vehicles.isEmpty)
        #expect(reports.last == [:])
    }

    // MARK: - The Planner and the Map

    @Test("A started trip's vehicles reach its directions and the map, and ending the trip takes them off", .timeLimit(.minutes(5)))
    func plannerShowsVehicles() async throws {
        let planned = try plannedItinerary()
        let ride = planned.legs[1]
        let rideID = try #require(ride.id)
        let vehicle = Self.vehicle(stopsAway: 4)
        let mapProvider = MockMapProvider()
        let mapCoordinator = MapCoordinator(mapProvider: mapProvider)
        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(enabledModes: [.transit, .walk]),
            apiService: VehicleTimesAPIService(answer: [rideID: Self.times(of: ride, vehicle: vehicle)]),
            mapCoordinator: mapCoordinator,
            notificationCenter: NotificationCenter(),
            currentLocationProvider: { nil },
            liveTimesEnvironment: .stopped(at: Self.beforeTrip)
        )
        viewModel.selectedOrigin = TestHelpers.location(title: "Seattle Center", lat: 47.6205, lon: -122.3493)
        viewModel.selectedDestination = TestHelpers.location(title: "Ballard", lat: 47.6687, lon: -122.3847)

        viewModel.handleTripStarted(planned)
        await viewModel.liveTimesTask?.value

        #expect(viewModel.liveVehicles == [rideID: vehicle])
        let drawn = try #require(mapProvider.addAnnotationCalls.last { $0.type == .transitVehicle })
        #expect(drawn.identifier == "vehicle_1")
        #expect(drawn.title == "4 stops away")
        #expect(drawn.routeName == "33")
        #expect(drawn.routeBackgroundColor == UIColor(hex: "FDB71A"))
        #expect(drawn.coordinate.latitude == vehicle.latitude)
        #expect(mapCoordinator.vehicleMarkers.map(\.identifier) == ["vehicle_1"])

        await viewModel.endTrip()

        #expect(viewModel.liveVehicles.isEmpty)
        #expect(mapCoordinator.vehicleMarkers.isEmpty)
    }

    @Test("A REST server's trips have no vehicles")
    func restTripsHaveNoVehicles() throws {
        let planned = try plannedItinerary()
        let mapProvider = MockMapProvider()
        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(enabledModes: [.transit, .walk]),
            apiService: TestFixtures.MockAPIService(),
            mapCoordinator: MapCoordinator(mapProvider: mapProvider),
            notificationCenter: NotificationCenter(),
            currentLocationProvider: { nil },
            liveTimesEnvironment: .stopped(at: Self.beforeTrip)
        )
        viewModel.selectedOrigin = TestHelpers.location(title: "Seattle Center", lat: 47.6205, lon: -122.3493)
        viewModel.selectedDestination = TestHelpers.location(title: "Ballard", lat: 47.6687, lon: -122.3847)

        viewModel.handleTripStarted(planned)

        #expect(viewModel.liveTimesTask == nil)
        #expect(viewModel.liveVehicles.isEmpty)
        #expect(!mapProvider.addAnnotationCalls.contains { $0.type == .transitVehicle })
    }

    @Test("A new set of vehicles replaces the last, and drawing the trip again keeps them")
    func mapKeepsVehiclesForTheSameTrip() throws {
        let planned = try plannedItinerary()
        let mapProvider = MockMapProvider()
        let coordinator = MapCoordinator(mapProvider: mapProvider)
        let first = Self.marker(latitude: 47.61)
        let moved = Self.marker(latitude: 47.62)

        coordinator.showItinerary(planned)
        coordinator.showVehicles([first])
        coordinator.showVehicles([moved])
        #expect(mapProvider.removeAnnotationCalls.last == "vehicle_1")
        #expect(coordinator.vehicleMarkers == [moved])

        mapProvider.addAnnotationCalls = []
        coordinator.showItinerary(planned)

        #expect(coordinator.vehicleMarkers == [moved])
        let redrawn = try #require(mapProvider.addAnnotationCalls.last)
        #expect(redrawn.type == .transitVehicle)
        #expect(redrawn.coordinate.latitude == 47.62)
    }

    @Test("Drawing another trip, or clearing the map, drops the vehicles")
    func mapDropsVehiclesForAnotherTrip() throws {
        let planned = try plannedItinerary()
        let mapProvider = MockMapProvider()
        let coordinator = MapCoordinator(mapProvider: mapProvider)

        coordinator.showItinerary(planned)
        coordinator.showVehicles([Self.marker(latitude: 47.61)])
        mapProvider.addAnnotationCalls = []
        coordinator.showItinerary(TestHelpers.itinerary())

        #expect(coordinator.vehicleMarkers.isEmpty)
        #expect(!mapProvider.addAnnotationCalls.contains { $0.type == .transitVehicle })

        coordinator.showItinerary(planned)
        coordinator.showVehicles([Self.marker(latitude: 47.61)])
        coordinator.clearRoute()
        #expect(coordinator.vehicleMarkers.isEmpty)
    }

    private static func marker(latitude: Double) -> VehicleMarker {
        VehicleMarker(
            identifier: "vehicle_1",
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: -122.35),
            title: "4 stops away",
            routeName: "33",
            routeBackgroundColor: nil,
            routeTextColor: nil
        )
    }

    // MARK: - The Rail

    /// The boarding row of the ride at `legIndex` (the 33 unless said), at `now`, with
    /// the vehicles `vehicles` makes from that ride's leg id.
    private func boardRow(
        legIndex: Int = 1,
        state: RailRow.State,
        now: Date,
        vehicles: (String) -> [String: LegVehicle]
    ) throws -> some View {
        let planned = try plannedItinerary()
        let rideID = try #require(planned.legs[legIndex].id)
        let progress = TripProgress(itinerary: planned, now: now, vehicles: vehicles(rideID))
        return BoardRowContent(progress: progress, legIndex: legIndex, state: state, isFocused: false)
    }

    @Test("While waiting at the stop, the card says how far away the vehicle is")
    func waitingCardShowsVehicle() throws {
        let view = try boardRow(state: .current, now: Self.beforeTrip) { [$0: Self.vehicle(stopsAway: 2)] }.inspect()

        #expect(throws: Never.self) { try view.find(text: "2 stops away") }
    }

    @Test("On the walk to the stop, the next boarding says how far away the vehicle is")
    func nextBoardingShowsVehicle() throws {
        let vehicle = Self.vehicle(stopsAway: 5, lastUpdated: Self.duringFirstWalk.addingTimeInterval(-30))
        let view = try boardRow(state: .upcoming, now: Self.duringFirstWalk) { [$0: vehicle] }.inspect()

        #expect(throws: Never.self) { try view.find(text: "5 stops away") }
    }

    @Test("On the walk to the first stop, a later boarding says nothing of its vehicle")
    func laterBoardingStaysQuiet() throws {
        let vehicle = Self.vehicle(stopsAway: 5, lastUpdated: Self.duringFirstWalk.addingTimeInterval(-30))
        let view = try boardRow(legIndex: 3, state: .upcoming, now: Self.duringFirstWalk) { [$0: vehicle] }.inspect()

        #expect(throws: (any Error).self) { try view.find(text: "5 stops away") }
    }

    @Test("A stale position, or another ride's vehicle, says nothing")
    func staleOrOtherVehicleSaysNothing() throws {
        let stale = try boardRow(state: .current, now: Self.beforeTrip) {
            [$0: Self.vehicle(stopsAway: 2, lastUpdated: Self.beforeTrip.addingTimeInterval(-301))]
        }.inspect()
        #expect(throws: (any Error).self) { try stale.find(text: "2 stops away") }

        let other = try boardRow(state: .current, now: Self.beforeTrip) { _ in ["another leg": Self.vehicle(stopsAway: 2)] }.inspect()
        #expect(throws: (any Error).self) { try other.find(text: "2 stops away") }
    }
}

// MARK: - Helpers

private extension LiveTripTimesEnvironment {
    /// A clock stopped at `now`, and waits that end the fetch loop.
    static func stopped(at now: Date) -> LiveTripTimesEnvironment {
        var environment = LiveTripTimesEnvironment()
        environment.now = { now }
        environment.sleep = { _ in throw CancellationError() }
        environment.lifecycleCenter = NotificationCenter()
        return environment
    }
}

/// A settable clock.
private final class Clock {
    var now: Date
    init(now: Date) { self.now = now }
}

/// Answers every leg fetch with `answer`, or fails while `fails` is set.
@MainActor
private final class FixedLegTimesService: LegTimesService {
    var answer: [String: LegTimes]
    var fails = false

    init(answer: [String: LegTimes]) {
        self.answer = answer
    }

    func fetchLegTimes(ids: [String]) async throws -> [String: LegTimes] {
        if fails {
            throw OTPKitError.invalidResponse()
        }
        return answer
    }
}

/// A planning service that can also fetch legs, as `GraphQLAPIService` can.
@MainActor
private final class VehicleTimesAPIService: APIService, LegTimesService {
    private let legs: FixedLegTimesService

    init(answer: [String: LegTimes]) {
        legs = FixedLegTimesService(answer: answer)
    }

    func fetchPlan(_ request: TripPlanRequest) async throws -> OTPResponse {
        throw OTPKitError.invalidResponse()
    }

    func fetchLegTimes(ids: [String]) async throws -> [String: LegTimes] {
        try await legs.fetchLegTimes(ids: ids)
    }
}
