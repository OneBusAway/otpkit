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

@Suite("MKMapViewAdapter Tests")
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

    @Test("OTPMapView does not invoke onMapReady a second time when reappearing")
    func otpMapViewDoesNotDuplicateCoordinatorOnReappear() async {
        final class HostModel: ObservableObject {
            @Published var tab = 0
        }

        struct TabHost: View {
            @ObservedObject var model: HostModel
            let region: MKCoordinateRegion
            let onReady: (MapCoordinator) -> Void

            var body: some View {
                TabView(selection: $model.tab) {
                    OTPMapView(initialRegion: region, onMapReady: onReady)
                        .tag(0)
                    Text("Other")
                        .tag(1)
                }
            }
        }

        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 47.6062, longitude: -122.3321),
            span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
        )
        let model = HostModel()
        var readyCount = 0

        defer { ViewHosting.expel() }

        await withCheckedContinuation { continuation in
            var hasResumed = false
            ViewHosting.host(
                view: TabHost(model: model, region: region) { _ in
                    readyCount += 1
                }
                .onAppear {
                    guard !hasResumed else { return }
                    hasResumed = true
                    DispatchQueue.main.async {
                        model.tab = 1
                        DispatchQueue.main.async {
                            model.tab = 0
                            DispatchQueue.main.async {
                                continuation.resume()
                            }
                        }
                    }
                }
            )
        }

        #expect(readyCount == 1)
    }
}
