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
import SwiftUI
import Testing
import ViewInspector
@testable import OTPKit

@Suite("CurrentLocationButton Tests", .serialized)
@MainActor
struct CurrentLocationButtonTests {

    private static let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)
    private static let neverTimesOut: TimeInterval = 3600

    private func makeCLLocation(lat: Double = 47.6062, lon: Double = -122.3321) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            altitude: 0,
            horizontalAccuracy: 10,
            verticalAccuracy: 10,
            timestamp: Self.referenceDate
        )
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool,
        maxYields: Int = 10_000,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        var yields = 0
        while !condition() {
            if yields >= maxYields {
                Issue.record("Condition not met after \(maxYields) yields", sourceLocation: sourceLocation)
                return
            }
            yields += 1
            await Task.yield()
        }
    }

    private func drainMainActor() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    @Test("dismissing the button cancels an in-flight location lookup and never invokes onLocationSelected")
    func disappearingCancelsInFlightLocationLookup() async throws {
        var requestCount = 0
        let manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate },
            requestLocationAction: { requestCount += 1 }
        )

        var selectedLocations: [Location] = []
        var tapError: Error?

        var sut = CurrentLocationButton(locationManager: manager) { location in
            selectedLocations.append(location)
        }
        sut.didAppear = { view in
            do {
                try view.inspect().find(ViewType.Button.self).tap()
            } catch {
                tapError = error
            }
        }

        ViewHosting.host(view: sut)
        defer { ViewHosting.expel() }

        if let tapError {
            throw tapError
        }

        await waitUntil { manager.pendingRequestCount == 1 }
        #expect(requestCount == 1)
        #expect(manager.pendingRequestCount == 1)

        // Dismiss the view while CoreLocation is still resolving the fix.
        ViewHosting.expel()

        // Cancellation must resolve the pending LocationManager waiter immediately.
        await waitUntil { manager.pendingRequestCount == 0 }
        #expect(manager.pendingRequestCount == 0)

        // A late fix delivered after dismissal must not invoke onLocationSelected.
        let lateFix = makeCLLocation(lat: 47.6205, lon: -122.3493)
        manager.locationManager(CLLocationManager(), didUpdateLocations: [lateFix])
        await drainMainActor()

        #expect(selectedLocations.isEmpty)
    }

    @Test("tapping while .notDetermined automatically fetches location once permission is granted")
    func grantingPermissionAfterTapResumesLocationLookup() async throws {
        var permissionRequestCount = 0
        var locationRequestCount = 0
        let dummyCLManager = CLLocationManager()
        let fix = makeCLLocation(lat: 47.6205, lon: -122.3493)

        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .notDetermined,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate },
            requestLocationAction: {
                locationRequestCount += 1
                manager.locationManager(dummyCLManager, didUpdateLocations: [fix])
            },
            requestPermissionAction: {
                permissionRequestCount += 1
            }
        )

        var selectedLocations: [Location] = []
        var tapError: Error?

        var sut = CurrentLocationButton(locationManager: manager) { location in
            selectedLocations.append(location)
        }
        sut.didAppear = { view in
            do {
                try view.inspect().find(ViewType.Button.self).tap()
            } catch {
                tapError = error
            }
        }

        ViewHosting.host(view: sut)
        defer { ViewHosting.expel() }

        if let tapError {
            throw tapError
        }

        #expect(permissionRequestCount == 1)
        #expect(locationRequestCount == 0)
        #expect(selectedLocations.isEmpty)

        // Simulate the user granting location permission in the system prompt.
        manager.authorizationStatus = .authorizedWhenInUse

        await waitUntil { !selectedLocations.isEmpty }
        #expect(locationRequestCount == 1)
        #expect(selectedLocations.count == 1)
        #expect(selectedLocations.first?.latitude == 47.6205)
        #expect(selectedLocations.first?.longitude == -122.3493)
    }

    @Test("granting permission without tapping the button does not spontaneously select a location")
    func grantingPermissionWithoutTapDoesNotSelectLocation() async {
        var locationRequestCount = 0
        let manager = LocationManager(
            authorizationStatus: .notDetermined,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate },
            requestLocationAction: { locationRequestCount += 1 }
        )

        var selectedLocations: [Location] = []
        var didAppearCalled = false

        var sut = CurrentLocationButton(locationManager: manager) { location in
            selectedLocations.append(location)
        }
        sut.didAppear = { _ in
            didAppearCalled = true
        }

        ViewHosting.host(view: sut)
        defer { ViewHosting.expel() }

        #expect(didAppearCalled == true)

        manager.authorizationStatus = .authorizedWhenInUse
        await drainMainActor()

        #expect(locationRequestCount == 0)
        #expect(selectedLocations.isEmpty)
    }

    @Test("dismissing while awaiting permission clears pending lookup intent")
    func dismissingWhileAwaitingPermissionClearsPendingIntent() async throws {
        var permissionRequestCount = 0
        var locationRequestCount = 0
        let manager = LocationManager(
            authorizationStatus: .notDetermined,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate },
            requestLocationAction: { locationRequestCount += 1 },
            requestPermissionAction: { permissionRequestCount += 1 }
        )

        var selectedLocations: [Location] = []
        var tapError: Error?

        var sut = CurrentLocationButton(locationManager: manager) { location in
            selectedLocations.append(location)
        }
        sut.didAppear = { view in
            do {
                try view.inspect().find(ViewType.Button.self).tap()
            } catch {
                tapError = error
            }
        }

        ViewHosting.host(view: sut)
        if let tapError {
            ViewHosting.expel()
            throw tapError
        }

        #expect(permissionRequestCount == 1)

        // Dismiss the button before authorization changes.
        ViewHosting.expel()
        manager.authorizationStatus = .authorizedWhenInUse
        await drainMainActor()

        #expect(locationRequestCount == 0)
        #expect(selectedLocations.isEmpty)
    }
}
