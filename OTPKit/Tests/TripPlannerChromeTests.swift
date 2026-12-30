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
import CoreLocation
import Foundation
import SwiftUI
import ViewInspector
@testable import OTPKit

/// Covers the embedded-chrome integration path: a host that supplies its own
/// navigation gets no close button from OTPKit, so `TripPlanner.reset()` is the
/// only way it can return the planner to a clean state.
@Suite("TripPlanner embedded chrome")
@MainActor
struct TripPlannerChromeTests {

    private func makePlanner(
        mapProvider: MockMapProvider,
        apiService: TestFixtures.MockAPIService = TestFixtures.MockAPIService()
    ) -> TripPlanner {
        TripPlanner(
            otpConfig: TestFixtures.makeOTPConfiguration(),
            apiService: apiService,
            mapProvider: mapProvider,
            notificationCenter: NotificationCenter()
        )
    }

    /// Puts a real trip on the planner: origin and destination annotations on the
    /// map, and an itinerary in the view model. Without this, assertions about
    /// clearing pass vacuously — `MapCoordinator.clearLocations()` removes both
    /// annotation identifiers whether or not anything was ever drawn.
    private func planTrip(on planner: TripPlanner) async {
        let viewModel = planner.viewModel
        viewModel.handleLocationSelection(TestHelpers.location(title: "Origin"), for: .origin)
        viewModel.handleLocationSelection(TestHelpers.location(title: "Destination"), for: .destination)
        viewModel.planTrip()
        await viewModel.activePlanTask?.value
    }

    // MARK: - Framing

    @Test("standalone wraps the planner in its own navigation chrome")
    func standaloneSuppliesNavigationChrome() throws {
        let planner = makePlanner(mapProvider: MockMapProvider())
        let view = TripPlannerView(
            viewModel: planner.viewModel,
            mapCoordinator: planner.mapCoordinator,
            chrome: .standalone
        ) {}

        let body = try view.inspect()
        #expect(throws: Never.self) { try body.find(ViewType.NavigationStack.self) }
    }

    @Test("embedded renders the body alone, leaving navigation to the host")
    func embeddedOmitsNavigationChrome() throws {
        let planner = makePlanner(mapProvider: MockMapProvider())
        let view = TripPlannerView(
            viewModel: planner.viewModel,
            mapCoordinator: planner.mapCoordinator,
            chrome: .embedded
        )

        let body = try view.inspect()
        // The distinguishing property of `.embedded`: no container of OTPKit's own,
        // so the host's navigation title and toolbar survive.
        #expect(throws: (any Error).self) { try body.find(ViewType.NavigationStack.self) }
        // The body itself is still there — `.embedded` drops the chrome, not the planner.
        #expect(throws: Never.self) { try body.find(ViewType.ScrollView.self) }
    }

    // MARK: - Prefill

    @Test("Rebuilding the view in either chrome mode preserves a planned trip")
    func chromeModesPreservePlannedTrip() async throws {
        let mapProvider = MockMapProvider()
        let planner = makePlanner(mapProvider: mapProvider)
        await planTrip(on: planner)

        let routesClearedWhilePlanning = mapProvider.clearAllRoutesCalls

        _ = planner.createTripPlannerView(chrome: .standalone) {}
        _ = planner.createTripPlannerView(chrome: .embedded)

        // Chrome only decides how the body is framed. A SwiftUI host rebuilds its
        // views freely, so neither the rider's selections nor the map may be
        // disturbed by doing so.
        #expect(planner.viewModel.selectedOrigin != nil)
        #expect(planner.viewModel.selectedDestination != nil)
        #expect(mapProvider.clearAllRoutesCalls == routesClearedWhilePlanning)
        #expect(mapProvider.removeAnnotationCalls.isEmpty)
    }

    @Test("Re-invoking createTripPlannerView with a different destination invalidates the stale plan and updates the pin")
    func prefillDifferentDestinationInvalidatesStalePlan() async {
        let mapProvider = MockMapProvider()
        let planner = makePlanner(mapProvider: mapProvider)
        await planTrip(on: planner)
        planner.viewModel.handleTripStarted(TestHelpers.itinerary())
        #expect(planner.viewModel.tripPlanResponse != nil)
        #expect(planner.viewModel.activeSheet != nil)

        mapProvider.addAnnotationCalls.removeAll()
        let newDestination = TestHelpers.location(title: "Space Needle", lat: 47.620, lon: -122.349)

        _ = planner.createTripPlannerView(destination: newDestination, chrome: .embedded)

        #expect(planner.viewModel.selectedDestination == newDestination)
        #expect(planner.viewModel.tripPlanResponse == nil)
        #expect(planner.viewModel.selectedItinerary == nil)
        #expect(planner.viewModel.activeSheet == nil)
        #expect(mapProvider.addAnnotationCalls.contains { $0.identifier == "destination" && $0.title == "Space Needle" })
    }

    @Test("Re-invoking createTripPlannerView with a different origin invalidates the stale plan and updates the pin")
    func prefillDifferentOriginInvalidatesStalePlan() async {
        let mapProvider = MockMapProvider()
        let planner = makePlanner(mapProvider: mapProvider)
        await planTrip(on: planner)
        #expect(planner.viewModel.tripPlanResponse != nil)

        mapProvider.addAnnotationCalls.removeAll()
        let newOrigin = TestHelpers.location(title: "Pike Place Market", lat: 47.609, lon: -122.342)

        _ = planner.createTripPlannerView(origin: newOrigin, chrome: .embedded)

        #expect(planner.viewModel.selectedOrigin == newOrigin)
        #expect(planner.viewModel.tripPlanResponse == nil)
        #expect(mapProvider.addAnnotationCalls.contains { $0.identifier == "origin" && $0.title == "Pike Place Market" })
    }

    @Test("Re-invoking createTripPlannerView with the same destination preserves the planned trip")
    func prefillSameDestinationPreservesPlannedTrip() async {
        let mapProvider = MockMapProvider()
        let planner = makePlanner(mapProvider: mapProvider)
        await planTrip(on: planner)
        let currentDestination = planner.viewModel.selectedDestination
        #expect(planner.viewModel.tripPlanResponse != nil)

        mapProvider.addAnnotationCalls.removeAll()
        _ = planner.createTripPlannerView(destination: currentDestination, chrome: .embedded)

        #expect(planner.viewModel.tripPlanResponse != nil)
        #expect(mapProvider.addAnnotationCalls.isEmpty)
    }

    @Test("Re-invoking createTripPlannerView with a different via point invalidates the stale plan")
    func prefillDifferentViaPointInvalidatesStalePlan() async {
        let mapProvider = MockMapProvider()
        let planner = makePlanner(mapProvider: mapProvider)
        await planTrip(on: planner)
        #expect(planner.viewModel.tripPlanResponse != nil)

        let viaPoint = CLLocationCoordinate2D(latitude: 47.609, longitude: -122.342)
        _ = planner.createTripPlannerView(
            viaPoint: viaPoint,
            transportMode: .transit,
            chrome: .embedded
        )

        #expect(planner.viewModel.viaPoint?.latitude == viaPoint.latitude)
        #expect(planner.viewModel.viaPoint?.longitude == viaPoint.longitude)
        #expect(planner.viewModel.tripPlanResponse == nil)
        #expect(planner.viewModel.selectedItinerary == nil)
    }

    @Test("Re-invoking createTripPlannerView with the same via point preserves the planned trip")
    func prefillSameViaPointPreservesPlannedTrip() async {
        let mapProvider = MockMapProvider()
        let planner = makePlanner(mapProvider: mapProvider)
        let viaPoint = CLLocationCoordinate2D(latitude: 47.609, longitude: -122.342)
        _ = planner.createTripPlannerView(
            viaPoint: viaPoint,
            transportMode: .transit,
            chrome: .embedded
        )
        await planTrip(on: planner)
        #expect(planner.viewModel.tripPlanResponse != nil)

        _ = planner.createTripPlannerView(
            viaPoint: viaPoint,
            transportMode: .transit,
            chrome: .embedded
        )

        #expect(planner.viewModel.tripPlanResponse != nil)
        #expect(planner.viewModel.viaPoint?.latitude == viaPoint.latitude)
        #expect(planner.viewModel.viaPoint?.longitude == viaPoint.longitude)
    }

    @Test("Chrome defaults to standalone, preserving existing integrations")
    func chromeDefaultsToStandalone() throws {
        let planner = makePlanner(mapProvider: MockMapProvider())

        // The pre-existing call shape: no `chrome`, close handler as a trailing
        // closure. It must still compile and still produce standalone chrome.
        let view = planner.createTripPlannerView {}

        #expect(throws: Never.self) { try view.inspect().find(ViewType.NavigationStack.self) }
    }

    // MARK: - reset()

    @Test("reset() clears the trip an embedded host cannot close out of")
    func resetClearsPlannedTrip() async throws {
        let mapProvider = MockMapProvider()
        let planner = makePlanner(mapProvider: mapProvider)
        await planTrip(on: planner)

        _ = planner.createTripPlannerView(chrome: .embedded)

        // Precondition: there is genuinely something to clear.
        #expect(planner.viewModel.selectedOrigin != nil)
        #expect(planner.viewModel.selectedDestination != nil)
        #expect(planner.viewModel.tripPlanResponse != nil)
        #expect(mapProvider.addAnnotationCalls.contains { $0.identifier == "origin" })
        #expect(mapProvider.addAnnotationCalls.contains { $0.identifier == "destination" })

        planner.reset()

        // View model state is the assertion that bites: the map provider removes
        // both annotation identifiers unconditionally, so map calls alone would
        // pass even if `reset()` did nothing.
        #expect(planner.viewModel.selectedOrigin == nil)
        #expect(planner.viewModel.selectedDestination == nil)
        #expect(planner.viewModel.viaPoint == nil)
        #expect(planner.viewModel.tripPlanResponse == nil)
        #expect(planner.viewModel.selectedItinerary == nil)
        #expect(mapProvider.clearAllRoutesCalls > 0)
        #expect(mapProvider.removeAnnotationCalls.contains("origin"))
        #expect(mapProvider.removeAnnotationCalls.contains("destination"))
    }

    @Test("reset() clears a via point set through the factory")
    func resetClearsViaPoint() throws {
        let planner = makePlanner(mapProvider: MockMapProvider())

        _ = planner.createTripPlannerView(
            viaPoint: CLLocationCoordinate2D(latitude: 47.6, longitude: -122.3),
            transportMode: .transit,
            chrome: .embedded
        )
        #expect(planner.viewModel.viaPoint != nil)

        planner.reset()

        #expect(planner.viewModel.viaPoint == nil)
    }

    // MARK: - Empty Results

    @Test("TripPlannerView hides results before planning, shows 'No trips found' for an empty plan, and hides them on invalidation")
    func emptyTripPlanRendersNoTripsFoundState() async throws {
        let apiService = TestFixtures.MockAPIService()
        apiService.mockResponse = TestHelpers.response(with: [])
        let planner = makePlanner(mapProvider: MockMapProvider(), apiService: apiService)

        // Before planning: no results section (must not show "No trips found" prematurely).
        let initialView = planner.createTripPlannerView(chrome: .embedded)
        #expect(throws: (any Error).self) { try initialView.inspect().find(TripPlannerResultsView.self) }

        // After planning returns a valid response with 0 itineraries: empty state is rendered.
        await planTrip(on: planner)
        #expect(planner.viewModel.tripPlanResponse != nil)
        #expect(planner.viewModel.itineraries.isEmpty)

        let emptyResultsView = planner.createTripPlannerView(chrome: .embedded)
        let results = try emptyResultsView.inspect().find(TripPlannerResultsView.self)
        #expect(throws: Never.self) {
            try results.find(text: OTPLoc("trip_results.no_trips_found", comment: ""))
        }

        // After invalidation: results section is hidden again.
        planner.viewModel.invalidateTripPlan()
        let invalidatedView = planner.createTripPlannerView(chrome: .embedded)
        #expect(throws: (any Error).self) { try invalidatedView.inspect().find(TripPlannerResultsView.self) }
    }

    @Test("Direct TripPlannerView injects MapCoordinator into its environment for DirectionsSheetView")
    func directTripPlannerViewInjectsMapCoordinatorForDirectionsSheet() async throws {
        let mapProvider = MockMapProvider()
        let planner = makePlanner(mapProvider: mapProvider)
        await planTrip(on: planner)
        planner.viewModel.handleTripStarted(TestHelpers.itinerary())

        // Host TripPlannerView directly (without an external .environmentObject(mapCoordinator))
        // while `.directions` is active. Without `.environmentObject(mapCoordinator)` on
        // TripPlannerView, SwiftUI traps on DirectionsSheetView's `@EnvironmentObject mapCoordinator`
        // as soon as the sheet mounts.
        defer { ViewHosting.expel() }

        await withCheckedContinuation { continuation in
            var hasResumed = false
            let hosted = TripPlannerView(
                viewModel: planner.viewModel,
                mapCoordinator: planner.mapCoordinator,
                chrome: .embedded
            )
            .onAppear {
                guard !hasResumed else { return }
                hasResumed = true
                DispatchQueue.main.async {
                    continuation.resume()
                }
            }
            ViewHosting.host(view: hosted)
        }

        if case .directions = planner.viewModel.activeSheet {} else {
            Issue.record("Expected .directions sheet to remain active")
        }
    }
}
