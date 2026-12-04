//
//  AdvancedOptionsSheet.swift
//  OTPKit
//
//  Created by Manu on 2025-08-17.
//

import SwiftUI
import MapKit

/// A bottom sheet that presents advanced options for trip planning
struct AdvancedOptionsSheet: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.otpTheme) private var theme
    @EnvironmentObject private var tripPlannerVM: TripPlannerViewModel

    @State private var draft = Draft()
    var didAppear: ((Self) -> Void)?

    var body: some View {
        NavigationStack {
            Form {
                departureTimeSection
                accessibilitySection
                routeOptimizationSection
                walkingDistanceSection
            }
            .navigationTitle(
                OTPLoc("bottom.advanced_options", comment: "Title of the trip options sheet")
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    cancelButton
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    doneButton
                }
            }
        }
        .onAppear {
            syncWithViewModel()
            didAppear?(self)
        }
    }
}

// MARK: - View Components

private extension AdvancedOptionsSheet {

    var departureTimeSection: some View {
        Section(OTPLoc("advanced_options.departure_time_title", comment: "Departure time section title")) {
            ForEach(TimePreference.allCases, id: \.self) { preference in
                OptionRowView(
                    iconName: preference.iconName,
                    title: preference.title,
                    description: preference.description,
                    isSelected: draft.timePreference == preference
                ) {
                    draft.timePreference = preference
                }
            }

            if draft.timePreference.requiresTimeSelection {
                TimeSelectionView(
                    selectedDate: $draft.departureDate,
                    selectedTime: $draft.departureTime
                )
            }
        }
    }

    var accessibilitySection: some View {
        Section {
            HStack {
                Image(systemName: "figure.roll")
                    .foregroundColor(theme.primaryColor)
                    .frame(width: 24)

                Text(OTPLoc("advanced_options.wheelchair_accessible", comment: "Wheelchair accessible toggle label"))

                Spacer()

                Toggle("", isOn: $draft.isWheelchairAccessible)
                    .labelsHidden()
                    .tint(theme.primaryColor)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                OTPLoc("advanced_options.wheelchair_accessible_label",
                       comment: "Accessibility label for wheelchair toggle")
            )
            .accessibilityHint(
                OTPLoc("advanced_options.wheelchair_toggle_hint",
                       comment: "Accessibility hint for wheelchair toggle")
            )
        } footer: {
            Text(
                OTPLoc("advanced_options.wheelchair_footer",
                       comment: "Footer text explaining wheelchair accessibility")
            )
        }
    }

    var routeOptimizationSection: some View {
        Section(OTPLoc("advanced_options.route_optimization_title", comment: "Route optimization section title")) {
            ForEach(RoutePreference.allCases, id: \.self) { preference in
                OptionRowView(
                    iconName: preference.iconName,
                    title: preference.title,
                    description: preference.description,
                    isSelected: draft.routePreference == preference
                ) {
                    draft.routePreference = preference
                }
            }
        }
    }

    var walkingDistanceSection: some View {
        Section(OTPLoc("advanced_options.walking_distance_title", comment: "Walking distance section title")) {
            HStack {
                Image(systemName: "figure.walk")
                    .foregroundColor(theme.primaryColor)
                    .frame(width: 24)

                Picker(
                    OTPLoc("advanced_options.max_walking_distance",
                           comment: "Maximum walking distance picker label"),
                    selection: $draft.maxWalkingDistance
                ) {
                    ForEach(WalkingDistance.allCases, id: \.self) { distance in
                        Text(distance.title).tag(distance)
                    }
                }
                .pickerStyle(.menu)
                .tint(theme.primaryColor)
                .accessibilityLabel(
                    OTPLoc("advanced_options.max_walking_distance",
                           comment: "Maximum walking distance accessibility label")
                )
                .accessibilityValue(draft.maxWalkingDistance.title)
            }
        }
    }

    var cancelButton: some View {
        Button(OTPLoc("advanced_options.cancel", comment: "Cancel button text")) {
            dismiss()
        }
        .foregroundColor(theme.secondaryColor)
        .accessibilityLabel(
            OTPLoc("advanced_options.cancel_accessibility",
                   comment: "Cancel button accessibility label")
        )
    }

    var doneButton: some View {
        Button(OTPLoc("advanced_options.done", comment: "Done button text")) {
            saveAdvancedOptions()
            dismiss()
        }
        .fontWeight(.semibold)
        .foregroundColor(theme.primaryColor)
        .accessibilityLabel(OTPLoc("advanced_options.save_accessibility", comment: "Done button accessibility label"))
    }
}

// MARK: - Draft State

extension AdvancedOptionsSheet {
    /// Buffers edits while the sheet is open so Cancel and swipe-to-dismiss
    /// leave `TripPlannerViewModel` and `UserDefaults` untouched.
    struct Draft: Equatable {
        var timePreference: TimePreference = .leaveNow
        var departureDate: Date = Date()
        var departureTime: Date = Date()
        var isWheelchairAccessible: Bool = false
        var routePreference: RoutePreference = .fastestTrip
        var maxWalkingDistance: WalkingDistance = .oneMile
    }
}

extension AdvancedOptionsSheet.Draft {
    @MainActor
    init(from viewModel: TripPlannerViewModel, now: Date = Date()) {
        self.timePreference = viewModel.timePreference
        self.departureDate = viewModel.departureDate ?? now
        self.departureTime = viewModel.departureTime ?? now
        self.isWheelchairAccessible = viewModel.isWheelchairAccessible
        self.routePreference = viewModel.routePreference
        self.maxWalkingDistance = viewModel.maxWalkingDistance
    }

    @MainActor
    func apply(to viewModel: TripPlannerViewModel) {
        let newDepartureDate: Date?
        let newDepartureTime: Date?
        switch timePreference {
        case .leaveNow:
            newDepartureDate = nil
            newDepartureTime = nil
        case .departAt, .arriveBy:
            newDepartureDate = departureDate
            newDepartureTime = departureTime
        }

        let didChange =
            viewModel.timePreference != timePreference ||
            viewModel.departureDate != newDepartureDate ||
            viewModel.departureTime != newDepartureTime ||
            viewModel.isWheelchairAccessible != isWheelchairAccessible ||
            viewModel.routePreference != routePreference ||
            viewModel.maxWalkingDistance != maxWalkingDistance

        viewModel.timePreference = timePreference
        if viewModel.isWheelchairAccessible != isWheelchairAccessible {
            viewModel.isWheelchairAccessible = isWheelchairAccessible
        }
        if viewModel.routePreference != routePreference {
            viewModel.routePreference = routePreference
        }
        if viewModel.maxWalkingDistance != maxWalkingDistance {
            viewModel.maxWalkingDistance = maxWalkingDistance
        }
        viewModel.departureDate = newDepartureDate
        viewModel.departureTime = newDepartureTime

        if didChange {
            viewModel.invalidateTripPlan()
        }
    }
}

// MARK: - Private Methods

private extension AdvancedOptionsSheet {

    func syncWithViewModel() {
        draft = Draft(from: tripPlannerVM)
    }

    func saveAdvancedOptions() {
        draft.apply(to: tripPlannerVM)
    }
}

#Preview {
    AdvancedOptionsSheet()
        .environmentObject(PreviewHelpers.mockTripPlannerViewModel())
}
