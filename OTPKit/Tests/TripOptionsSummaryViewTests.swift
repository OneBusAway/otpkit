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

import Foundation
import SwiftUI
import Testing
import ViewInspector
@testable import OTPKit

@Suite("TripOptionsSummaryView formatting")
struct TripOptionsSummaryViewTests {
    @Test("Spring-forward DST gap preserves the selected wall time to match API parameters")
    func springForwardWallTimeMatchesSelection() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let locale = Locale(identifier: "en_US")

        // Valid 02:30 chosen on the day before US Pacific spring-forward.
        let normalTime = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 2, minute: 30)))
        // Spring-forward date where 02:00-02:59 does not exist locally.
        let springForwardDate = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12, minute: 0)))

        let formatted = TripOptionsSummaryView.formatTime(
            date: springForwardDate,
            time: normalTime,
            calendar: calendar,
            locale: locale
        )

        #expect(formatted.contains("Mar 8"))
        #expect(formatted.contains("2:30"))
        #expect(!formatted.contains("3:30"))
    }

    @Test("Normal date formats selected date and time cleanly")
    func normalDateFormatting() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let locale = Locale(identifier: "en_US")

        let normalTime = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 14, minute: 15)))
        let normalDate = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 9, minute: 0)))

        let formatted = TripOptionsSummaryView.formatTime(
            date: normalDate,
            time: normalTime,
            calendar: calendar,
            locale: locale
        )

        #expect(formatted.contains("Mar 10"))
        #expect(formatted.contains("2:15"))
    }

    @Test("Option chips apply semantic Dynamic Type fonts and a flexible minimum bar height")
    @MainActor
    func optionChipsUseDynamicType() throws {
        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(),
            apiService: TestFixtures.MockAPIService(),
            mapCoordinator: MapCoordinator(mapProvider: MockMapProvider()),
            notificationCenter: NotificationCenter(),
            saveTripOptionsHandler: { _ in }
        )
        viewModel.timePreference = .leaveNow
        viewModel.maxWalkingDistance = .oneMile
        viewModel.isWheelchairAccessible = true
        viewModel.routePreference = .fewestTransfers

        let inspected = try TripOptionsSummaryView(onTapOption: {})
            .environmentObject(viewModel)
            .inspect()

        let scrollView = try inspected.find(ViewType.ScrollView.self)
        let frame = try scrollView.flexFrame()
        #expect(frame.minHeight == 44)
        #expect(frame.maxHeight.isNaN)

        let images = scrollView.findAll(ViewType.Image.self)
        try #require(images.count == 2)
        for image in images {
            #expect(try image.font() == .subheadline)
        }

        let texts = scrollView.findAll(ViewType.Text.self)
        try #require(texts.count == 2)
        for text in texts {
            #expect(try text.attributes().font() == .subheadline.weight(.medium))
        }
    }
}
