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

@Suite("IntermediateStopAnnotationView Tests")
@MainActor
struct IntermediateStopAnnotationViewTests {

    @Test("updateLabelVisibility resizes bounds without clobbering MapKit's placed center")
    func updateLabelVisibilityPreservesCenter() {
        let view = IntermediateStopAnnotationView(annotation: nil, reuseIdentifier: "IntermediateStopAnnotation")
        view.configure(title: "24th Ave E & E McGraw St", borderColor: .orange)

        let placedCenter = CGPoint(x: 240, y: 410)
        view.center = placedCenter

        view.updateLabelVisibility(showLabel: false)
        #expect(view.center == placedCenter)
        #expect(view.bounds.size == CGSize(width: 10, height: 10))
        #expect(view.centerOffset == .zero)

        view.updateLabelVisibility(showLabel: true)
        #expect(view.center == placedCenter)
        #expect(view.bounds.width > 10)
        #expect(view.centerOffset.x > 0)
    }

    @Test("Toggling showLabel from false back to true vertically re-centers dotView beside label")
    func togglingShowLabelBackToTrueCentersDotVertically() {
        let view = IntermediateStopAnnotationView(annotation: nil, reuseIdentifier: "IntermediateStopAnnotation")
        view.configure(title: "24th Ave E & E McGraw St", borderColor: .orange)

        view.updateLabelVisibility(showLabel: false)
        #expect(view.dotView.frame == CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(view.label.isHidden == true)

        view.updateLabelVisibility(showLabel: true)
        #expect(view.label.isHidden == false)
        #expect(view.bounds.height > view.dotView.frame.height)
        #expect(view.dotView.frame.origin.y > 0)
        #expect(abs(view.dotView.frame.midY - view.bounds.midY) < 0.01)
        #expect(view.label.frame.minX > view.dotView.frame.maxX)
    }

    @Test("Reconfiguring a reused annotation view with nil or empty title clears stale label text")
    func reconfiguringWithNilOrEmptyTitleClearsStaleLabel() {
        let view = IntermediateStopAnnotationView(annotation: nil, reuseIdentifier: "IntermediateStopAnnotation")
        view.configure(title: "Westlake Station", borderColor: .blue)
        #expect(view.label.attributedText?.string == "Westlake Station")
        #expect(view.label.isHidden == false)
        #expect(view.centerOffset.x > 0)

        view.configure(title: nil, borderColor: .gray)
        #expect(view.label.attributedText == nil)
        #expect(view.label.isHidden == true)
        #expect(view.bounds.size == CGSize(width: 10, height: 10))
        #expect(view.centerOffset == .zero)

        view.configure(title: "Westlake Station", borderColor: .blue)
        view.configure(title: "", borderColor: .gray)
        #expect(view.label.attributedText == nil)
        #expect(view.label.isHidden == true)
        #expect(view.bounds.size == CGSize(width: 10, height: 10))
        #expect(view.centerOffset == .zero)
    }
}
