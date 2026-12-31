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

import MapKit
import SwiftUI
import Testing
import UIKit
import ViewInspector
@testable import OTPKit

@Suite("MKMapViewAdapter Tests", .serialized)
@MainActor
struct MKMapViewAdapterTests {

    private final class StubMapViewDelegate: NSObject, MKMapViewDelegate {}

    @Test("deinit removes the tap gesture recognizer installed on the MKMapView")
    func deinitRemovesInstalledTapGestureRecognizer() {
        let mapView = MKMapView()
        let initialCount = mapView.gestureRecognizers?.count ?? 0

        for _ in 0..<3 {
            autoreleasepool {
                let adapter = MKMapViewAdapter(mapView: mapView)
                withExtendedLifetime(adapter) {
                    #expect((mapView.gestureRecognizers?.count ?? 0) == initialCount + 1)
                }
            }
            #expect((mapView.gestureRecognizers?.count ?? 0) == initialCount)
        }
    }

    @Test("deinit preserves a host MKMapViewDelegate installed before the adapter is released")
    func deinitPreservesHostDelegate() {
        let mapView = MKMapView()
        let hostDelegate = StubMapViewDelegate()

        autoreleasepool {
            let adapter = MKMapViewAdapter(mapView: mapView)
            #expect(mapView.delegate === adapter)
            mapView.delegate = hostDelegate
        }

        #expect(mapView.delegate === hostDelegate)
    }

    @Test("deinit leaves mapView.delegate nil when no replacement delegate was installed")
    func deinitClearsOwnDelegate() {
        let mapView = MKMapView()

        autoreleasepool {
            let adapter = MKMapViewAdapter(mapView: mapView)
            #expect(mapView.delegate === adapter)
        }

        #expect(mapView.delegate == nil)
    }

    @Test("OTPMapView invokes onMapReady once on initial mount")
    func otpMapViewInvokesOnMapReadyOnceOnMount() async {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 47.6062, longitude: -122.3321),
            span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
        )

        var readyCoordinators: [MapCoordinator] = []
        let view = OTPMapView(initialRegion: region) { coordinator in
            readyCoordinators.append(coordinator)
        }

        defer { ViewHosting.expel() }

        await withCheckedContinuation { continuation in
            var hasResumed = false
            ViewHosting.host(
                view: view.onAppear {
                    guard !hasResumed else { return }
                    hasResumed = true
                    // Drain main queue so MKMapViewRepresentable's DispatchQueue.main.async
                    // adapter assignment and SwiftUI's resulting state update run.
                    DispatchQueue.main.async {
                        DispatchQueue.main.async {
                            continuation.resume()
                        }
                    }
                }
            )
        }

        #expect(readyCoordinators.count == 1)
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool,
        maxTurns: Int = 500,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        var turns = 0
        while !condition() {
            if turns >= maxTurns {
                Issue.record("Condition not met after \(maxTurns) main-queue turns", sourceLocation: sourceLocation)
                return
            }
            turns += 1
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async {
                    continuation.resume()
                }
            }
        }
    }

    @Test("OTPMapView does not invoke onMapReady a second time when reappearing")
    func otpMapViewDoesNotDuplicateCoordinatorOnReappear() async {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 47.6062, longitude: -122.3321),
            span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
        )
        var readyCount = 0
        var appearCount = 0
        var disappearCount = 0

        let mapHost = UIHostingController(
            rootView: OTPMapView(initialRegion: region) { _ in
                readyCount += 1
            }
            .onAppear { appearCount += 1 }
            .onDisappear { disappearCount += 1 }
        )
        let otherViewController = UIViewController()

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = mapHost
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        // 1. Wait for initial mount and verify onMapReady fired once before detaching.
        await waitUntil { appearCount == 1 && readyCount == 1 }
        #expect(appearCount == 1)
        #expect(disappearCount == 0)
        #expect(readyCount == 1)

        // 2. Replace the root view controller (keeping mapHost alive) and wait for real disappear.
        window.rootViewController = otherViewController
        window.layoutIfNeeded()
        await waitUntil { disappearCount == 1 }
        #expect(disappearCount == 1)

        // 3. Re-attach the same mapHost and wait for real second appear.
        window.rootViewController = mapHost
        window.layoutIfNeeded()
        await waitUntil { appearCount == 2 }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }

        // 4. Confirm the reappear occurred without invoking onMapReady a second time.
        #expect(appearCount == 2)
        #expect(disappearCount == 1)
        #expect(readyCount == 1)
    }
}
