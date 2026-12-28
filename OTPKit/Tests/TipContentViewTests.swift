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

@Suite("TipContentView & Focus Catch-Up Tests")
@MainActor
struct TipContentViewTests {

    private let tripStart = Date(timeIntervalSince1970: 1_785_340_000)

    /// 4-leg itinerary (walk -> bus -> bus -> walk), each leg > 60s so `relevantLegs` preserves all 4.
    private func makeFourLegTrip(startingAt start: Date? = nil) -> Trip {
        let baseStart = start ?? tripStart
        let leg0End = baseStart.addingTimeInterval(300)       // 0..300
        let leg1End = leg0End.addingTimeInterval(600)         // 300..900
        let leg2End = leg1End.addingTimeInterval(600)         // 900..1500
        let leg3End = leg2End.addingTimeInterval(300)         // 1500..1800

        let home = Place(name: "Home", lon: -122.30, lat: 47.50, vertexType: "NORMAL")
        let stopA = Place(name: "Stop A", lon: -122.31, lat: 47.55, vertexType: "STOP", stopId: "1_A")
        let stopB = Place(name: "Stop B", lon: -122.32, lat: 47.58, vertexType: "STOP", stopId: "1_B")
        let stopC = Place(name: "Stop C", lon: -122.33, lat: 47.61, vertexType: "STOP", stopId: "1_C")
        let destination = Place(name: "Space Needle", lon: -122.35, lat: 47.62, vertexType: "NORMAL")

        let legs: [Leg] = [
            Leg(
                startTime: baseStart, endTime: leg0End, mode: "WALK",
                routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
                from: home, to: stopA, legGeometry: LegGeometry(points: "AA@@", length: 4),
                distance: 300, transitLeg: false, duration: 300, realTime: nil,
                streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil
            ),
            Leg(
                startTime: leg0End, endTime: leg1End, mode: "BUS",
                routeType: .bus, routeColor: "0077B6", routeTextColor: "FFFFFF", route: "40", agencyName: "Metro",
                from: stopA, to: stopB, legGeometry: LegGeometry(points: "AA@@", length: 4),
                distance: 3000, transitLeg: true, duration: 600, realTime: false,
                streetNames: nil, pathway: nil, steps: nil, headsign: "Northgate", intermediateStops: nil
            ),
            Leg(
                startTime: leg1End, endTime: leg2End, mode: "BUS",
                routeType: .bus, routeColor: "9C2136", routeTextColor: "FFFFFF", route: "E Line", agencyName: "Metro",
                from: stopB, to: stopC, legGeometry: LegGeometry(points: "AA@@", length: 4),
                distance: 4000, transitLeg: true, duration: 600, realTime: false,
                streetNames: nil, pathway: nil, steps: nil, headsign: "Aurora", intermediateStops: nil
            ),
            Leg(
                startTime: leg2End, endTime: leg3End, mode: "WALK",
                routeType: nil, routeColor: nil, routeTextColor: nil, route: nil, agencyName: nil,
                from: stopC, to: destination, legGeometry: LegGeometry(points: "AA@@", length: 4),
                distance: 250, transitLeg: false, duration: 300, realTime: nil,
                streetNames: nil, pathway: nil, steps: nil, headsign: nil, intermediateStops: nil
            )
        ]

        let itinerary = Itinerary(
            duration: 1800,
            startTime: baseStart,
            endTime: leg3End,
            walkTime: 600,
            transitTime: 1200,
            waitingTime: 0,
            walkDistance: 550,
            walkLimitExceeded: false,
            elevationLost: 0,
            elevationGained: 0,
            transfers: 1,
            legs: legs
        )

        return Trip(
            origin: TestHelpers.location(title: "Home"),
            destination: TestHelpers.location(title: "Space Needle"),
            itinerary: itinerary
        )
    }

    private func stepperButton(
        in view: TipContentView,
        systemName: String
    ) throws -> InspectableView<ViewType.Button> {
        try view.inspect().find(ViewType.Button.self) { button in
            (try? button.find(ViewType.Image.self).actualImage().name()) == systemName
        }
    }

    @Test("Forward stepper advances from a focused completed leg back to live guidance, while back stays disabled at current")
    func forwardStepperAdvancesFromFocusedPastLegBackToCurrent() throws {
        let trip = makeFourLegTrip()
        // Mid-way through leg 2 (index 2 of 0...3): phase is .riding(2).
        let progress = TripProgress(itinerary: trip.itinerary, now: tripStart.addingTimeInterval(1200))
        #expect(progress.phase == .riding(legIndex: 2))

        var focused: Int? = 0
        let binding = Binding<Int?>(get: { focused }, set: { focused = $0 })

        // Focused on completed leg 0: back is disabled, forward is enabled and steps to leg 1.
        let viewAt0 = TipContentView(trip: trip, progress: progress, focusedLegIndex: binding)
        #expect(try stepperButton(in: viewAt0, systemName: "chevron.left").isDisabled() == true)
        let forwardAt0 = try stepperButton(in: viewAt0, systemName: "chevron.right")
        #expect(forwardAt0.isDisabled() == false)
        try forwardAt0.tap()
        #expect(focused == 1)

        // Stepping forward from leg 1 reaches current leg 2 -> snaps back to nil (live guidance).
        let viewAt1 = TipContentView(trip: trip, progress: progress, focusedLegIndex: binding)
        try stepperButton(in: viewAt1, systemName: "chevron.right").tap()
        #expect(focused == nil)

        // At live guidance (nil): back is disabled; forward steps ahead to future leg 3.
        let viewAtLive = TipContentView(trip: trip, progress: progress, focusedLegIndex: binding)
        #expect(try stepperButton(in: viewAtLive, systemName: "chevron.left").isDisabled() == true)
        try stepperButton(in: viewAtLive, systemName: "chevron.right").tap()
        #expect(focused == 3)

        // At future leg 3: forward is disabled; back returns to live guidance (nil).
        let viewAt3 = TipContentView(trip: trip, progress: progress, focusedLegIndex: binding)
        #expect(try stepperButton(in: viewAt3, systemName: "chevron.right").isDisabled() == true)
        try stepperButton(in: viewAt3, systemName: "chevron.left").tap()
        #expect(focused == nil)
    }

    @Test("resolvedFocusedLegIndex clears focus when the trip phase catches up to the previewed leg")
    func resolvedFocusedLegIndexClearsOnPhaseCatchUp() {
        let trip = makeFourLegTrip()
        // Phase is .riding(1).
        let ridingLeg1 = TripProgress(itinerary: trip.itinerary, now: tripStart.addingTimeInterval(500))
        #expect(ridingLeg1.phase == .riding(legIndex: 1))

        #expect(DirectionsSheetView.resolvedFocusedLegIndex(1, for: ridingLeg1) == nil)
        #expect(DirectionsSheetView.resolvedFocusedLegIndex(2, for: ridingLeg1) == 2)
        #expect(DirectionsSheetView.resolvedFocusedLegIndex(0, for: ridingLeg1) == 0)
        #expect(DirectionsSheetView.resolvedFocusedLegIndex(nil, for: ridingLeg1) == nil)
    }

    @Test("resolvedFocusedLegIndex clears focus on arrival when previewing the final leg")
    func resolvedFocusedLegIndexClearsFinalLegOnArrival() {
        let trip = makeFourLegTrip()
        let arrived = TripProgress(itinerary: trip.itinerary, now: tripStart.addingTimeInterval(2000))
        #expect(arrived.phase == .arrived)

        #expect(DirectionsSheetView.resolvedFocusedLegIndex(3, for: arrived) == nil)
        #expect(DirectionsSheetView.resolvedFocusedLegIndex(1, for: arrived) == 1)
    }

    @Test("DirectionsSheetView resets a stale expanded detent to tipDetent when an underway trip opens")
    func underwayTripResetsStaleDetentToTipOnAppear() async {
        let trip = makeFourLegTrip(startingAt: Date().addingTimeInterval(-60))

        for staleDetent in [PresentationDetent.large, .medium] {
            let mapProvider = MockMapProvider()
            let mapCoordinator = MapCoordinator(mapProvider: mapProvider)
            let viewModel = TripPlannerViewModel(
                config: TestFixtures.makeOTPConfiguration(),
                apiService: RestAPIService(baseURL: URL(string: "https://example.com")!, dataLoader: MockDataLoader()),
                mapCoordinator: mapCoordinator,
                currentLocationProvider: { nil }
            )

            var detent = staleDetent
            let binding = Binding<PresentationDetent>(get: { detent }, set: { detent = $0 })

            await withCheckedContinuation { continuation in
                var hasResumed = false
                let hosted = DirectionsSheetView(trip: trip, sheetDetent: binding)
                    .environmentObject(viewModel)
                    .environmentObject(mapCoordinator)
                    .onAppear {
                        guard !hasResumed else { return }
                        hasResumed = true
                        continuation.resume()
                    }
                ViewHosting.host(view: hosted)
            }
            ViewHosting.expel()

            #expect(detent == DirectionsSheetView.tipDetent)
            #expect(mapProvider.addRouteCalls.isEmpty)
            #expect(!mapProvider.setVisibleMapRectCalls.isEmpty)
        }
    }

    @Test("DirectionsSheetView opens a pre-trip plan at medium detent")
    func preTripOpensAtMediumDetentOnAppear() async {
        let trip = makeFourLegTrip(startingAt: Date().addingTimeInterval(3600))
        let mapProvider = MockMapProvider()
        let mapCoordinator = MapCoordinator(mapProvider: mapProvider)
        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(),
            apiService: RestAPIService(baseURL: URL(string: "https://example.com")!, dataLoader: MockDataLoader()),
            mapCoordinator: mapCoordinator,
            currentLocationProvider: { nil }
        )

        var detent = DirectionsSheetView.tipDetent
        let binding = Binding<PresentationDetent>(get: { detent }, set: { detent = $0 })

        await withCheckedContinuation { continuation in
            var hasResumed = false
            let hosted = DirectionsSheetView(trip: trip, sheetDetent: binding)
                .environmentObject(viewModel)
                .environmentObject(mapCoordinator)
                .onAppear {
                    guard !hasResumed else { return }
                    hasResumed = true
                    continuation.resume()
                }
            ViewHosting.host(view: hosted)
        }
        ViewHosting.expel()

        #expect(detent == .medium)
    }
}
