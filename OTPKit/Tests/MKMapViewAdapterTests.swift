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
import Testing
import UIKit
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
}
