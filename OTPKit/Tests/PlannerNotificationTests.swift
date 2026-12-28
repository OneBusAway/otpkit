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
@testable import OTPKit

/// Every notification names the `TripPlanner` that sent it, so a host with two planners
/// on one notification center can tell them apart.
@Suite("Notifications name their planner", .serialized)
@MainActor
struct PlannerNotificationTests {
    /// Collects every OTPKit notification posted on `center` for `object` (nil for all).
    private final class Recorder {
        private static let names = [
            Notifications.itinerariesUpdated, Notifications.tripPlanEmpty,
            Notifications.itineraryPreviewStarted, Notifications.itineraryPreviewEnded,
            Notifications.tripStarted, Notifications.tripEnded
        ]

        private(set) var notes: [Notification] = []
        private var tokens: [NSObjectProtocol] = []
        private let center: NotificationCenter

        init(_ center: NotificationCenter, object: AnyObject?) {
            self.center = center
            tokens = Self.names.map { name in
                center.addObserver(forName: name, object: object, queue: nil) { [unowned self] in self.notes.append($0) }
            }
        }

        func named(_ name: Notification.Name) -> [Notification] {
            notes.filter { $0.name == name }
        }

        deinit {
            tokens.forEach(center.removeObserver)
        }
    }

    private func makePlanner(
        _ center: NotificationCenter,
        response: OTPResponse = TestHelpers.response(with: [TestHelpers.itinerary()])
    ) -> TripPlanner {
        UserDefaults.standard.removeObject(forKey: "OTPKit.TripOptions.routePreference")
        let api = TestFixtures.MockAPIService()
        api.mockResponse = response
        let planner = TripPlanner(
            otpConfig: TestFixtures.makeOTPConfiguration(),
            apiService: api,
            mapProvider: MockMapProvider(),
            notificationCenter: center
        )
        planner.viewModel.selectedOrigin = TestHelpers.location(title: "Origin", lat: 47.61, lon: -122.33)
        planner.viewModel.selectedDestination = TestHelpers.location(title: "Destination", lat: 47.62, lon: -122.32)
        return planner
    }

    private func plan(_ planner: TripPlanner) async {
        planner.viewModel.planTrip()
        await planner.viewModel.activePlanTask?.value
    }

    private func itinerary(of note: Notification?) -> Itinerary? {
        note?.userInfo?[Notifications.itineraryKey] as? Itinerary
    }

    // MARK: - Two planners

    @Test("An observer for one planner hears only that planner; an observer for nil hears both")
    func twoPlanners() async {
        let center = NotificationCenter()
        let first = makePlanner(center)
        let second = makePlanner(center)
        let firstOnly = Recorder(center, object: first)
        let secondOnly = Recorder(center, object: second)
        let everyone = Recorder(center, object: nil)

        await plan(first)
        second.viewModel.handleTripStarted(TestHelpers.itinerary())

        #expect(firstOnly.notes.map(\.name) == [Notifications.itinerariesUpdated])
        #expect(secondOnly.notes.map(\.name) == [Notifications.tripStarted])
        #expect(everyone.notes.map(\.name) == [Notifications.itinerariesUpdated, Notifications.tripStarted])
        #expect(everyone.notes.first?.object as? TripPlanner === first)
        #expect(everyone.notes.last?.object as? TripPlanner === second)
    }

    // MARK: - Each post

    @Test("itinerariesUpdated names its planner and carries no userInfo, as before")
    func itinerariesUpdated() async throws {
        let center = NotificationCenter()
        let planner = makePlanner(center)
        let recorder = Recorder(center, object: planner)

        await plan(planner)

        let note = try #require(recorder.named(Notifications.itinerariesUpdated).first)
        #expect(note.object as? TripPlanner === planner)
        #expect(note.userInfo == nil)
    }

    @Test("tripPlanEmpty names its planner and keeps its reason and endpoints")
    func tripPlanEmpty() async throws {
        let center = NotificationCenter()
        let planner = makePlanner(center, response: TestHelpers.response(with: []))
        let recorder = Recorder(center, object: planner)

        await plan(planner)

        let note = try #require(recorder.named(Notifications.tripPlanEmpty).first)
        #expect(note.object as? TripPlanner === planner)
        let info = try #require(note.userInfo)
        #expect(info[Notifications.tripPlanEmptyReasonKey] as? String == Notifications.tripPlanEmptyReasonEmpty)
        #expect(info[Notifications.tripPlanEmptyOriginLatitudeKey] as? Double == 47.61)
        #expect(info[Notifications.tripPlanEmptyOriginLongitudeKey] as? Double == -122.33)
        #expect(info[Notifications.tripPlanEmptyDestinationLatitudeKey] as? Double == 47.62)
        #expect(info[Notifications.tripPlanEmptyDestinationLongitudeKey] as? Double == -122.32)
        #expect(info[Notifications.itineraryKey] == nil)
    }

    @Test("itineraryPreviewStarted names its planner and the trip being previewed")
    func previewStarted() throws {
        let center = NotificationCenter()
        let planner = makePlanner(center)
        let recorder = Recorder(center, object: planner)
        let trip = TestHelpers.itinerary()

        planner.viewModel.handleItineraryPreview(trip)

        let note = try #require(recorder.named(Notifications.itineraryPreviewStarted).first)
        #expect(note.object as? TripPlanner === planner)
        #expect(itinerary(of: note) == trip)
    }

    @Test("Clearing the preview names its planner and the trip that was on the map")
    func previewEndedByClearPreview() throws {
        let center = NotificationCenter()
        let planner = makePlanner(center)
        let recorder = Recorder(center, object: planner)
        let trip = TestHelpers.itinerary()
        planner.mapCoordinator.showItinerary(trip)

        planner.viewModel.clearPreview()

        let note = try #require(recorder.named(Notifications.itineraryPreviewEnded).first)
        #expect(note.object as? TripPlanner === planner)
        #expect(itinerary(of: note) == trip)
    }

    @Test("Resetting the planner ends an active preview exactly once")
    func previewEndedByReset() throws {
        let center = NotificationCenter()
        let planner = makePlanner(center)
        let recorder = Recorder(center, object: planner)
        let trip = TestHelpers.itinerary()

        planner.viewModel.handleItineraryPreview(trip)
        planner.mapCoordinator.showItinerary(trip)
        planner.viewModel.resetTripPlanner()
        planner.viewModel.resetTripPlanner()

        let started = recorder.named(Notifications.itineraryPreviewStarted)
        let ended = recorder.named(Notifications.itineraryPreviewEnded)
        #expect(started.count == 1)
        #expect(ended.count == 1)
        #expect(ended.first?.object as? TripPlanner === planner)
        #expect(itinerary(of: ended.first) == trip)
        #expect(planner.viewModel.selectedItinerary == nil)
        #expect(planner.mapCoordinator.displayedItinerary == nil)
    }

    @Test("Resetting the planner ends an open preview sheet even if the route was not yet drawn")
    func previewEndedByResetWithoutDisplayedRoute() throws {
        let center = NotificationCenter()
        let planner = makePlanner(center)
        let recorder = Recorder(center, object: planner)
        let trip = TestHelpers.itinerary()

        planner.viewModel.handleItineraryPreview(trip)
        planner.viewModel.resetTripPlanner()

        let ended = recorder.named(Notifications.itineraryPreviewEnded)
        #expect(ended.count == 1)
        #expect(itinerary(of: ended.first) == trip)
        #expect(planner.viewModel.activeSheet == nil)
    }

    @Test("Clearing the preview with nothing on the map carries no userInfo, as before")
    func previewEndedWithNothingShown() throws {
        let center = NotificationCenter()
        let planner = makePlanner(center)
        let recorder = Recorder(center, object: planner)

        planner.viewModel.clearPreview()

        let note = try #require(recorder.named(Notifications.itineraryPreviewEnded).first)
        #expect(note.object as? TripPlanner === planner)
        #expect(note.userInfo == nil)
    }

    @Test("Clearing the results names its planner and the trip that was on the map")
    func previewEndedByInvalidation() async throws {
        let center = NotificationCenter()
        let planner = makePlanner(center)
        let trip = TestHelpers.itinerary()
        await plan(planner)
        planner.viewModel.handleTripStarted(trip)
        let recorder = Recorder(center, object: planner)

        // A new mode invalidates the plan and takes the trip off the map.
        planner.viewModel.selectTransportMode(.walk)

        let note = try #require(recorder.named(Notifications.itineraryPreviewEnded).first)
        #expect(note.object as? TripPlanner === planner)
        #expect(itinerary(of: note) == trip)
    }

    @Test("tripStarted names its planner and the trip")
    func tripStarted() throws {
        let center = NotificationCenter()
        let planner = makePlanner(center)
        let recorder = Recorder(center, object: planner)
        let trip = TestHelpers.itinerary()

        planner.viewModel.handleTripStarted(trip)

        let note = try #require(recorder.named(Notifications.tripStarted).first)
        #expect(note.object as? TripPlanner === planner)
        #expect(itinerary(of: note) == trip)
    }

    @Test("tripEnded names its planner, still alive, and the trip that ended")
    func tripEnded() async throws {
        let center = NotificationCenter()
        let planner = makePlanner(center)
        let trip = TestHelpers.itinerary()
        planner.viewModel.handleTripStarted(trip)
        let recorder = Recorder(center, object: planner)

        await planner.viewModel.endTrip()

        let notes = recorder.named(Notifications.tripEnded)
        #expect(notes.count == 1)
        let note = try #require(notes.first)
        #expect(note.object as? TripPlanner === planner)
        #expect(itinerary(of: note) == trip)
        // Posted before the reset.
        #expect(planner.viewModel.selectedItinerary == nil)
    }

    // MARK: - Ownership

    @Test("A released planner goes away, view and all; its view model then posts with no object")
    func noRetainCycle() throws {
        let center = NotificationCenter()
        let everyone = Recorder(center, object: nil)
        weak var weakPlanner: TripPlanner?
        var viewModel: TripPlannerViewModel?
        var view: (any View)?
        do {
            let planner = makePlanner(center)
            weakPlanner = planner
            viewModel = planner.viewModel
            view = planner.createTripPlannerView(chrome: .embedded)
            #expect(viewModel?.owner === planner)
        }

        // The view, still held, keeps the view model and not the planner.
        #expect(view != nil)
        #expect(weakPlanner == nil)
        let orphan = try #require(viewModel)
        #expect(orphan.owner == nil)

        orphan.handleTripStarted(TestHelpers.itinerary())
        let note = try #require(everyone.named(Notifications.tripStarted).first)
        #expect(note.object == nil)
    }
}
