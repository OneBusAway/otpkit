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
import ViewInspector
@testable import OTPKit

@Suite("SearchCompletionRow Dynamic Type")
@MainActor
struct SearchCompletionRowTests {
    private final class StubCompletion: MKLocalSearchCompletion {
        private let stubTitle: String
        private let stubSubtitle: String

        init(title: String, subtitle: String) {
            self.stubTitle = title
            self.stubSubtitle = subtitle
            super.init()
        }

        override var title: String { stubTitle }
        override var subtitle: String { stubSubtitle }
    }

    @Test("Applies semantic Dynamic Type fonts and renders full title and subtitle")
    func usesDynamicTypeAndRendersText() throws {
        let title = "Downtown Transit Center — Northbound Express Bay 4"
        let subtitle = "3rd Ave & Pike St, Seattle, WA"
        let view = SearchCompletionRow(completion: StubCompletion(title: title, subtitle: subtitle)) {}

        let inspected = try view.inspect()
        let texts = inspected.findAll(ViewType.Text.self)
        try #require(texts.count == 2)
        #expect(try texts.map { try $0.string() } == [title, subtitle])
        #expect(try texts[0].attributes().font() == .body.weight(.medium))
        #expect(try texts[1].attributes().font() == .subheadline)

        let images = inspected.findAll(ViewType.Image.self)
        try #require(images.count == 2)
        #expect(try images[0].font() == .title3)
        #expect(try images[1].font() == .caption)
    }

    @Test("Omits subtitle and keeps title Dynamic Type font when subtitle is empty")
    func omitsSubtitleWhenEmpty() throws {
        let title = "King Street Station"
        let view = SearchCompletionRow(completion: StubCompletion(title: title, subtitle: "")) {}

        let texts = try view.inspect().findAll(ViewType.Text.self)
        try #require(texts.count == 1)
        #expect(try texts[0].string() == title)
        #expect(try texts[0].attributes().font() == .body.weight(.medium))
    }
}
