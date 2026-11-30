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
import CoreLocation
@testable import OTPKit

@Suite("LocationManager Tests")
@MainActor
struct LocationManagerTests {

    private static let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)

    /// For tests that hold a request open and deliver the fix by hand. The timeout is wall-clock,
    /// and CI has stalled the main actor for over a minute, so a short timeout can resolve a
    /// waiter with nil before the test delivers its fix.
    private static let neverTimesOut: TimeInterval = 3600

    private func makeCLLocation(
        lat: Double,
        lon: Double,
        age: TimeInterval = 0,
        horizontalAccuracy: CLLocationAccuracy = 10
    ) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            altitude: 0,
            horizontalAccuracy: horizontalAccuracy,
            verticalAccuracy: 10,
            timestamp: Self.referenceDate.addingTimeInterval(-age)
        )
    }

    private func waitForPendingRequests(_ count: Int, on manager: LocationManager) async {
        while manager.pendingRequestCount < count {
            await Task.yield()
        }
    }

    @Test("returns cached location without requesting when fix is fresh")
    func returnsFreshCachedLocation() async {
        var requestCount = 0
        let manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            now: { Self.referenceDate },
            requestLocationAction: { requestCount += 1 }
        )
        manager.currentLocation = makeCLLocation(lat: 47.6062, lon: -122.3321, age: 10)

        let result = await manager.getCurrentLocation()

        #expect(requestCount == 0)
        #expect(result?.latitude == 47.6062)
        #expect(result?.longitude == -122.3321)
    }

    @Test("requests a fresh fix when cached location is stale")
    func requestsFreshLocationWhenStale() async {
        var requestCount = 0
        let dummyCLManager = CLLocationManager()
        let freshFix = makeCLLocation(lat: 47.6205, lon: -122.3493, age: 0)

        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            now: { Self.referenceDate },
            requestLocationAction: {
                requestCount += 1
                manager.locationManager(dummyCLManager, didUpdateLocations: [freshFix])
            }
        )
        manager.currentLocation = makeCLLocation(lat: 47.6062, lon: -122.3321, age: 60)

        let result = await manager.getCurrentLocation()

        #expect(requestCount == 1)
        #expect(result?.latitude == 47.6205)
        #expect(result?.longitude == -122.3493)
        #expect(manager.currentLocation?.coordinate.latitude == 47.6205)
    }

    @Test("accepts a delivered fix from requestLocation even if its timestamp is older than maxLocationAge")
    func acceptsOlderFixDeliveredByRequestLocation() async {
        var requestCount = 0
        let dummyCLManager = CLLocationManager()
        let olderDeliveredFix = makeCLLocation(lat: 47.6205, lon: -122.3493, age: 45)

        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            now: { Self.referenceDate },
            requestLocationAction: {
                requestCount += 1
                manager.locationManager(dummyCLManager, didUpdateLocations: [olderDeliveredFix])
            }
        )
        manager.currentLocation = makeCLLocation(lat: 47.6062, lon: -122.3321, age: 120)

        let result = await manager.getCurrentLocation()

        #expect(requestCount == 1)
        #expect(result?.latitude == 47.6205)
        #expect(result?.longitude == -122.3493)
    }

    @Test("treats a future-timestamped cached location as stale")
    func treatsFutureTimestampAsStale() async {
        var requestCount = 0
        let dummyCLManager = CLLocationManager()
        let freshFix = makeCLLocation(lat: 47.6205, lon: -122.3493, age: 0)

        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            now: { Self.referenceDate },
            requestLocationAction: {
                requestCount += 1
                manager.locationManager(dummyCLManager, didUpdateLocations: [freshFix])
            }
        )
        manager.currentLocation = makeCLLocation(lat: 47.6062, lon: -122.3321, age: -5)

        let result = await manager.getCurrentLocation()

        #expect(requestCount == 1)
        #expect(result?.latitude == 47.6205)
    }

    @Test("treats cached location at exact maxLocationAge boundary as fresh and just past boundary as stale")
    func enforcesExactAgeBoundary() async {
        var requestCount = 0
        let dummyCLManager = CLLocationManager()
        let freshFix = makeCLLocation(lat: 47.6205, lon: -122.3493, age: 0)

        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            now: { Self.referenceDate },
            requestLocationAction: {
                requestCount += 1
                manager.locationManager(dummyCLManager, didUpdateLocations: [freshFix])
            }
        )

        manager.currentLocation = makeCLLocation(lat: 47.6062, lon: -122.3321, age: 30)
        let atBoundary = await manager.getCurrentLocation()
        #expect(requestCount == 0)
        #expect(atBoundary?.latitude == 47.6062)

        manager.currentLocation = makeCLLocation(lat: 47.6062, lon: -122.3321, age: 30.001)
        let pastBoundary = await manager.getCurrentLocation()
        #expect(requestCount == 1)
        #expect(pastBoundary?.latitude == 47.6205)
    }

    @Test("treats cached location with negative horizontalAccuracy as stale")
    func treatsNegativeHorizontalAccuracyAsStale() async {
        var requestCount = 0
        let dummyCLManager = CLLocationManager()
        let freshFix = makeCLLocation(lat: 47.6205, lon: -122.3493, age: 0)

        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            now: { Self.referenceDate },
            requestLocationAction: {
                requestCount += 1
                manager.locationManager(dummyCLManager, didUpdateLocations: [freshFix])
            }
        )
        manager.currentLocation = makeCLLocation(lat: 47.6062, lon: -122.3321, age: 1, horizontalAccuracy: -1)

        let result = await manager.getCurrentLocation()

        #expect(requestCount == 1)
        #expect(result?.latitude == 47.6205)
    }

    @Test("returns nil instead of stale cache when location request fails")
    func returnsNilOnFailureInsteadOfStaleCache() async {
        var requestCount = 0
        let dummyCLManager = CLLocationManager()

        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            now: { Self.referenceDate },
            requestLocationAction: {
                requestCount += 1
                manager.locationManager(dummyCLManager, didFailWithError: CLError(.locationUnknown))
            }
        )
        manager.currentLocation = makeCLLocation(lat: 47.6062, lon: -122.3321, age: 120)

        let result = await manager.getCurrentLocation()

        #expect(requestCount == 1)
        #expect(result == nil)
        #expect(manager.locationError != nil)
    }

    @Test("returns nil instead of stale cache on timeout and allows subsequent requests")
    func returnsNilOnTimeoutAndAllowsRetry() async {
        var requestCount = 0
        let dummyCLManager = CLLocationManager()
        let freshFix = makeCLLocation(lat: 47.6205, lon: -122.3493, age: 0)

        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            requestTimeout: 0.03,
            now: { Self.referenceDate },
            requestLocationAction: {
                requestCount += 1
                // First request never responds (simulates timeout); second succeeds.
                if requestCount == 2 {
                    manager.locationManager(dummyCLManager, didUpdateLocations: [freshFix])
                }
            }
        )
        manager.currentLocation = makeCLLocation(lat: 47.6062, lon: -122.3321, age: 120)

        let timedOutResult = await manager.getCurrentLocation()
        #expect(requestCount == 1)
        #expect(timedOutResult == nil)
        #expect(manager.pendingRequestCount == 0)

        let retryResult = await manager.getCurrentLocation()
        #expect(requestCount == 2)
        #expect(retryResult?.latitude == 47.6205)
    }

    @Test("coalesces concurrent callers into a single location request")
    func coalescesConcurrentCallers() async {
        var requestCount = 0
        let dummyCLManager = CLLocationManager()
        let freshFix = makeCLLocation(lat: 47.6205, lon: -122.3493, age: 0)

        let manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate },
            requestLocationAction: { requestCount += 1 }
        )

        let first = Task { await manager.getCurrentLocation() }
        let second = Task { await manager.getCurrentLocation() }

        await waitForPendingRequests(2, on: manager)

        #expect(requestCount == 1)

        manager.locationManager(dummyCLManager, didUpdateLocations: [freshFix])

        let firstResult = await first.value
        let secondResult = await second.value

        #expect(firstResult?.latitude == 47.6205)
        #expect(secondResult?.latitude == 47.6205)
    }

    @Test("pre-cancelled task returns nil without requesting a location")
    func preCancelledTaskDoesNotRequestLocation() async {
        var requestCount = 0
        let manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            now: { Self.referenceDate },
            requestLocationAction: { requestCount += 1 }
        )

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await manager.getCurrentLocation()
        }

        let result = await task.value

        #expect(result == nil)
        #expect(requestCount == 0)
    }

    @Test("cancelling an in-flight caller returns nil without breaking another concurrent caller")
    func cancellingOneCallerPreservesSiblingCaller() async {
        var requestCount = 0
        let dummyCLManager = CLLocationManager()
        let freshFix = makeCLLocation(lat: 47.6205, lon: -122.3493, age: 0)

        let manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            maxLocationAge: 30,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate },
            requestLocationAction: { requestCount += 1 }
        )

        let cancelledTask = Task { await manager.getCurrentLocation() }
        let survivingTask = Task { await manager.getCurrentLocation() }

        await waitForPendingRequests(2, on: manager)

        cancelledTask.cancel()
        let cancelledResult = await cancelledTask.value
        #expect(cancelledResult == nil)
        #expect(manager.pendingRequestCount == 1)
        #expect(requestCount == 1)

        manager.locationManager(dummyCLManager, didUpdateLocations: [freshFix])
        let survivingResult = await survivingTask.value
        #expect(survivingResult?.latitude == 47.6205)
    }

    @Test("unauthorized status returns nil without requesting a location", arguments: [
        CLAuthorizationStatus.notDetermined,
        CLAuthorizationStatus.denied,
        CLAuthorizationStatus.restricted
    ])
    func unauthorizedStatusReturnsNilWithoutRequest(status: CLAuthorizationStatus) async {
        var requestCount = 0
        let manager = LocationManager(
            authorizationStatus: status,
            maxLocationAge: 30,
            now: { Self.referenceDate },
            requestLocationAction: { requestCount += 1 }
        )

        let result = await manager.getCurrentLocation()

        #expect(result == nil)
        #expect(requestCount == 0)
    }
}
