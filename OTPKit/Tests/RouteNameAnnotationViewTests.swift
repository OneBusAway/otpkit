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
import UIKit
@testable import OTPKit

@Suite("RouteNameAnnotationView Tests")
@MainActor
struct RouteNameAnnotationViewTests {

    @Test("configure resizes bounds without clobbering MapKit's placed center")
    func configurePreservesPlacedCenter() {
        let view = RouteNameAnnotationView(annotation: nil, reuseIdentifier: "RouteNameAnnotation")
        let placedCenter = CGPoint(x: 240, y: 410)
        view.center = placedCenter

        view.configure(routeName: "1", backgroundColor: .systemBlue, textColor: .white)
        let shortWidth = view.bounds.width
        #expect(view.center == placedCenter)
        #expect(view.bounds.height == 20)
        #expect(shortWidth >= 24)
        #expect(view.centerOffset == .zero)

        // Reconfiguring on reuse with a wider route name must grow bounds around the same center.
        view.configure(routeName: "RapidRide C Line", backgroundColor: .systemRed, textColor: .white)
        #expect(view.center == placedCenter)
        #expect(view.bounds.height == 20)
        #expect(view.bounds.width > shortWidth)
        #expect(view.centerOffset == .zero)
    }
}
