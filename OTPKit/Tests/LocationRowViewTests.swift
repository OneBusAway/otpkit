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
import SwiftUI
import ViewInspector
@testable import OTPKit

@Suite("LocationRowView Tests")
@MainActor
struct LocationRowViewTests {

    @Test("Renders location title and subtitle on separate lines when subtitle is non-empty")
    func rendersTitleAndSubtitleWhenSubtitleIsNonEmpty() throws {
        let location = Location(
            title: "Space Needle",
            subTitle: "400 Broad St, Seattle, WA",
            latitude: 47.6205,
            longitude: -122.3493
        )
        let view = LocationRowView(location: location, showHeart: true)

        let texts = try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
        #expect(texts == ["Space Needle", "400 Broad St, Seattle, WA"])
    }

    @Test("Omits the subtitle text when location.subTitle is empty")
    func omitsSubtitleTextWhenSubtitleIsEmpty() throws {
        let location = Location(
            title: "Space Needle",
            subTitle: "",
            latitude: 47.6205,
            longitude: -122.3493
        )
        let view = LocationRowView(location: location, showClock: true)

        let texts = try view.inspect().findAll(ViewType.Text.self).map { try $0.string() }
        #expect(texts == ["Space Needle"])
    }

    @Test("Applies semantic Dynamic Type fonts to icons and text across row variants", arguments: [
        (false, false, "mappin.circle.fill"),
        (true, false, "heart.fill"),
        (false, true, "clock.fill")
    ])
    func usesDynamicTypeFonts(showHeart: Bool, showClock: Bool, expectedIcon: String) throws {
        let location = Location(
            title: "Space Needle",
            subTitle: "400 Broad St, Seattle, WA",
            latitude: 47.6205,
            longitude: -122.3493
        )
        let view = LocationRowView(location: location, showHeart: showHeart, showClock: showClock)

        let inspected = try view.inspect()
        let images = inspected.findAll(ViewType.Image.self)
        try #require(images.count == 2)
        #expect(try images[0].actualImage().name() == expectedIcon)
        #expect(try images[0].font() == .title3)
        #expect(try images[1].actualImage().name() == "chevron.right")
        #expect(try images[1].font() == .subheadline.weight(.medium))

        let texts = inspected.findAll(ViewType.Text.self)
        try #require(texts.count == 2)
        #expect(try texts[0].attributes().font() == .headline)
        #expect(try texts[0].attributes().fontWeight() == .semibold)
        #expect(try texts[1].attributes().font() == .subheadline)
    }
}
