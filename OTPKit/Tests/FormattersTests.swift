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
@testable import OTPKit

@Suite("Formatters Tests")
struct FormattersTests {

    @Test("US locale formats short distances in feet and longer distances in miles")
    func usLocaleUsesImperialUnits() {
        let usLocale = Locale(identifier: "en_US")
        #expect(usLocale.measurementSystem == .us)

        let formatters = Formatters(locale: usLocale)
        #expect(formatters.formatDistance(100) == "328 ft")
        #expect(formatters.formatDistance(805) == "0.5 mi")
        #expect(formatters.formatDistance(1609) == "1 mi")
    }

    @Test("UK locale uses imperial feet and miles rather than falling back to metric")
    func ukLocaleUsesImperialUnits() {
        let ukLocale = Locale(identifier: "en_GB")
        #expect(ukLocale.measurementSystem == .uk)

        let formatters = Formatters(locale: ukLocale)
        #expect(formatters.formatDistance(100) == "328 ft")
        #expect(formatters.formatDistance(805) == "0.5 mi")
        #expect(formatters.formatDistance(1609) == "1 mi")
    }

    private func normalizedSpaces(_ string: String) -> String {
        string.components(separatedBy: .whitespaces).joined(separator: " ")
    }

    @Test("Metric locale formats short distances in meters and longer distances in kilometers with locale decimal separator")
    func metricLocaleUsesMetersAndKilometers() {
        let frLocale = Locale(identifier: "fr_FR")
        #expect(frLocale.measurementSystem == .metric)

        let formatters = Formatters(locale: frLocale)
        #expect(normalizedSpaces(formatters.formatDistance(100)) == "100 m")
        #expect(normalizedSpaces(formatters.formatDistance(1500)) == "1,5 km")
    }

    @Test("spokenDuration writes out the units formatTimeDuration abbreviates")
    func spokenDurationWritesUnitsOut() {
        let formatters = Formatters(locale: Locale(identifier: "en_US"))
        #expect(formatters.formatTimeDuration(1260) == "21m")
        #expect(formatters.spokenDuration(60) == "1 minute")
        #expect(formatters.spokenDuration(1260) == "21 minutes")
        #expect(formatters.spokenDuration(3900) == "1 hour, 5 minutes")
    }

    @Test("spokenDuration follows the locale")
    func spokenDurationIsLocalized() {
        let formatters = Formatters(locale: Locale(identifier: "es_ES"))
        #expect(formatters.spokenDuration(1260) == "21 minutos")
        #expect(formatters.spokenDuration(3900) == "1 hora y 5 minutos")
    }

    @Test("formatCountdown never displays less than one minute")
    func formatCountdownFloorsAtOneMinute() {
        let formatters = Formatters(locale: Locale(identifier: "en_US"))
        #expect(formatters.formatTimeDuration(60) == "1m")
        #expect(Formatters.formatCountdown(0) == Formatters.formatTimeDuration(60))
        #expect(Formatters.formatCountdown(25) == Formatters.formatTimeDuration(60))
        #expect(Formatters.formatCountdown(180) == Formatters.formatTimeDuration(180))
    }

    @Test("Cached measurement formatters update unit symbols and decimal separators when the locale changes at runtime")
    func cachedMeasurementFormattersFollowRuntimeLocaleChanges() {
        var currentLocale = Locale(identifier: "en_US")
        let formatters = Formatters(localeProvider: { currentLocale })

        #expect(formatters.formatDistance(100) == "328 ft")
        #expect(formatters.formatDistance(805) == "0.5 mi")

        // Switch language to French while keeping US imperial units: unit symbol must update from "ft" to "pi"
        // while keeping 0 decimal places on feet and 1 decimal place on miles.
        currentLocale = Locale(identifier: "fr_US")
        #expect(currentLocale.measurementSystem == .us)
        #expect(normalizedSpaces(formatters.formatDistance(100)) == "328 pi")
        let frUSDecimal = currentLocale.decimalSeparator ?? "."
        #expect(normalizedSpaces(formatters.formatDistance(805)) == "0\(frUSDecimal)5 mi")

        // Switch to metric French: units and decimal separator must follow the new locale.
        currentLocale = Locale(identifier: "fr_FR")
        #expect(normalizedSpaces(formatters.formatDistance(100)) == "100 m")
        #expect(normalizedSpaces(formatters.formatDistance(1500)) == "1,5 km")

        // Switch back to UK imperial English: cached formatters must return to "ft" / "0.5 mi".
        currentLocale = Locale(identifier: "en_GB")
        #expect(formatters.formatDistance(100) == "328 ft")
        #expect(formatters.formatDistance(805) == "0.5 mi")
    }
}
