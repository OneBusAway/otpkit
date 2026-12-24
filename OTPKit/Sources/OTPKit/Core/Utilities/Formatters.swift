//
//  Formatters.swift
//  OTPKit
//
//  Created by Aaron Brethorst on 8/5/24.
//

import SwiftUI

/// Reusable, commonly-used formatters for dates, durations, and distance.
class Formatters {
    private static let shared = Formatters()

    /// Resolves the active locale on demand. When `nil`, `Formatters.shared` uses
    /// `.autoupdatingCurrent` for formatters that retain it (`DateFormatter`,
    /// `DateComponentsFormatter`) and rebuilds the cached `MeasurementFormatter`s
    /// whenever `Locale.current` changes — `MeasurementFormatter` snapshots
    /// `.autoupdatingCurrent` to a fixed locale on assignment rather than tracking
    /// runtime locale changes. Tests can inject a fixed `Locale` or mutable provider
    /// without touching shared state.
    private let localeProvider: (() -> Locale)?

    init(locale: Locale? = nil) {
        self.localeProvider = locale.map { fixed in { fixed } }
    }

    init(localeProvider: @escaping () -> Locale) {
        self.localeProvider = localeProvider
    }

    // MARK: - Duration Formatting

    private lazy var durationFormatter = makeDurationFormatter(unitsStyle: .abbreviated)

    /// Units written out, for VoiceOver: the abbreviated "4m" can be read as meters.
    private lazy var spokenDurationFormatter = makeDurationFormatter(unitsStyle: .full)

    private func makeDurationFormatter(unitsStyle: DateComponentsFormatter.UnitsStyle) -> DateComponentsFormatter {
        let formatter = DateComponentsFormatter()
        if let localeProvider {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = localeProvider()
            formatter.calendar = calendar
        } else {
            formatter.calendar = .autoupdatingCurrent
        }
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = unitsStyle
        formatter.zeroFormattingBehavior = .dropAll
        return formatter
    }

    func formatTimeDuration(_ duration: Int) -> String {
        let components = DateComponents(second: duration)
        return durationFormatter.string(from: components) ?? "?"
    }

    static func formatTimeDuration(_ duration: Int) -> String {
        shared.formatTimeDuration(duration)
    }

    /// The same duration as `formatTimeDuration`, with its units written out:
    /// "21 minutes" for "21m", "1 hour, 5 minutes" for "1h 5m".
    func spokenDuration(_ duration: Int) -> String {
        let components = DateComponents(second: duration)
        return spokenDurationFormatter.string(from: components) ?? "?"
    }

    static func spokenDuration(_ duration: Int) -> String {
        shared.spokenDuration(duration)
    }

    /// Formats a countdown for display, never showing less than one minute —
    /// "0s" is an answer no rider wants from a transit app.
    static func formatCountdown(_ seconds: TimeInterval) -> String {
        formatTimeDuration(max(60, Int(seconds)))
    }

    // MARK: - Distance Formatting

    private var cachedDistanceLocale: Locale?
    private var cachedFeetFormatter: MeasurementFormatter?
    private var cachedMilesFormatter: MeasurementFormatter?

    private func makeMeasurementFormatter(locale: Locale, maximumFractionDigits: Int) -> MeasurementFormatter {
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitStyle = .medium
        formatter.unitOptions = .providedUnit

        let numberFormatter = NumberFormatter()
        numberFormatter.locale = locale
        numberFormatter.maximumFractionDigits = maximumFractionDigits
        formatter.numberFormatter = numberFormatter

        return formatter
    }

    private func distanceFormatters(for locale: Locale) -> (feet: MeasurementFormatter, miles: MeasurementFormatter) {
        if cachedDistanceLocale == locale,
           let feet = cachedFeetFormatter,
           let miles = cachedMilesFormatter {
            return (feet, miles)
        }

        // Rebuild rather than mutating `formatter.locale` in place, which resets
        // `MeasurementFormatter.numberFormatter` back to default fraction digits on iOS.
        let feet = makeMeasurementFormatter(locale: locale, maximumFractionDigits: 0)
        let miles = makeMeasurementFormatter(locale: locale, maximumFractionDigits: 1)
        cachedDistanceLocale = locale
        cachedFeetFormatter = feet
        cachedMilesFormatter = miles
        return (feet, miles)
    }

    func formatDistance(_ distance: Int) -> String {
        let activeLocale = localeProvider?() ?? .current
        let formatters = distanceFormatters(for: activeLocale)
        let meters = Double(distance)

        // Check if locale uses imperial (US, UK, etc.)
        if activeLocale.measurementSystem == .us || activeLocale.measurementSystem == .uk {
            let feet = meters * 3.28084

            // Use feet for distances under 0.1 miles (~528 feet)
            if feet < 528.0 {
                let measurement = Measurement(value: feet, unit: UnitLength.feet)
                return formatters.feet.string(from: measurement)
            } else {
                let miles = meters * 0.000621371
                let measurement = Measurement(value: miles, unit: UnitLength.miles)
                return formatters.miles.string(from: measurement)
            }
        }

        // Metric: use meters or kilometers
        if meters < 1000 {
            let measurement = Measurement(value: meters, unit: UnitLength.meters)
            return formatters.feet.string(from: measurement)  // No decimals
        } else {
            let km = meters / 1000
            let measurement = Measurement(value: km, unit: UnitLength.kilometers)
            return formatters.miles.string(from: measurement)  // 1 decimal
        }
    }

    static func formatDistance(_ distance: Int) -> String {
        shared.formatDistance(distance)
    }

    // MARK: - Time Formatting

    /// Built once: `DateFormatter` construction costs ~65x a reuse, and this runs per
    /// itinerary row and per transit leg while scrolling.
    ///
    /// Because it is built once and never rebuilt, the device settings are wired up as
    /// `autoupdatingCurrent`. A plain `DateFormatter` captures `Locale.current` and friends at
    /// init, so a rider who switches region or 24-hour time — or crosses a time zone — would
    /// keep seeing arrival times in the old format and offset until the app relaunched.
    private lazy var timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        // Order matters: assigning `locale` resets `calendar`, so set it first.
        formatter.locale = .autoupdatingCurrent
        formatter.calendar = .autoupdatingCurrent
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    static func formatDateToTime(_ date: Date) -> String {
        shared.timeFormatter.string(from: date)
    }

    /// The day a trip runs, "Thu, Dec 24", by default in the zone `formatDateToTime` uses.
    /// A trip that ends after midnight names both days, Thursday's and Friday's, so its
    /// later times aren't read as the first day's. Built per call from the settings of the
    /// moment, with the locale's own calendar, so an injected locale brings its calendar along.
    func formatTripDates(from start: Date, to end: Date, in timeZone: TimeZone = .autoupdatingCurrent) -> String {
        let locale = localeProvider?() ?? .current
        let formatter = DateIntervalFormatter()
        formatter.locale = locale
        formatter.calendar = locale.calendar
        formatter.timeZone = timeZone
        formatter.dateTemplate = "EEEMMMd"
        return formatter.string(from: start, to: max(start, end))
    }

    static func formatTripDates(from start: Date, to end: Date) -> String {
        shared.formatTripDates(from: start, to: end)
    }

    // MARK: - Step Numbers

    /// "3", in the digits of the times and durations beside it: "٣" in Arabic (Saudi Arabia).
    func formatStepNumber(_ number: Int) -> String {
        number.formatted(.number.locale(localeProvider?() ?? .autoupdatingCurrent))
    }

    static func formatStepNumber(_ number: Int) -> String {
        shared.formatStepNumber(number)
    }
}
