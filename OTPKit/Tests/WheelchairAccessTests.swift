//
//  WheelchairAccessTests.swift
//  OTPKitTests
//
//  Tests for reading whether a rider in a wheelchair can use a trip's vehicles and
//  stops, and for how the results row and the details screen show it.
//

import Foundation
import SwiftUI
import Testing
import ViewInspector
@testable import OTPKit

@Suite("Wheelchair access")
@MainActor
struct WheelchairAccessTests {

    // MARK: - Reading it from the server

    @Test("A GraphQL plan carries each ride's vehicle and stops, and asks for both fields")
    func graphQLPlanCarriesAccess() async throws {
        // Captured from Puget Sound's OTP 2 server: Community Transit reports its buses
        // but not its stops, so every ride is unknown overall.
        let loader = MockDataLoader(testName: "wheelchair")
        loader.mockResponse(data: Fixtures.loadData(file: "graphql_plan_wheelchair.json"))
        let service = GraphQLAPIService(baseURL: URL(string: "https://sound-transit-otp.ibi-transit.com/otp/")!, dataLoader: loader)

        let itineraries = try #require(try await service.fetchPlan(TestFixtures.makeTripPlanRequest()).plan?.itineraries)

        let walk = itineraries[0].legs[0]
        let bus = itineraries[0].legs[1]
        #expect(bus.mode == "BUS")
        #expect(bus.tripWheelchairAccessible == .accessible)
        #expect(bus.from.wheelchairBoarding == .unknown)
        #expect(bus.to.wheelchairBoarding == .unknown)
        #expect(bus.wheelchairAccess == .unknown)
        #expect(walk.tripWheelchairAccessible == nil)
        #expect(walk.wheelchairAccess == nil)
        #expect(itineraries.map(\.wheelchairAccess) == [.unknown, .unknown])

        let body = try #require(loader.lastRequest?.httpBody)
        let query = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])["query"] as? String
        #expect(query?.contains("trip { wheelchairAccessible }") == true)
        #expect(query?.components(separatedBy: "stop { gtfsId code wheelchairBoarding geometries { geoJson } }").count == 3)
    }

    @Test("A REST plan reports nothing, so its trips read as they always have")
    func restPlanReportsNothing() async throws {
        let loader = MockDataLoader(testName: "wheelchair-rest")
        loader.mockResponse(data: Fixtures.loadData(file: "otp_response_success.json"))
        let service = RestAPIService(baseURL: URL(string: "https://otp.prod.sound.obaweb.org/otp/routers/default/")!, dataLoader: loader)

        let itineraries = try #require(try await service.fetchPlan(TestFixtures.makeTripPlanRequest()).plan?.itineraries)
        let legs = itineraries.flatMap(\.legs)

        #expect(legs.contains { $0.isTransitRide })
        #expect(legs.allSatisfy { $0.tripWheelchairAccessible == nil && $0.from.wheelchairBoarding == nil && $0.to.wheelchairBoarding == nil })
        #expect(itineraries.allSatisfy { $0.wheelchairAccess == nil })
    }

    @Test("Every value decodes, and one OTPKit doesn't know is unknown rather than an error", arguments: [
        ("\"POSSIBLE\"", WheelchairAccess?.some(.accessible)),
        ("\"NOT_POSSIBLE\"", .some(.notAccessible)),
        ("\"NO_INFORMATION\"", .some(.unknown)),
        ("\"SOMETIMES\"", .some(.unknown)),
        ("2", .some(.unknown)),
        ("null", nil)
    ])
    func decodesEveryValue(json: String, expected: WheelchairAccess?) throws {
        let data = Data("{\"gtfsId\": \"1:1\", \"wheelchairBoarding\": \(json)}".utf8)
        #expect(try JSONDecoder().decode(GraphQLStop.self, from: data).wheelchairBoarding == expected)
    }

    @Test("A ride's access survives being encoded and decoded")
    func rideRoundTrips() throws {
        let leg = Self.leg(trip: .notAccessible, from: .unknown, to: .accessible)

        let decoded = try JSONDecoder().decode(Leg.self, from: JSONEncoder().encode(leg))

        #expect(decoded.tripWheelchairAccessible == .notAccessible)
        #expect(decoded.from.wheelchairBoarding == .unknown)
        #expect(decoded.to.wheelchairBoarding == .accessible)
    }

    // MARK: - Combining parts

    @Test("The least accessible part wins, and a part left out never reads as accessible", arguments: [
        ([WheelchairAccess?](), WheelchairAccess?.none),
        ([nil, nil], nil),
        ([.accessible, .accessible], .accessible),
        ([.accessible, nil], .unknown),
        ([.accessible, .unknown], .unknown),
        ([.unknown, .notAccessible, nil], .notAccessible)
    ])
    func leastAccessiblePart(parts: [WheelchairAccess?], expected: WheelchairAccess?) {
        #expect(WheelchairAccess.least(of: parts) == expected)
    }

    @Test("A trip is as accessible as its least accessible ride; walks don't count")
    func itineraryAccess() {
        let walkPastStops = Self.leg(mode: "WALK", from: .accessible, to: .notAccessible)
        let accessibleRide = Self.leg(trip: .accessible, from: .accessible, to: .accessible)
        let unreportedRide = Self.leg()
        let inaccessibleStop = Self.leg(trip: .accessible, from: .accessible, to: .notAccessible)

        #expect(walkPastStops.wheelchairAccess == nil)
        #expect(Self.itinerary(walkPastStops).wheelchairAccess == nil)
        #expect(Self.itinerary(walkPastStops, accessibleRide).wheelchairAccess == .accessible)
        #expect(Self.itinerary(accessibleRide, unreportedRide).wheelchairAccess == .unknown)
        #expect(Self.itinerary(unreportedRide).wheelchairAccess == nil)
        #expect(Self.itinerary(accessibleRide, inaccessibleStop).wheelchairAccess == .notAccessible)
    }

    // MARK: - Flex rides

    @Test("A flex ride's end in an area is left out of its access and gets no stop mark")
    func flexAreaEnd() async throws {
        let itinerary = try await Self.flexItinerary()
        let ride = itinerary.legs[1]

        // OTP sends the area like a stop: a TRANSIT place whose stop reports no access.
        #expect(ride.to.name == "Destination (part of Flex Zone 2)")
        #expect(ride.to.vertexType == "TRANSIT")
        #expect(ride.to.stopId == "1:zone_2")
        #expect(ride.to.wheelchairBoarding == .unknown)
        #expect(ride.to.isFlexArea == true)
        #expect(!ride.to.isStop)

        #expect(ride.wheelchairAccess == .accessible)
        #expect(itinerary.wheelchairAccess == .accessible)
        let marks = WheelchairAccessMark.Ride(ride, wheelchairRouting: true)
        #expect(marks.vehicle == .symbol("Vehicle: wheelchair accessible"))
        #expect(marks.boardingStop == .symbol("Stop: wheelchair accessible"))
        #expect(marks.alightingStop == nil)
    }

    @Test("A flex ride's fixed stop still counts")
    func flexFixedStop() async throws {
        let ride = try await Self.flexItinerary(boardingAccess: "NOT_POSSIBLE").legs[1]

        #expect(ride.from.name == "Transfer Point for Route 30")
        #expect(ride.from.isFlexArea == false)
        #expect(ride.from.isStop)
        #expect(ride.wheelchairAccess == .notAccessible)
        #expect(WheelchairAccessMark.Ride(ride, wheelchairRouting: true).boardingStop == .line("Stop: not wheelchair accessible"))
    }

    @Test("A stop counts as a place with access to report, and a flex area doesn't")
    func placeIsStop() {
        #expect(Place(name: "Everett Station", lon: 0, lat: 0, vertexType: "TRANSIT", stopId: "29_2836", isFlexArea: false).isStop)
        #expect(Place(name: "Everett Station", lon: 0, lat: 0, vertexType: "TRANSIT", stopId: "29_2836").isStop)
        #expect(!Self.flexArea.isStop)
        #expect(!Place(name: "Origin", lon: 0, lat: 0, vertexType: "NORMAL").isStop)
    }

    @Test("A ride between two flex areas reads by its vehicle alone, and as nothing when that's unreported")
    func rideBetweenFlexAreas() {
        #expect(Self.leg(trip: .notAccessible, fromArea: true, toArea: true).wheelchairAccess == .notAccessible)
        #expect(Self.leg(fromArea: true, toArea: true).wheelchairAccess == nil)
        let marks = WheelchairAccessMark.Ride(Self.leg(trip: .accessible, fromArea: true, toArea: true), wheelchairRouting: true)
        #expect(marks.vehicle == .symbol("Vehicle: wheelchair accessible"))
        #expect(marks.boardingStop == nil)
        #expect(marks.alightingStop == nil)

        // A real stop the server says nothing about still reads as unknown.
        #expect(Self.leg(trip: .accessible, to: .accessible).wheelchairAccess == .unknown)
    }

    @Test("An interlined ride is only as accessible as both of its trips")
    func mergedRide() {
        let first = Self.leg(trip: .accessible, from: .accessible, to: .accessible)

        #expect(Leg.mergeLegs(leg1: first, leg2: Self.leg(trip: .notAccessible)).tripWheelchairAccessible == .notAccessible)
        #expect(Leg.mergeLegs(leg1: first, leg2: Self.leg()).tripWheelchairAccessible == .unknown)
        #expect(Leg.mergeLegs(leg1: first, leg2: first).tripWheelchairAccessible == .accessible)
    }

    // MARK: - What each screen shows

    @Test("Accessible gets the symbol, not accessible gets words, unknown gets words only with wheelchair routing on")
    func marks() {
        #expect(WheelchairAccessMark(.accessible, of: .vehicle, wheelchairRouting: false) == .symbol("Vehicle: wheelchair accessible"))
        #expect(WheelchairAccessMark(.accessible, of: .stop, wheelchairRouting: true) == .symbol("Stop: wheelchair accessible"))
        #expect(WheelchairAccessMark(.notAccessible, of: .vehicle, wheelchairRouting: false) == .line("Vehicle: not wheelchair accessible"))
        #expect(WheelchairAccessMark(.notAccessible, of: .stop, wheelchairRouting: false) == .line("Stop: not wheelchair accessible"))
        #expect(WheelchairAccessMark(.unknown, of: .vehicle, wheelchairRouting: false) == nil)
        #expect(WheelchairAccessMark(.unknown, of: .stop, wheelchairRouting: false) == nil)
        #expect(WheelchairAccessMark(.unknown, of: .vehicle, wheelchairRouting: true) == .line("Vehicle: wheelchair access unknown"))
        #expect(WheelchairAccessMark(.unknown, of: .stop, wheelchairRouting: true) == .line("Stop: wheelchair access unknown"))
        #expect(WheelchairAccessMark(nil, of: .stop, wheelchairRouting: true) == nil)
    }

    @Test("The results row says something only with wheelchair routing on, and never for an accessible trip")
    func tripLine() {
        for access in [WheelchairAccess?.none, .accessible, .notAccessible, .unknown] {
            #expect(WheelchairAccessMark.tripLine(for: access, wheelchairRouting: false) == nil)
        }
        #expect(WheelchairAccessMark.tripLine(for: .notAccessible, wheelchairRouting: true) == "Not wheelchair accessible")
        #expect(WheelchairAccessMark.tripLine(for: .unknown, wheelchairRouting: true) == "Wheelchair access unknown")
        #expect(WheelchairAccessMark.tripLine(for: .accessible, wheelchairRouting: true) == nil)
        #expect(WheelchairAccessMark.tripLine(for: nil, wheelchairRouting: true) == nil)
    }

    @Test("A ride's missing part reads as unknown next to reported ones, and as nothing on a REST ride")
    func rideMarks() {
        let partial = Self.leg(trip: .accessible)
        let routing = WheelchairAccessMark.Ride(partial, wheelchairRouting: true)
        #expect(routing.vehicle == .symbol("Vehicle: wheelchair accessible"))
        #expect(routing.boardingStop == .line("Stop: wheelchair access unknown"))
        #expect(routing.alightingStop == .line("Stop: wheelchair access unknown"))

        let noRouting = WheelchairAccessMark.Ride(partial, wheelchairRouting: false)
        #expect(noRouting.boardingStop == nil)
        #expect(noRouting.alightingStop == nil)

        let rest = WheelchairAccessMark.Ride(Self.leg(), wheelchairRouting: true)
        #expect(rest == WheelchairAccessMark.Ride(Self.leg(), wheelchairRouting: false))
        #expect([rest.vehicle, rest.boardingStop, rest.alightingStop] == [nil, nil, nil])
    }

    @Test("The details screen marks an accessible vehicle and both stops with the symbol alone")
    func detailsShowAccessibleSymbols() throws {
        let view = DirectionLegVehicleView(leg: Self.leg(trip: .accessible, from: .accessible, to: .accessible))

        #expect(try Self.symbols(in: view) == ["Vehicle: wheelchair accessible", "Stop: wheelchair accessible", "Stop: wheelchair accessible"])
        #expect(try Self.lines(in: view).isEmpty)
    }

    @Test("The details screen spells out a stop that isn't accessible, in its own section")
    func detailsSpellOutInaccessibleStop() throws {
        let view = DirectionLegVehicleView(leg: Self.leg(trip: .accessible, from: .accessible, to: .notAccessible))

        #expect(try Self.symbols(in: view) == ["Vehicle: wheelchair accessible", "Stop: wheelchair accessible"])
        #expect(try Self.lines(in: view) == ["Stop: not wheelchair accessible"])
    }

    @Test("The details screen shows nothing for a ride the server says nothing about")
    func detailsShowNothingForRest() throws {
        let view = DirectionLegVehicleView(leg: Self.leg())

        #expect(try Self.symbols(in: view).isEmpty)
        #expect(try Self.lines(in: view).isEmpty)
    }

    @Test("With wheelchair routing off the results row is unchanged, even for a trip that isn't accessible")
    func resultsRowUnchangedWithRoutingOff() throws {
        let itinerary = Self.itinerary(Self.leg(trip: .notAccessible, from: .accessible, to: .accessible))
        let row = ItineraryPreviewView(itinerary: itinerary) { _ in }

        #expect(try Self.lines(in: row).isEmpty)
    }

    // MARK: - Helpers

    private static func symbols<V: View>(in view: V) throws -> [String] {
        try view.inspect().findAll(WheelchairAccessSymbol.self).map { try $0.actualView().label }
    }

    private static func lines<V: View>(in view: V) throws -> [String] {
        try view.inspect().findAll(WheelchairAccessLine.self).map { try $0.actualView().text }
    }

    private static func leg(
        mode: String = "BUS",
        trip: WheelchairAccess? = nil,
        from: WheelchairAccess? = nil,
        to: WheelchairAccess? = nil,
        fromArea: Bool = false,
        toArea: Bool = false
    ) -> Leg {
        Leg(
            startTime: Date(timeIntervalSince1970: 1_766_400_000),
            endTime: Date(timeIntervalSince1970: 1_766_400_900),
            mode: mode,
            routeType: nil,
            routeColor: nil,
            routeTextColor: nil,
            route: mode == "WALK" ? nil : "Swift Blue",
            agencyName: "Community Transit",
            from: fromArea ? flexArea : Place(name: "Everett Station", lon: -122.19, lat: 47.97, vertexType: "TRANSIT", stopCode: "2836", wheelchairBoarding: from),
            to: toArea ? flexArea : Place(name: "Lynnwood City Center", lon: -122.29, lat: 47.81, vertexType: "TRANSIT", stopCode: "2764", wheelchairBoarding: to),
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 1000,
            transitLeg: mode != "WALK",
            duration: 900,
            realTime: false,
            streetNames: nil,
            pathway: nil,
            steps: nil,
            headsign: "Aurora Village",
            intermediateStops: nil,
            tripWheelchairAccessible: trip
        )
    }

    /// A flex area as OTP 2 sends one: a `TRANSIT` place whose stop is the area.
    private static let flexArea = Place(
        name: "Destination (part of Flex Zone 2)", lon: -84.62, lat: 33.87, vertexType: "TRANSIT",
        stopId: "1:zone_2", wheelchairBoarding: .unknown, isFlexArea: true
    )

    /// A flex ride from a fixed stop to an area, decoded through `GraphQLAPIService`. Captured
    /// from OTP 2.10 serving OTP's own CobbLinc flex test feed, with the stop and the ride's
    /// trips marked wheelchair accessible so the area is the only part without access to report.
    private static func flexItinerary(boardingAccess: String? = nil) async throws -> Itinerary {
        var json = try #require(String(data: Fixtures.loadData(file: "graphql_plan_flex.json"), encoding: .utf8))
        if let boardingAccess {
            let reported = #""gtfsId": "1:cujv", "code": null, "wheelchairBoarding": "POSSIBLE""#
            #expect(json.components(separatedBy: reported).count == 3)
            json = json.replacingOccurrences(of: reported, with: #""gtfsId": "1:cujv", "code": null, "wheelchairBoarding": "\#(boardingAccess)""#)
        }
        let loader = MockDataLoader(testName: "wheelchair-flex")
        loader.mockResponse(data: Data(json.utf8))
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)
        let itineraries = try #require(try await service.fetchPlan(TestFixtures.makeTripPlanRequest()).plan?.itineraries)
        let itinerary = try #require(itineraries.first)
        try #require(itinerary.legs.map(\.mode) == ["WALK", "BUS"])
        return itinerary
    }

    private static func itinerary(_ legs: Leg...) -> Itinerary {
        Itinerary(
            duration: 900, startTime: legs[0].startTime, endTime: legs[0].endTime,
            walkTime: 0, transitTime: 900, waitingTime: 0, walkDistance: 0,
            walkLimitExceeded: false, elevationLost: 0, elevationGained: 0, transfers: 0, legs: legs
        )
    }
}
