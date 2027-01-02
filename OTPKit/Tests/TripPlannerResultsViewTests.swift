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

@Suite("TripPlannerResultsView row identity")
struct TripPlannerResultsViewTests {
    private static func makeItinerary(duration: Int) -> Itinerary {
        let start = Date(timeIntervalSince1970: 1_766_400_000)
        let end = start.addingTimeInterval(TimeInterval(duration))
        let leg = Leg(
            startTime: start,
            endTime: end,
            mode: "WALK",
            routeType: .nonTransit,
            routeColor: nil,
            routeTextColor: nil,
            route: nil,
            agencyName: nil,
            from: Place(name: "A", lon: -122.0, lat: 47.0, vertexType: "NORMAL"),
            to: Place(name: "B", lon: -122.1, lat: 47.1, vertexType: "NORMAL"),
            legGeometry: LegGeometry(points: "", length: 0),
            distance: 100,
            transitLeg: false,
            duration: duration,
            realTime: nil,
            streetNames: nil,
            pathway: nil,
            steps: nil,
            headsign: nil,
            intermediateStops: nil
        )
        return Itinerary(
            duration: duration,
            startTime: start,
            endTime: end,
            walkTime: duration,
            transitTime: 0,
            waitingTime: 0,
            walkDistance: 100,
            walkLimitExceeded: false,
            elevationLost: 0,
            elevationGained: 0,
            transfers: 0,
            legs: [leg]
        )
    }

    @Test("Identical initial itineraries receive distinct stable per-occurrence IDs")
    func duplicateItinerariesGetUniqueStableIDs() {
        let repeated = Self.makeItinerary(duration: 900)
        let earlier = Self.makeItinerary(duration: 600)

        let initial = TripPlannerResultsView.rowItems(for: [repeated, repeated])
        #expect(initial.count == 2)
        #expect(Set(initial.map(\.id)).count == 2)

        let withEarlier = TripPlannerResultsView.rowItems(for: [earlier, repeated, repeated])
        #expect(withEarlier.count == 3)
        #expect(Set(withEarlier.map(\.id)).count == 3)
        #expect(withEarlier[1].id == initial[0].id)
        #expect(withEarlier[2].id == initial[1].id)
    }

    @Test("Preview and Go buttons are siblings and invoke only their own callbacks")
    @MainActor
    func previewAndGoAreSeparateSiblingButtons() throws {
        var previewCount = 0
        var selectedCount = 0
        let itinerary = TestHelpers.itinerary()

        let row = ItineraryPreviewView(
            itinerary: itinerary,
            onItinerarySelected: { _ in selectedCount += 1 },
            onItineraryPreview: { _ in previewCount += 1 }
        )

        let stack = try row.inspect().hStack()
        let previewButton = try stack.button(0)
        let goButton = try stack.button(1)

        // Neither button wraps another button.
        #expect(try row.inspect().findAll(ViewType.Button.self).count == 2)
        #expect(try previewButton.labelView().findAll(ViewType.Button.self).isEmpty)
        #expect(try goButton.labelView().findAll(ViewType.Button.self).isEmpty)

        try goButton.tap()
        #expect(selectedCount == 1)
        #expect(previewCount == 0)

        try previewButton.tap()
        #expect(selectedCount == 1)
        #expect(previewCount == 1)
    }

    @Test("Preview button reads the itinerary summary and Go keeps its own text")
    @MainActor
    func previewAndGoHaveTheirOwnAccessibilityText() throws {
        let itinerary = TestHelpers.itinerary()

        let row = ItineraryPreviewView(
            itinerary: itinerary,
            onItinerarySelected: { _ in },
            onItineraryPreview: { _ in }
        )

        let stack = try row.inspect().hStack()
        let previewButton = try stack.button(0)
        let goButton = try stack.button(1)

        #expect(try previewButton.accessibilityLabel().string()
            == PlannerSpeech.itineraryRow(itinerary, wheelchairRouting: false))

        // Go has no label of its own, so VoiceOver reads its text.
        #expect(throws: (any Error).self) { try goButton.accessibilityLabel() }
        let goTitle = OTPLoc("trip_planner.go", comment: "")
        #expect(try goButton.labelView().find(text: goTitle).string() == goTitle)
    }

    @Test("Public TripPlannerResultsView renders itineraries without a TripPlannerViewModel in the environment")
    @MainActor
    func rendersStandaloneWithoutTripPlannerViewModelEnvironmentObject() throws {
        let itinerary = TestHelpers.itinerary()
        let view = TripPlannerResultsView(availableItineraries: [itinerary])

        let preview = try view.inspect().find(ItineraryPreviewView.self)
        #expect(try preview.actualView().itinerary == itinerary)
    }

    @Test("PagedTripResults propagates viewModel.isWheelchairAccessible into wheelchairRouting environment")
    @MainActor
    func pagedTripResultsPropagatesWheelchairRoutingEnvironment() throws {
        let itinerary = TestHelpers.itinerary()
        let config = TestFixtures.makeOTPConfiguration()
        let viewModel = TripPlannerViewModel(
            config: config,
            apiService: TestFixtures.MockAPIService(),
            mapCoordinator: MapCoordinator(mapProvider: MockMapProvider()),
            notificationCenter: NotificationCenter(),
            saveTripOptionsHandler: { _ in }
        )
        viewModel.isWheelchairAccessible = true
        viewModel.tripPlanResponse = TestHelpers.response(with: [itinerary])

        let enabledView = PagedTripResults(viewModel: viewModel)
        let enabledResults = try enabledView.inspect().find(TripPlannerResultsView.self)
        #expect(try enabledResults.environment(\.wheelchairRouting) == true)

        viewModel.isWheelchairAccessible = false
        let disabledView = PagedTripResults(viewModel: viewModel)
        let disabledResults = try disabledView.inspect().find(TripPlannerResultsView.self)
        #expect(try disabledResults.environment(\.wheelchairRouting) == false)
    }
}
