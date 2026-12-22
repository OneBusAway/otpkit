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

@Suite("Service alerts: where they show")
@MainActor
struct ServiceAlertViewTests {

    private let tripStart = Date(timeIntervalSince1970: 1_785_340_000)

    private let home = Place(name: "Home", lon: -122.30, lat: 47.50, vertexType: "NORMAL")
    private let stopA = Place(name: "Stop A", lon: -122.31, lat: 47.55, vertexType: "STOP", stopId: "kcm:A")
    private let stopB = Place(name: "Stop B", lon: -122.32, lat: 47.58, vertexType: "STOP", stopId: "kcm:B")
    private let destination = Place(name: "Space Needle", lon: -122.35, lat: 47.62, vertexType: "NORMAL")

    private let detour = ServiceAlert(
        id: "a1", header: "Detour on 3rd Ave", details: "Use stops on 2nd Ave.",
        url: URL(string: "https://example.com/alerts/a1"), severity: .severe
    )
    private let closedStop = ServiceAlert(id: "a2", header: "Stop closed", details: "Use the next stop.", severity: .warning)

    // MARK: - Fixtures

    private func leg(from: Place, to: Place, start: TimeInterval, transit: Bool, alerts: [ServiceAlert] = []) -> Leg {
        Leg(
            startTime: tripStart.addingTimeInterval(start), endTime: tripStart.addingTimeInterval(start + 600),
            mode: transit ? "BUS" : "WALK", routeType: transit ? .bus : nil, routeColor: nil, routeTextColor: nil,
            route: transit ? "40" : nil, agencyName: nil,
            from: from, to: to, legGeometry: LegGeometry(points: "AA@@", length: 4),
            distance: 3000, transitLeg: transit, duration: 600, realTime: false,
            streetNames: nil, pathway: nil, steps: nil, headsign: transit ? "Northgate" : nil,
            intermediateStops: nil, alerts: alerts
        )
    }

    /// Walk to stop A, route 40 from A to B, walk to the destination.
    private func itinerary(busAlerts: [ServiceAlert], walkAlerts: [ServiceAlert] = []) -> Itinerary {
        let legs = [
            leg(from: home, to: stopA, start: 0, transit: false, alerts: walkAlerts),
            leg(from: stopA, to: stopB, start: 600, transit: true, alerts: busAlerts),
            leg(from: stopB, to: destination, start: 1200, transit: false)
        ]
        return Itinerary(
            duration: 1800, startTime: tripStart, endTime: tripStart.addingTimeInterval(1800),
            walkTime: 1200, transitTime: 600, waitingTime: 0, walkDistance: 600,
            walkLimitExceeded: false, elevationLost: 0, elevationGained: 0, transfers: 0, legs: legs
        )
    }

    private func progress(busAlerts: [ServiceAlert], at offset: TimeInterval) -> TripProgress {
        TripProgress(itinerary: itinerary(busAlerts: busAlerts), now: tripStart.addingTimeInterval(offset))
    }

    /// The alerts a view's alert row shows, or nil when it has no row. Found by type,
    /// never through the accessibility tree.
    private func rowAlerts<V: View>(in view: V) -> [ServiceAlert]? {
        try? view.inspect().find(ServiceAlertsRow.self).actualView().alerts
    }

    // MARK: - Results list

    @Test("A results row carries the badge, styled by its worst alert, only when a leg has alerts")
    func resultsBadge() throws {
        let withAlerts = ItineraryPreviewView(itinerary: itinerary(busAlerts: [closedStop, detour])) { _ in }
        let badge = try withAlerts.inspect().find(ServiceAlertBadge.self).actualView()
        #expect(badge.style == .severe)

        let without = ItineraryPreviewView(itinerary: itinerary(busAlerts: [])) { _ in }
        #expect(throws: (any Error).self) { try without.inspect().find(ServiceAlertBadge.self) }
    }

    // MARK: - Itinerary details

    @Test("A leg in the details carries its own alerts, and a leg without any carries no row")
    func detailsRow() {
        #expect(rowAlerts(in: DirectionLegView(leg: leg(from: stopA, to: stopB, start: 0, transit: true, alerts: [detour]))) == [detour])
        #expect(rowAlerts(in: DirectionLegView(leg: leg(from: stopA, to: stopB, start: 0, transit: true))) == nil)
    }

    @Test("A walk leg's alerts, which can be street notes, show nowhere: no badge, no details row, no rail row")
    func walkLegAlertsHidden() {
        let streetNote = ServiceAlert(header: "Unpaved surface", details: nil)

        let results = ItineraryPreviewView(itinerary: itinerary(busAlerts: [], walkAlerts: [streetNote])) { _ in }
        #expect(throws: (any Error).self) { try results.inspect().find(ServiceAlertBadge.self) }

        let walk = leg(from: home, to: stopA, start: 0, transit: false, alerts: [streetNote])
        #expect(rowAlerts(in: DirectionLegView(leg: walk)) == nil)
        #expect(rowAlerts(in: RailAlertsRow(leg: walk)) == nil)
    }

    // MARK: - Progress rail

    @Test("The board card carries the leg's alerts while waiting and when focused, not when collapsed")
    func boardCards() {
        let beforeTrip = progress(busAlerts: [detour], at: -60)
        #expect(rowAlerts(in: BoardRowContent(progress: beforeTrip, legIndex: 1, state: .upcoming, isFocused: true)) == [detour])
        #expect(rowAlerts(in: BoardRowContent(progress: beforeTrip, legIndex: 1, state: .upcoming, isFocused: false)) == nil)

        let waiting = progress(busAlerts: [detour], at: 590)
        #expect(rowAlerts(in: BoardRowContent(progress: waiting, legIndex: 1, state: .current, isFocused: false)) == [detour])
        #expect(rowAlerts(in: BoardRowContent(progress: waiting, legIndex: 1, state: .done, isFocused: false)) == nil)
    }

    @Test("The ride card carries the leg's alerts, and none without them")
    func rideCard() {
        let riding = progress(busAlerts: [detour, closedStop], at: 900)
        #expect(riding.phase == .riding(legIndex: 1))
        #expect(rowAlerts(in: RideRowContent(progress: riding, legIndex: 1)) == [detour, closedStop])

        let quiet = progress(busAlerts: [], at: 900)
        #expect(rowAlerts(in: RideRowContent(progress: quiet, legIndex: 1)) == nil)
    }

    // MARK: - The row and the sheet

    @Test("Given somewhere to open alerts, a tap hands them over, most serious first, instead of opening the row's own sheet")
    func rowHandsAlertsToTheRail() throws {
        var opened: [[ServiceAlert]] = []
        let row = ServiceAlertsRow(alerts: [closedStop, detour], open: OpenServiceAlertsAction { opened.append($0) })

        try row.inspect().find(ViewType.Button.self).tap()

        #expect(opened.map { $0.map(\.id) } == [["a1", "a2"]])
        #expect(ServiceAlertsRow(alerts: [detour]).open == nil)
    }

    @Test("Each opening of a leg's alerts is its own sheet")
    func eachOpeningIsItsOwnSheet() {
        #expect(OpenedServiceAlerts(alerts: [detour]).id != OpenedServiceAlerts(alerts: [detour]).id)
    }

    @Test("The row names the first alert and counts the rest")
    func rowText() throws {
        let one = ServiceAlertsRow(alerts: [detour])
        #expect(throws: Never.self) { try one.inspect().find(text: "Detour on 3rd Ave") }
        #expect(ServiceAlertsRow.moreText(count: 1) == nil)

        let three = ServiceAlert(id: "a3", header: "Elevator out", details: nil, severity: .info)
        let several = ServiceAlertsRow(alerts: [detour, closedStop, three])
        let more = try #require(ServiceAlertsRow.moreText(count: 3))
        #expect(more == OTPLoc("service_alerts.more_fmt", comment: "", 2))
        #expect(throws: Never.self) { try several.inspect().find(text: more) }
        #expect(ServiceAlertsRow.moreText(count: 2) == OTPLoc("service_alerts.more_one", comment: ""))
    }

    @Test("The sheet shows each alert's text, with a link only when it has one")
    func sheetDetail() throws {
        let linked = ServiceAlertDetail(alert: detour)
        #expect(throws: Never.self) { try linked.inspect().find(text: "Detour on 3rd Ave") }
        #expect(throws: Never.self) { try linked.inspect().find(text: "Use stops on 2nd Ave.") }
        #expect(try linked.inspect().find(ViewType.Link.self).url() == detour.url)

        let unlinked = ServiceAlertDetail(alert: closedStop)
        #expect(throws: (any Error).self) { try unlinked.inspect().find(ViewType.Link.self) }
    }

    @Test("An alert titled by its only line does not repeat that line")
    func singleLineNotRepeated() throws {
        let detailsOnly = ServiceAlertDetail(alert: ServiceAlert(header: nil, details: "Stop moved"))
        let texts = try detailsOnly.inspect().findAll(ViewType.Text.self).map { try $0.string() }
        #expect(texts == ["Stop moved"])
    }

    @Test("The row names the most serious alert and the sheet lists it first, wherever it came in the leg's list")
    func mostSeriousFirst() throws {
        let row = ServiceAlertsRow(alerts: [closedStop, detour])
        #expect(row.alerts == [detour, closedStop])
        #expect(throws: Never.self) { try row.inspect().find(text: "Detour on 3rd Ave") }
        #expect(throws: (any Error).self) { try row.inspect().find(text: "Stop closed") }

        let sheet = ServiceAlertsSheet(alerts: [closedStop, detour])
        let details = try sheet.inspect().findAll(ServiceAlertDetail.self).map { try $0.actualView().alert }
        #expect(details == [detour, closedStop])
    }

    @Test("The sheet lists every alert it is given")
    func sheetListsAll() throws {
        let sheet = ServiceAlertsSheet(alerts: [detour, closedStop])
        let details = try sheet.inspect().findAll(ServiceAlertDetail.self).map { try $0.actualView().alert }
        #expect(details == [detour, closedStop])
    }
}
