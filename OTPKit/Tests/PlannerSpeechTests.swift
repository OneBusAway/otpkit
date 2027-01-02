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

import Testing
import Foundation
import SwiftUI
import ViewInspector
@testable import OTPKit

/// The VoiceOver labels composed for the planner. The test runner's language is
/// English, like the rest of this target's string checks.
@Suite("Planner speech")
struct PlannerSpeechTests {

    // MARK: - Spoken durations

    @Test("A duration is shown abbreviated and spoken with its units")
    func durationHasTwoForms() {
        let text = SpokenText.duration(240) { "About \($0)" }
        #expect(text.shown == "About 4m")
        #expect(text.spoken == "About 4 minutes")
    }

    @Test("A countdown never says less than a minute, in either form")
    func countdownFloor() {
        let text = SpokenText.countdown(10)
        #expect(text.shown == "1m")
        #expect(text.spoken == "1 minute")
    }

    @Test("Text without a duration reads as shown, and map keeps the forms apart")
    func plainTextAndMap() {
        let plain = SpokenText("Last step")
        #expect(plain.spoken == plain.shown)

        let wrapped = SpokenText.duration(3900).map { "Leave in \($0)" }
        #expect(wrapped.shown == "Leave in 1h 5m")
        #expect(wrapped.spoken == "Leave in 1 hour, 5 minutes")
    }

    @Test("The collapsed bar's countdowns say what they count")
    func tipCountdowns() {
        let leave = RailText.leaveCountdown(seconds: 60)
        #expect(leave.shown == "1m")
        #expect(leave.spoken == "Leave in 1 minute")

        let left = RailText.timeLeft(seconds: 120)
        #expect(left.shown == "2m")
        #expect(left.spoken == "2 minutes left")
    }

    // MARK: - Routes

    @Test("A route is spoken with its mode")
    func routeWithMode() {
        #expect(PlannerSpeech.route(Self.leg(mode: "BUS", routeType: .bus, route: "2")) == "Bus 2")
    }

    @Test("A leg without a route name is spoken as its mode")
    func routeWithoutName() {
        #expect(PlannerSpeech.route(Self.leg(mode: "BUS", routeType: .bus, route: nil)) == "Bus")
    }

    @Test("A route named after its mode reads the mode once")
    func routeNamedForMode() {
        let leg = Self.leg(mode: "MONORAIL", routeType: .train, route: "Seattle Monorail")
        #expect(PlannerSpeech.route(leg) == "Seattle Monorail")
    }

    @Test("An unknown mode is spoken by its humanized name")
    func routeUnknownMode() {
        let leg = Self.leg(mode: "HOVERCRAFT", routeType: nil, route: "X1")
        #expect(PlannerSpeech.route(leg) == "Hovercraft X1")
    }

    // MARK: - Chips and rows

    @Test("Each chip kind reads as one phrase")
    func legChips() {
        #expect(PlannerSpeech.legChip(Self.leg(mode: "WALK", routeType: .nonTransit, duration: 240)) == "Walk: 4 minutes")
        #expect(PlannerSpeech.legChip(Self.leg(mode: "BICYCLE", routeType: .nonTransit, duration: 720)) == "Bike: 12 minutes")
        #expect(PlannerSpeech.legChip(Self.leg(mode: "BUS", routeType: .bus, route: "1")) == "Bus 1")
        #expect(PlannerSpeech.legChip(Self.leg(mode: "HOVERCRAFT", routeType: nil, duration: 600)) == "Hovercraft: 10 minutes")
    }

    @Test("Extended-GTFS and nil-routeType transit legs classify as vehicle chips with icons")
    @MainActor
    func extendedGTFSTransitLegsUseVehicleChipsAndFallbackIcons() async throws {
        // Real Seattle Center Monorail leg (GTFS extended route_type 12 -> routeType == nil).
        let loader = MockDataLoader(testName: "monorail-chip")
        loader.mockResponse(data: Fixtures.loadData(file: "graphql_plan_success.json"))
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)
        let itineraries = try #require(try await service.fetchPlan(TestFixtures.makeTripPlanRequest()).plan?.itineraries)
        let monorailItinerary = try #require(itineraries.first { $0.legs.contains { $0.mode == "MONORAIL" } })
        let monorailLeg = try #require(monorailItinerary.legs.first { $0.mode == "MONORAIL" })

        #expect(monorailLeg.routeType == nil)
        #expect(monorailLeg.isTransitRide == true)
        #expect(LegChipKind(monorailLeg) == .vehicle)

        let monorailPreview = ItineraryPreviewView(itinerary: monorailItinerary) { _ in }
        let monorailChip = try monorailPreview.inspect().find(ItineraryLegVehicleView.self)
        #expect(try monorailChip.find(ViewType.Image.self).actualImage().name() == "tram.fill")
        #expect(throws: (any Error).self) { try monorailPreview.inspect().find(ItineraryLegUnknownView.self) }

        // Extended-GTFS bus leg (e.g., GTFS route_type 700 -> routeType == nil) with route short name.
        let extendedBusLeg = Self.leg(mode: "BUS", routeType: nil, route: "702", transitLeg: true)
        #expect(LegChipKind(extendedBusLeg) == .vehicle)
        #expect(PlannerSpeech.legChip(extendedBusLeg) == "Bus 702")

        let busChip = ItineraryLegVehicleView(leg: extendedBusLeg)
        #expect(try busChip.inspect().find(ViewType.Text.self).string() == "702")
        #expect(try busChip.inspect().find(ViewType.Image.self).actualImage().name() == "bus.fill")

        // Unnamed transit leg falls back to riderFacingRouteName instead of "?".
        let unnamedBusLeg = Self.leg(mode: "BUS", routeType: nil, route: nil, transitLeg: true)
        let unnamedChip = ItineraryLegVehicleView(leg: unnamedBusLeg)
        #expect(try unnamedChip.inspect().find(ViewType.Text.self).string() == unnamedBusLeg.riderFacingRouteName)
    }

    @Test("A trip result reads its length, times, then each leg in order")
    func itineraryRow() {
        let itinerary = Self.itinerary(legs: [
            Self.leg(mode: "WALK", routeType: .nonTransit, duration: 240),
            Self.leg(mode: "BUS", routeType: .bus, route: "1", duration: 780),
            Self.leg(mode: "WALK", routeType: .nonTransit, duration: 240)
        ])
        let depart = Formatters.formatDateToTime(itinerary.startTime)
        let arrive = Formatters.formatDateToTime(itinerary.endTime)
        #expect(PlannerSpeech.itineraryRow(itinerary, wheelchairRouting: false) ==
                "21 minutes, Depart: \(depart), Arrive: \(arrive), Walk: 4 minutes, Bus 1, Walk: 4 minutes")
    }

    @Test("A trip with an unknown mode and an unnamed route still reads as words")
    func itineraryRowWithGaps() {
        let itinerary = Self.itinerary(legs: [
            Self.leg(mode: "BUS", routeType: .bus, route: nil, duration: 660),
            Self.leg(mode: "HOVERCRAFT", routeType: nil, duration: 600)
        ])
        let label = PlannerSpeech.itineraryRow(itinerary, wheelchairRouting: false)
        #expect(label.hasSuffix(", Bus, Hovercraft: 10 minutes"))
        #expect(!label.contains("?"))
    }

    @Test("A trip result ends with the wheelchair line its row shows, and says nothing when the row shows none")
    func itineraryRowWheelchairLine() {
        func row(_ access: WheelchairAccess, routing: Bool) -> String {
            let itinerary = Self.itinerary(legs: [
                Self.leg(mode: "BUS", routeType: .bus, route: "1", duration: 780, wheelchair: access)
            ])
            return PlannerSpeech.itineraryRow(itinerary, wheelchairRouting: routing)
        }
        #expect(row(.notAccessible, routing: true).hasSuffix(", Bus 1, Not wheelchair accessible"))
        #expect(row(.unknown, routing: true).hasSuffix(", Bus 1, Wheelchair access unknown"))
        #expect(row(.accessible, routing: true).hasSuffix(", Bus 1"))
        #expect(row(.notAccessible, routing: false).hasSuffix(", Bus 1"))
    }

    @Test("A trip result says its service alert where the row shows the badge, and says nothing when there's none")
    func itineraryRowServiceAlert() {
        func row(alerts: [ServiceAlert], wheelchair: WheelchairAccess? = nil, routing: Bool = false) -> String {
            let itinerary = Self.itinerary(legs: [
                Self.leg(mode: "WALK", routeType: .nonTransit, duration: 240),
                Self.leg(mode: "BUS", routeType: .bus, route: "1", duration: 780, wheelchair: wheelchair, alerts: alerts)
            ])
            return PlannerSpeech.itineraryRow(itinerary, wheelchairRouting: routing)
        }
        let detour = ServiceAlert(header: "Detour", details: nil, severity: .warning)

        #expect(row(alerts: [detour]).hasSuffix(", Bus 1, Service alert"))
        #expect(row(alerts: []).hasSuffix(", Bus 1"))
        // The badge sits above the wheelchair line, so it's said first.
        #expect(row(alerts: [detour], wheelchair: .notAccessible, routing: true)
            .hasSuffix(", Bus 1, Service alert, Not wheelchair accessible"))
    }

    @Test("The error card's title and message read as one stop")
    func errorCard() {
        #expect(ErrorCardView.spokenText(message: "No route is available for this trip.") ==
                "Error, No route is available for this trip.")
    }

    // MARK: - Helpers

    private static let start = Date(timeIntervalSince1970: 1_766_400_000)

    private static func leg(
        mode: String,
        routeType: RouteType?,
        route: String? = nil,
        duration: Int = 600,
        transitLeg: Bool? = nil,
        // The vehicle and both stops; a part left out would make the trip's access unknown.
        wheelchair: WheelchairAccess? = nil,
        alerts: [ServiceAlert] = []
    ) -> Leg {
        Leg(
            startTime: start,
            endTime: start.addingTimeInterval(TimeInterval(duration)),
            mode: mode,
            routeType: routeType,
            routeColor: nil,
            routeTextColor: nil,
            route: route,
            agencyName: nil,
            from: Place(name: "A", lon: -122.0, lat: 47.0, vertexType: "NORMAL", wheelchairBoarding: wheelchair),
            to: Place(name: "B", lon: -122.1, lat: 47.1, vertexType: "NORMAL", wheelchairBoarding: wheelchair),
            legGeometry: LegGeometry(points: "", length: 0),
            distance: 100,
            transitLeg: transitLeg ?? (routeType.map { $0 != .nonTransit } ?? false),
            duration: duration,
            realTime: nil,
            streetNames: nil,
            pathway: nil,
            steps: nil,
            headsign: nil,
            intermediateStops: nil,
            tripWheelchairAccessible: wheelchair,
            alerts: alerts
        )
    }

    private static func itinerary(legs: [Leg]) -> Itinerary {
        let duration = legs.reduce(0) { $0 + $1.duration }
        return Itinerary(
            duration: duration,
            startTime: start,
            endTime: start.addingTimeInterval(TimeInterval(duration)),
            walkTime: 0,
            transitTime: 0,
            waitingTime: 0,
            walkDistance: 0,
            walkLimitExceeded: false,
            elevationLost: 0,
            elevationGained: 0,
            transfers: 0,
            legs: legs
        )
    }
}
