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
import Observation
import SwiftUI
import ViewInspector
@testable import OTPKit

/// Answers with one state for every leg and records each leg it is asked to toggle.
@Observable
@MainActor
private final class RecordingGetOffAlertProvider: GetOffAlertProvider {
    var state: GetOffAlertState
    private(set) var toggledLegs: [Leg] = []

    init(state: GetOffAlertState = .off) {
        self.state = state
    }

    func getOffAlertState(for leg: Leg) -> GetOffAlertState {
        state
    }

    func toggleGetOffAlert(for leg: Leg) {
        toggledLegs.append(leg)
    }
}

@Suite("Get off alerts")
@MainActor
struct GetOffAlertTests {

    private let tripStart = Date(timeIntervalSince1970: 1_785_340_000)

    private let home = Place(name: "Home", lon: -122.30, lat: 47.50, vertexType: "NORMAL")
    private let stopA = Place(name: "Stop A", lon: -122.31, lat: 47.55, vertexType: "STOP", stopId: "kcm:A")
    private let stopB = Place(name: "Stop B", lon: -122.32, lat: 47.58, vertexType: "STOP", stopId: "kcm:B")
    private let stopC = Place(name: "Stop C", lon: -122.33, lat: 47.61, vertexType: "STOP", stopId: "kcm:C")
    private let destination = Place(name: "Space Needle", lon: -122.35, lat: 47.62, vertexType: "NORMAL")

    private var setTitle: String { OTPLoc("rail.get_off_alert_set", comment: "") }
    private var cancelTitle: String { OTPLoc("rail.get_off_alert_cancel", comment: "") }

    // MARK: - Fixtures

    private func leg(
        from: Place,
        to: Place,
        start: TimeInterval,
        mode: String,
        transit: Bool,
        route: String = "40",
        rented: Bool? = nil
    ) -> Leg {
        Leg(
            startTime: tripStart.addingTimeInterval(start), endTime: tripStart.addingTimeInterval(start + 600),
            mode: mode, routeType: transit ? .bus : nil, routeColor: nil, routeTextColor: nil,
            route: transit ? route : nil, agencyName: nil,
            from: from, to: to, legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 3000, transitLeg: transit, duration: 600, realTime: false,
            streetNames: nil, pathway: nil, steps: nil, headsign: transit ? "Northgate" : nil,
            intermediateStops: nil, rentedBike: rented
        )
    }

    /// Walk to stop A, route 40 from A to B, transfer to the E Line from B to C, walk to
    /// the destination. Two routes, or `relevantLegs` would merge the rides into one.
    private func transferProgress(at offset: TimeInterval = -60) -> TripProgress {
        let legs = [
            leg(from: home, to: stopA, start: 0, mode: "WALK", transit: false),
            leg(from: stopA, to: stopB, start: 600, mode: "BUS", transit: true),
            leg(from: stopB, to: stopC, start: 1200, mode: "BUS", transit: true, route: "E Line"),
            leg(from: stopC, to: destination, start: 1800, mode: "WALK", transit: false)
        ]
        let itinerary = Itinerary(
            duration: 2400, startTime: tripStart, endTime: tripStart.addingTimeInterval(2400),
            walkTime: 1200, transitTime: 1200, waitingTime: 0, walkDistance: 600,
            walkLimitExceeded: false, elevationLost: 0, elevationGained: 0, transfers: 1, legs: legs
        )
        return TripProgress(itinerary: itinerary, now: tripStart.addingTimeInterval(offset))
    }

    /// The bell a row would draw, found by type, or nil when the row has none.
    private func alertButton<V: View>(in view: V) -> GetOffAlertButton? {
        try? view.inspect().find(GetOffAlertButton.self).actualView()
    }

    private func button(in control: GetOffAlertControl) throws -> InspectableView<ViewType.Button> {
        try control.inspect().find(ViewType.Button.self)
    }

    // MARK: - When the button shows

    @Test("No provider means no button")
    func noProviderNoButton() {
        let bus = leg(from: stopA, to: stopB, start: 0, mode: "BUS", transit: true)
        #expect(GetOffAlertButton.control(for: bus, provider: nil) == nil)
    }

    @Test("A provider answering unavailable gets no button")
    func unavailableNoButton() {
        let bus = leg(from: stopA, to: stopB, start: 0, mode: "BUS", transit: true)
        let provider = RecordingGetOffAlertProvider(state: .unavailable)
        #expect(GetOffAlertButton.control(for: bus, provider: provider) == nil)
    }

    @Test("Walk legs, rental rides and a transit leg with no stop ID never get the button")
    func nonTransitLegsNoButton() {
        let provider = RecordingGetOffAlertProvider(state: .off)
        let walk = leg(from: home, to: stopA, start: 0, mode: "WALK", transit: false)
        let rental = leg(from: home, to: stopA, start: 0, mode: "BICYCLE", transit: false, rented: true)
        let noStop = leg(from: stopA, to: destination, start: 0, mode: "BUS", transit: true)
        let bus = leg(from: stopA, to: stopB, start: 0, mode: "BUS", transit: true)

        #expect(GetOffAlertButton.control(for: walk, provider: provider) == nil)
        #expect(GetOffAlertButton.control(for: rental, provider: provider) == nil)
        #expect(GetOffAlertButton.control(for: noStop, provider: provider) == nil)
        // The control: the same provider does get a button for a bus leg ending at a stop.
        #expect(GetOffAlertButton.control(for: bus, provider: provider)?.state == .off)
    }

    @Test("The button shows the provider's state as it is", arguments: [
        GetOffAlertState.off, .working, .on
    ])
    func statesPassThrough(state: GetOffAlertState) {
        let bus = leg(from: stopA, to: stopB, start: 0, mode: "BUS", transit: true)
        let control = GetOffAlertButton.control(for: bus, provider: RecordingGetOffAlertProvider(state: state))
        #expect(control?.state == state)
    }

    // MARK: - Which rows carry it

    @Test("Each upcoming get-off row of a transfer carries the bell for the leg ending at its stop")
    func getOffRowsCarryTheirLeg() {
        let progress = transferProgress()
        let first = alertButton(in: GetOffRowContent(progress: progress, legIndex: 1, state: .upcoming))
        let second = alertButton(in: GetOffRowContent(progress: progress, legIndex: 2, state: .upcoming))

        #expect(first?.leg.to.stopId == "kcm:B")
        #expect(second?.leg.to.stopId == "kcm:C")
    }

    @Test("A finished get-off row never carries the bell")
    func doneRowHasNoButton() {
        let progress = transferProgress(at: 1500)
        #expect(alertButton(in: GetOffRowContent(progress: progress, legIndex: 1, state: .done)) == nil)
        // The control: the next, still upcoming, get-off row does.
        #expect(alertButton(in: GetOffRowContent(progress: progress, legIndex: 2, state: .upcoming)) != nil)
    }

    @Test("While riding, the bell is on that leg's get off row and not on the ride card above it")
    func rideCardHasNoBell() throws {
        let riding = transferProgress(at: 900)
        #expect(riding.phase == .riding(legIndex: 1))
        let getOffRow = try #require(riding.rows.first { $0.kind == .getOff(legIndex: 1) })

        #expect(alertButton(in: RideRowContent(progress: riding, legIndex: 1)) == nil)
        #expect(alertButton(in: GetOffRowContent(progress: riding, legIndex: 1, state: getOffRow.state))?.leg.to.stopId == "kcm:B")
    }

    @Test("A walk row never carries the bell")
    func walkRowHasNoButton() {
        let progress = transferProgress()
        #expect(alertButton(in: WalkRowContent(leg: progress.legs[0], state: .upcoming, isExpanded: true)) == nil)
    }

    // MARK: - Label and enabled state

    @Test("Off offers the alert with an outline bell and is enabled")
    func offState() throws {
        let button = try button(in: GetOffAlertControl(state: .off) {})

        #expect(try button.find(text: setTitle).string() == setTitle)
        #expect(try button.find(ViewType.Image.self).actualImage().name() == "bell")
        #expect(button.isDisabled() == false)
    }

    @Test("Working shows a spinner in place of the bell and is disabled")
    func workingState() throws {
        let button = try button(in: GetOffAlertControl(state: .working) {})

        #expect(try button.find(text: setTitle).string() == setTitle)
        #expect((try? button.find(ViewType.ProgressView.self)) != nil)
        #expect((try? button.find(ViewType.Image.self)) == nil)
        #expect(button.isDisabled() == true)
    }

    @Test("On offers to cancel with a filled bell and is enabled")
    func onState() throws {
        let button = try button(in: GetOffAlertControl(state: .on) {})

        #expect(try button.find(text: cancelTitle).string() == cancelTitle)
        #expect(try button.find(ViewType.Image.self).actualImage().name() == "bell.fill")
        #expect(button.isDisabled() == false)
    }

    // MARK: - Tapping

    @Test("Tapping each get-off row's bell in a transfer hands the provider the leg ending at that row's stop")
    func tapPassesEachLegOfATransfer() throws {
        let provider = RecordingGetOffAlertProvider(state: .off)
        let progress = transferProgress()

        for legIndex in [1, 2] {
            let rowButton = try #require(alertButton(in: GetOffRowContent(progress: progress, legIndex: legIndex, state: .upcoming)))
            let control = try #require(GetOffAlertButton.control(for: rowButton.leg, provider: provider))
            try button(in: control).tap()
        }

        #expect(provider.toggledLegs.map(\.to.stopId) == ["kcm:B", "kcm:C"])
        #expect(provider.toggledLegs.map(\.from.stopId) == ["kcm:A", "kcm:B"])
    }

    // MARK: - TripPlanner

    @Test("End Trip posts tripEnded exactly once, and a plain reset does not post it")
    func endTripPostsTripEnded() async {
        let notificationCenter = NotificationCenter()
        var postCount = 0
        let observer = notificationCenter.addObserver(
            forName: Notifications.tripEnded, object: nil, queue: nil
        ) { _ in
            postCount += 1
        }
        defer { notificationCenter.removeObserver(observer) }

        let planner = TripPlanner(
            otpConfig: TestFixtures.makeOTPConfiguration(),
            apiService: TestFixtures.MockAPIService(),
            mapProvider: MockMapProvider(),
            notificationCenter: notificationCenter
        )

        planner.reset()
        #expect(postCount == 0)

        await planner.viewModel.endTrip()
        #expect(postCount == 1)
    }

    @Test("The planner keeps the provider alive; the rail only reads it from the environment")
    func plannerHoldsProviderStrongly() {
        weak var weakProvider: RecordingGetOffAlertProvider?
        let planner: TripPlanner = {
            let provider = RecordingGetOffAlertProvider()
            weakProvider = provider
            return TripPlanner(
                otpConfig: TestFixtures.makeOTPConfiguration(),
                apiService: TestFixtures.MockAPIService(),
                mapProvider: MockMapProvider(),
                notificationCenter: NotificationCenter(),
                getOffAlertProvider: provider
            )
        }()

        #expect(weakProvider != nil)
        withExtendedLifetime(planner) {}
    }
}
