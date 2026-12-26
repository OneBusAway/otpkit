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
import Testing
@testable import OTPKit

@Suite("MapCoordinator Tests")
@MainActor
struct MapCoordinatorTests {

    private func makeLeg(polyline: String) -> Leg {
        let start = Date(timeIntervalSince1970: 1_785_340_000)
        return Leg(
            startTime: start,
            endTime: start.addingTimeInterval(300),
            mode: "WALK",
            routeType: nil,
            routeColor: nil,
            routeTextColor: nil,
            route: nil,
            agencyName: nil,
            from: Place(name: "Start", lon: -122.33, lat: 47.60, vertexType: "NORMAL"),
            to: Place(name: "End", lon: -122.33, lat: 47.62, vertexType: "NORMAL"),
            legGeometry: LegGeometry(points: polyline, length: 2),
            distance: 500,
            transitLeg: false,
            duration: 300,
            realTime: false,
            streetNames: nil,
            pathway: nil,
            steps: nil,
            headsign: nil,
            intermediateStops: nil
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
}
