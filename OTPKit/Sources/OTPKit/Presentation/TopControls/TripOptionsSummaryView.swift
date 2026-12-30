//
//  TripOptionsSummaryView.swift
//  OTPKit
//
//  Created by Aaron Brethorst on 11/19/25.
//

import SwiftUI

/// Displays a horizontal row of pill-shaped buttons showing selected trip options
/// that differ from defaults, similar to Apple Maps.
struct TripOptionsSummaryView: View {
    @EnvironmentObject var tripPlannerVM: TripPlannerViewModel

    /// Action to perform when an option pill is tapped
    var onTapOption: () -> Void

    // MARK: - Static Date Formatters

    /// Formatter for date and time (e.g., "Jan 15, 3:30 PM"), ordered and punctuated per the user's locale
    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMdjmm")
        return formatter
    }()

    static let pillIconFont: Font = .subheadline
    static let pillLabelFont: Font = .subheadline.weight(.medium)
    static let barMinHeight: CGFloat = 44

    /// Formatter for time only, respects user's locale
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        let options = activeOptions

        if !options.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options) { option in
                        OptionPillButton(
                            icon: option.icon,
                            text: option.text,
                            action: onTapOption
                        )
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(minHeight: Self.barMinHeight)
        }
    }

    /// Returns array of active (non-default) options to display
    private var activeOptions: [OptionSummary] {
        var summaries: [OptionSummary] = []

        // Time Preference
        if tripPlannerVM.timePreference != .leaveNow {
            let timeText = formatTimePreference()
            summaries.append(OptionSummary(
                id: "time",
                icon: tripPlannerVM.timePreference.iconName,
                text: timeText
            ))
        }

        // Wheelchair Accessible
        if tripPlannerVM.isWheelchairAccessible {
            summaries.append(OptionSummary(
                id: "wheelchair",
                icon: "figure.roll",
                text: OTPLoc("advanced_options.wheelchair_accessible", comment: "Pill shown when wheelchair routing is on")
            ))
        }

        // Route Preference
        if tripPlannerVM.routePreference != .fastestTrip {
            summaries.append(OptionSummary(
                id: "route",
                icon: tripPlannerVM.routePreference.iconName,
                text: tripPlannerVM.routePreference.title
            ))
        }

        // Walking Distance
        if tripPlannerVM.maxWalkingDistance != .oneMile {
            summaries.append(OptionSummary(
                id: "walking",
                icon: "figure.walk",
                text: formatWalkingDistance()
            ))
        }

        return summaries
    }

    /// Formats the time preference for display
    private func formatTimePreference() -> String {
        let preference = tripPlannerVM.timePreference
        guard let date = tripPlannerVM.departureDate, let time = tripPlannerVM.departureTime else {
            return preference.title
        }

        switch preference {
        case .leaveNow:
            return preference.title
        case .departAt:
            return OTPLoc("trip_options.depart_at_time", comment: "Departure time pill",
                          formatTime(date: date, time: time))
        case .arriveBy:
            return OTPLoc("trip_options.arrive_by_time", comment: "Arrival time pill",
                          formatTime(date: date, time: time))
        }
    }

    /// Formats date and time into readable string
    private func formatTime(date: Date, time: Date) -> String {
        Self.formatTime(date: date, time: time)
    }

    /// Formats the selected date and wall clock time without allowing a local spring-forward
    /// DST gap to shift the displayed time away from the separate date/time sent to OTP.
    static func formatTime(
        date: Date,
        time: Date,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let isDefault = calendar == .current && locale == .current
        let timeText = formatTimeOnly(time, calendar: calendar, locale: locale, useCached: isDefault)

        // Check today/tomorrow against the chosen date directly so a midnight DST gap cannot shift days.
        if calendar.isDateInToday(date) {
            return timeText
        }
        if calendar.isDateInTomorrow(date) {
            return OTPLoc("trip_options.tomorrow_time", comment: "A time occurring tomorrow", timeText)
        }

        let dateComponents = calendar.dateComponents([.year, .month, .day], from: date)
        let timeComponents = calendar.dateComponents([.hour, .minute], from: time)
        var combined = DateComponents()
        combined.year = dateComponents.year
        combined.month = dateComponents.month
        combined.day = dateComponents.day
        combined.hour = timeComponents.hour
        combined.minute = timeComponents.minute

        if let localDate = calendar.date(from: combined),
           calendar.component(.hour, from: localDate) == timeComponents.hour,
           calendar.component(.minute, from: localDate) == timeComponents.minute {
            let formatter = isDefault
                ? Self.dateTimeFormatter
                : Self.makeDateTimeFormatter(calendar: calendar, locale: locale)
            return formatter.string(from: localDate)
        }

        // The chosen wall time does not exist locally (spring-forward gap); format the raw
        // wall components in GMT so the summary agrees with the separate date/time API fields.
        var wallCalendar = Calendar(identifier: calendar.identifier)
        wallCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let wallDate = wallCalendar.date(from: combined) else {
            return timeText
        }
        return Self.makeDateTimeFormatter(calendar: wallCalendar, locale: locale).string(from: wallDate)
    }

    private static func makeDateTimeFormatter(calendar: Calendar, locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("MMMdjmm")
        return formatter
    }

    /// Formats time only, respects user's locale (e.g., "3:30 PM" or "15:30")
    private static func formatTimeOnly(
        _ time: Date,
        calendar: Calendar,
        locale: Locale,
        useCached: Bool
    ) -> String {
        if useCached {
            return Self.timeFormatter.string(from: time)
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.timeStyle = .short
        return formatter.string(from: time)
    }

    /// Formats walking distance for display
    private func formatWalkingDistance() -> String {
        OTPLoc("trip_options.walk_distance",
               comment: "Max walking distance pill, e.g. \"1 mile walk\"",
               tripPlannerVM.maxWalkingDistance.title)
    }
}

/// Represents a single option summary
private struct OptionSummary: Identifiable {
    let id: String
    let icon: String
    let text: String
}

/// A pill-shaped button for displaying an option
private struct OptionPillButton: View {
    let icon: String
    let text: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(TripOptionsSummaryView.pillIconFont)
                Text(text)
                    .font(TripOptionsSummaryView.pillLabelFont)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

#Preview("With Options") {
    @Previewable @StateObject var viewModel = PreviewHelpers.mockTripPlannerViewModel()

    VStack(spacing: 20) {
        TripOptionsSummaryView(onTapOption: {
            print("Option tapped")
        })
        .environmentObject(viewModel)
        .onAppear {
            viewModel.timePreference = .arriveBy
            viewModel.departureDate = Date()
            viewModel.departureTime = Date()
            viewModel.isWheelchairAccessible = true
            viewModel.routePreference = .fewestTransfers
        }

        Spacer()
    }
    .background(Color(.systemGroupedBackground))
}

#Preview("No Options (Hidden)") {
    @Previewable @StateObject var viewModel = PreviewHelpers.mockTripPlannerViewModel()

    VStack(spacing: 20) {
        TripOptionsSummaryView(onTapOption: {
            print("Option tapped")
        })
        .environmentObject(viewModel)

        Text("Summary view should be hidden when all options are at defaults")
            .foregroundStyle(.secondary)

        Spacer()
    }
    .background(Color(.systemGroupedBackground))
}
