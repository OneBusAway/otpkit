//
//  DirectionLegViewTests.swift
//  OTPKitTests
//
//  Tests for which directions view a leg is given, and for how a transit leg
//  names a route that has no short name.
//

import Foundation
import SwiftUI
import Testing
import ViewInspector
@testable import OTPKit

@Suite("Direction leg views")
@MainActor
struct DirectionLegViewTests {

    // MARK: - Choosing a view

    @Test("Every transit mode gets the board-and-alight view",
          arguments: ["BUS", "TRAM", "SUBWAY", "RAIL", "TRAIN", "FERRY", "CABLE_CAR", "MONORAIL"])
    func transitModesUseVehicleView(mode: String) throws {
        let view = DirectionLegView(leg: Self.leg(mode: mode))

        #expect(throws: Never.self) { try view.inspect().find(DirectionLegVehicleView.self) }
    }

    @Test("A leg OTP flags as transit gets the vehicle view even when its mode is unrecognized")
    func flaggedTransitLegUsesVehicleView() throws {
        let view = DirectionLegView(leg: Self.leg(mode: "COACH", transitLeg: true))

        #expect(throws: Never.self) { try view.inspect().find(DirectionLegVehicleView.self) }
    }

    @Test("A leg that is not transit still gets the unknown view", arguments: ["CAR", "TELEPORT"])
    func nonTransitModesUseUnknownView(mode: String) throws {
        let view = DirectionLegView(leg: Self.leg(mode: mode))

        #expect(throws: Never.self) { try view.inspect().find(DirectionLegUnknownView.self) }
    }

    @Test("Walk and bicycle legs keep their own views and share DirectionLegSummaryView")
    func walkAndBikeViewsAreUnchanged() throws {
        let walk = DirectionLegView(leg: Self.leg(mode: "WALK"))
        let walkView = try walk.inspect().find(DirectionLegWalkView.self)
        #expect(try walkView.find(DirectionLegSummaryView.self).actualView().instruction == "Walk to South Station")

        for mode in ["BICYCLE", "BIKE"] {
            let bike = DirectionLegView(leg: Self.leg(mode: mode))
            let bikeView = try bike.inspect().find(DirectionLegBikeView.self)
            #expect(try bikeView.find(DirectionLegSummaryView.self).actualView().instruction == "Bike to South Station")
        }
    }

    @Test("Repeated identical walking steps remain addressable when expanding and collapsing")
    func repeatedWalkStepsStayDistinct() async throws {
        let repeatedStep = Step(
            distance: 50,
            streetName: "Loop Path",
            relativeDirection: "CONTINUE",
            elevationChange: nil,
            lon: -122.33,
            lat: 47.61
        )
        let walkLeg = Self.leg(mode: "WALK", steps: [repeatedStep, repeatedStep])
        var inspectionError: Error?

        defer { ViewHosting.expel() }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var hasResumed = false
            let sut = DirectionLegWalkView(leg: walkLeg) { view in
                guard !hasResumed else { return }
                hasResumed = true
                do {
                    let toggle = try view.inspect().find(ViewType.Button.self)
                    try toggle.tap()
                    let expanded = try view.inspect().findAll(ViewType.Text.self) { text in
                        (try? text.string()) == repeatedStep.localizedInstruction
                    }
                    #expect(expanded.count == 2)

                    try toggle.tap()
                    let collapsed = try view.inspect().findAll(ViewType.Text.self) { text in
                        (try? text.string()) == repeatedStep.localizedInstruction
                    }
                    #expect(collapsed.isEmpty)
                } catch {
                    inspectionError = error
                }
                continuation.resume()
            }
            ViewHosting.host(view: sut)
        }

        if let inspectionError {
            throw inspectionError
        }
    }

    // MARK: - Naming the route

    /// The shape OTP 2.x returns for an MBTA subway leg: no short name, only a long one.
    private static let redLine = leg(
        mode: "SUBWAY",
        routeLongName: "Red Line",
        agencyName: "MBTA",
        headsign: "Braintree",
        transitLeg: true
    )

    @Test("A route with only a long name is named, with its direction, in the directions")
    func longNameOnlyRouteIsShown() throws {
        let view = try DirectionLegView(leg: Self.redLine).inspect()

        #expect(throws: Never.self) { try view.find(text: "Board MBTA Route Red Line") }
        #expect(throws: Never.self) { try view.find(text: "Braintree") }
    }

    @Test("Rider-facing route name prefers the short name, then the long name, then the mode")
    func riderFacingRouteName() {
        let bus = Self.leg(mode: "BUS", route: "1", routeLongName: "Harvard Square - Nubian Station")
        #expect(bus.riderFacingRouteName == "1")
        #expect(Self.redLine.riderFacingRouteName == "Red Line")
        #expect(Self.leg(mode: "SUBWAY").riderFacingRouteName == "Subway")
    }

    @Test("A long name never stands in for the short name")
    func routeShortName() {
        // OTP 2.x sends no `route` for a route without a short name.
        #expect(Self.redLine.routeShortName == nil)
        // OTP 1.x repeats the long name in `route` instead.
        #expect(Self.leg(mode: "SUBWAY", route: "Red Line", routeLongName: "Red Line").routeShortName == nil)
        #expect(Self.leg(mode: "BUS", route: "1", routeLongName: "Harvard Square - Nubian Station").routeShortName == "1")
    }

    // MARK: - Fixtures

    private static func leg(
        mode: String,
        route: String? = nil,
        routeLongName: String? = nil,
        agencyName: String? = nil,
        headsign: String? = nil,
        transitLeg: Bool? = nil,
        steps: [Step]? = nil
    ) -> Leg {
        Leg(
            startTime: Date(),
            endTime: Date(),
            mode: mode,
            routeType: nil,
            routeColor: nil,
            routeTextColor: nil,
            route: route,
            agencyName: agencyName,
            from: Place(name: "Harvard", lon: -71.1188, lat: 42.3747, vertexType: "TRANSIT"),
            to: Place(name: "South Station", lon: -71.0552, lat: 42.3525, vertexType: "TRANSIT"),
            legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 100,
            transitLeg: transitLeg,
            duration: 60,
            realTime: false,
            streetNames: nil,
            pathway: nil,
            steps: steps,
            headsign: headsign,
            intermediateStops: nil,
            routeLongName: routeLongName
        )
    }
}
