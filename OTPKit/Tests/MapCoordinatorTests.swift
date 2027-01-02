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

import CoreLocation
import Foundation
import MapKit
import SwiftUI
import Testing
@testable import OTPKit

@Suite("MapCoordinator Tests")
@MainActor
struct MapCoordinatorTests {

    private func makeLeg(
        polyline: String,
        mode: String = "WALK",
        route: String? = nil,
        routeLongName: String? = nil,
        routeColor: String? = nil,
        transitLeg: Bool = false
    ) -> Leg {
        let start = Date(timeIntervalSince1970: 1_785_340_000)
        return Leg(
            startTime: start,
            endTime: start.addingTimeInterval(300),
            mode: mode,
            routeType: nil,
            routeColor: routeColor,
            routeTextColor: nil,
            route: route,
            agencyName: nil,
            from: Place(name: "Start", lon: -122.33, lat: 47.60, vertexType: "NORMAL"),
            to: Place(name: "End", lon: -122.33, lat: 47.62, vertexType: "NORMAL"),
            legGeometry: LegGeometry(points: polyline, length: 2),
            distance: 500,
            transitLeg: transitLeg,
            duration: 300,
            realTime: false,
            streetNames: nil,
            pathway: nil,
            steps: nil,
            headsign: nil,
            intermediateStops: nil,
            routeLongName: routeLongName
        )
    }

    @Test("focusOnLeg frames a straight due North-South leg whose MKMapRect has zero width")
    func focusOnLegFramesStraightNorthSouthLeg() throws {
        let polyline = encodeCoordinates([
            CLLocationCoordinate2D(latitude: 47.600, longitude: -122.330),
            CLLocationCoordinate2D(latitude: 47.620, longitude: -122.330)
        ])
        let leg = makeLeg(polyline: polyline)
        #expect(!leg.polylineMapRect.isNull)
        #expect(leg.polylineMapRect.width == 0)
        #expect(leg.polylineMapRect.height > 0)
        #expect(leg.polylineMapRect.isEmpty)

        let mapProvider = MockMapProvider()
        let coordinator = MapCoordinator(mapProvider: mapProvider)

        coordinator.focusOnLeg(leg, bottomPadding: 160, animated: false)

        let call = try #require(mapProvider.setVisibleMapRectCalls.first)
        #expect(mapProvider.setVisibleMapRectCalls.count == 1)
        #expect(MKMapRectEqualToRect(call.mapRect, leg.polylineMapRect))
        #expect(call.edgePadding.bottom > 160)
        #expect(call.animated == false)
    }

    @Test("focusOnLeg frames a straight due East-West leg whose MKMapRect has zero height")
    func focusOnLegFramesStraightEastWestLeg() throws {
        let polyline = encodeCoordinates([
            CLLocationCoordinate2D(latitude: 47.610, longitude: -122.350),
            CLLocationCoordinate2D(latitude: 47.610, longitude: -122.320)
        ])
        let leg = makeLeg(polyline: polyline)
        #expect(!leg.polylineMapRect.isNull)
        #expect(leg.polylineMapRect.width > 0)
        #expect(leg.polylineMapRect.height == 0)
        #expect(leg.polylineMapRect.isEmpty)

        let mapProvider = MockMapProvider()
        let coordinator = MapCoordinator(mapProvider: mapProvider)

        coordinator.focusOnLeg(leg, bottomPadding: 120, animated: true)

        let call = try #require(mapProvider.setVisibleMapRectCalls.first)
        #expect(mapProvider.setVisibleMapRectCalls.count == 1)
        #expect(MKMapRectEqualToRect(call.mapRect, leg.polylineMapRect))
        #expect(call.edgePadding.bottom > 120)
        #expect(call.animated == true)
    }

    @Test("focusOnLeg does not move the camera when the leg polyline is empty")
    func focusOnLegIgnoresEmptyPolyline() {
        let leg = makeLeg(polyline: "")
        #expect(leg.polylineMapRect.isNull)

        let mapProvider = MockMapProvider()
        let coordinator = MapCoordinator(mapProvider: mapProvider)

        coordinator.focusOnLeg(leg)

        #expect(mapProvider.setVisibleMapRectCalls.isEmpty)
    }

    @Test("showItinerary adds route legend annotations for long-name-only routes")
    func showItineraryAddsRouteLegendsForLongNameOnlyRoutes() {
        let polyline = encodeCoordinates([
            CLLocationCoordinate2D(latitude: 42.360, longitude: -71.060),
            CLLocationCoordinate2D(latitude: 42.365, longitude: -71.065),
            CLLocationCoordinate2D(latitude: 42.370, longitude: -71.070),
            CLLocationCoordinate2D(latitude: 42.375, longitude: -71.075)
        ])
        let redLineLeg = makeLeg(
            polyline: polyline,
            mode: "SUBWAY",
            route: nil,
            routeLongName: "Red Line",
            transitLeg: true
        )
        let itinerary = Itinerary(
            duration: 300,
            startTime: redLineLeg.startTime,
            endTime: redLineLeg.endTime,
            walkTime: 0,
            transitTime: 300,
            waitingTime: 0,
            walkDistance: 0,
            walkLimitExceeded: false,
            elevationLost: 0,
            elevationGained: 0,
            transfers: 0,
            legs: [redLineLeg]
        )

        let mapProvider = MockMapProvider()
        let coordinator = MapCoordinator(mapProvider: mapProvider)
        coordinator.showItinerary(itinerary)

        let legends = mapProvider.addAnnotationCalls.filter { $0.type == .routeLegend }
        #expect(legends.count == 2)
        #expect(legends.allSatisfy { $0.routeName == "Red Line" })
    }

    @Test("showItinerary draws RAIL and MONORAIL transit legs without routeColor in transit blue")
    func showItineraryColorsRailAndMonorailTransitLegsBlue() {
        let polyline = encodeCoordinates([
            CLLocationCoordinate2D(latitude: 47.610, longitude: -122.330),
            CLLocationCoordinate2D(latitude: 47.620, longitude: -122.340)
        ])
        let railLeg = makeLeg(polyline: polyline, mode: "RAIL", route: "N Line", routeColor: nil, transitLeg: true)
        let monorailLeg = makeLeg(polyline: polyline, mode: "MONORAIL", route: "Seattle Monorail", routeColor: nil, transitLeg: true)
        let walkLeg = makeLeg(polyline: polyline, mode: "WALK", route: nil, routeColor: nil, transitLeg: false)
        let itinerary = Itinerary(
            duration: 900,
            startTime: railLeg.startTime,
            endTime: railLeg.startTime.addingTimeInterval(900),
            walkTime: 300,
            transitTime: 600,
            waitingTime: 0,
            walkDistance: 500,
            walkLimitExceeded: false,
            elevationLost: 0,
            elevationGained: 0,
            transfers: 1,
            legs: [railLeg, monorailLeg, walkLeg]
        )

        let mapProvider = MockMapProvider()
        let coordinator = MapCoordinator(mapProvider: mapProvider)
        coordinator.showItinerary(itinerary)

        let legRoutes = Dictionary(
            uniqueKeysWithValues: mapProvider.addRouteCalls
                .filter { $0.identifier.hasPrefix("leg_") }
                .map { ($0.identifier, $0.color) }
        )
        #expect(legRoutes["leg_0"] == .blue)
        #expect(legRoutes["leg_1"] == .blue)
        #expect(legRoutes["leg_2"] == .gray)
    }
}
