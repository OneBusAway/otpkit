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

    @Test("Updates label foreground and stroke colors when userInterfaceStyle changes between light and dark")
    func updatesLabelColorsOnUserInterfaceStyleChange() throws {
        let view = IntermediateStopAnnotationView(annotation: nil, reuseIdentifier: "IntermediateStopAnnotation")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        window.overrideUserInterfaceStyle = .light
        window.addSubview(view)
        view.configure(title: "Westlake Station", borderColor: .systemBlue)
        window.layoutIfNeeded()

        let lightAttributes = try #require(view.label.attributedText?.attributes(at: 0, effectiveRange: nil))
        let lightForeground = try #require(lightAttributes[.foregroundColor] as? UIColor)
        let lightStroke = try #require(lightAttributes[.strokeColor] as? UIColor)
        #expect(lightForeground == UIColor.black.withAlphaComponent(0.9))
        #expect(lightStroke == UIColor.white)
        #expect(view.dotView.layer.borderColor == UIColor.systemBlue.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).cgColor)

        window.overrideUserInterfaceStyle = .dark
        window.layoutIfNeeded()

        let darkAttributes = try #require(view.label.attributedText?.attributes(at: 0, effectiveRange: nil))
        let darkForeground = try #require(darkAttributes[.foregroundColor] as? UIColor)
        let darkStroke = try #require(darkAttributes[.strokeColor] as? UIColor)
        #expect(darkForeground == UIColor.white.withAlphaComponent(0.9))
        #expect(darkStroke == UIColor.black)
        #expect(view.dotView.layer.borderColor == UIColor.systemBlue.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).cgColor)
    }

    @Test("Re-resolves dynamic borderColor when accessibilityContrast changes between normal and high")
    func updatesBorderColorOnAccessibilityContrastChange() throws {
        let view = IntermediateStopAnnotationView(annotation: nil, reuseIdentifier: "IntermediateStopAnnotation")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        window.overrideUserInterfaceStyle = .light
        window.traitOverrides.accessibilityContrast = .normal
        window.addSubview(view)
        view.configure(title: "Westlake Station", borderColor: .systemBlue)
        window.layoutIfNeeded()

        let normalTraits = UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceStyle: .light),
            UITraitCollection(accessibilityContrast: .normal)
        ])
        let highContrastTraits = UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceStyle: .light),
            UITraitCollection(accessibilityContrast: .high)
        ])
        let normalColor = UIColor.systemBlue.resolvedColor(with: normalTraits).cgColor
        let highContrastColor = UIColor.systemBlue.resolvedColor(with: highContrastTraits).cgColor
        try #require(normalColor != highContrastColor)

        #expect(view.dotView.layer.borderColor == normalColor)

        window.traitOverrides.accessibilityContrast = .high
        window.layoutIfNeeded()

        #expect(view.dotView.layer.borderColor == highContrastColor)
    }
}
