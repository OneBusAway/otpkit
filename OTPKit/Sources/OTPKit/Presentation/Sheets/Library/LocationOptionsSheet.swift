//
//  LocationOptionsSheet.swift
//  OTPKit
//
//  Created by Manu on 2025-07-08.
//

import CoreLocation
import SwiftUI

/// A bottom sheet that presents options to set a location:
/// - Use current GPS location
/// - Pick from favorite locations
/// - Choose from recently used locations
struct LocationOptionsSheet: View {
    enum Sheet: Identifiable, Equatable {
        case favorites
        case recents

        var id: Self { self }
    }

    @Environment(\.dismiss) var dismiss
    @Environment(\.otpTheme) private var theme
    @ObservedObject private var locationManager: LocationManager
    /// Exposed internally so `LocationOptionsSheetTests` can assert which sheet is active.
    @State var activeSheet: Sheet?
    @State private var isGettingLocation = false
    @State private var showLocationError = false
    @State private var pendingPermissionRequest = false
    @State private var locationTask: Task<Void, Never>?
    @State private var errorResetTask: Task<Void, Never>?

    let selectedMode: LocationMode
    let onLocationSelected: OnLocationSelectedHandler
    var didAppear: ((Self) -> Void)?

    init(
        selectedMode: LocationMode,
        locationManager: LocationManager = .shared,
        onLocationSelected: @escaping OnLocationSelectedHandler,
        didAppear: ((Self) -> Void)? = nil
    ) {
        self.selectedMode = selectedMode
        self.locationManager = locationManager
        self.onLocationSelected = onLocationSelected
        self.didAppear = didAppear
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                VStack(spacing: 0) {
                    LocationOptionButton(
                        icon: currentLocationIcon,
                        title: currentLocationTitle,
                        subtitle: currentLocationSubtitle,
                        color: currentLocationColor
                    ) { requestCurrentLocation() }
                    .disabled(isGettingLocation || isLocationDenied)

                    Divider().padding(.leading, 52)

                    LocationOptionButton(
                        icon: "heart.fill",
                        title: OTPLoc("location_picker.favorites_title", comment: "Option to pick a saved favorite location"),
                        subtitle: OTPLoc("location_picker.favorites_subtitle", comment: "Describes the favorites option"),
                        color: .red
                    ) { activeSheet = .favorites }

                    Divider().padding(.leading, 52)

                    LocationOptionButton(
                        icon: "clock.fill",
                        title: OTPLoc("location_picker.recents_title", comment: "Option to pick a recently used location"),
                        subtitle: OTPLoc("location_picker.recents_subtitle", comment: "Describes the recents option"),
                        color: theme.secondaryColor
                    ) { activeSheet = .recents }
                }
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal)

                Spacer()
            }
            .navigationTitle(selectedMode == .origin
                ? OTPLoc("location_picker.choose_start", comment: "Title when picking the trip's starting point")
                : OTPLoc("location_picker.choose_destination", comment: "Title when picking the trip's destination"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(OTPLoc("common.cancel", comment: "Cancel button")) { dismiss() }
                }
            }
        }
        .sheet(item: $activeSheet, content: sheetView)
        .onReceive(locationManager.$authorizationStatus) { status in
            handleAuthorizationChange(status)
        }
        .onAppear {
            didAppear?(self)
        }
        .onDisappear {
            cancelPendingTasks()
        }
    }

    @ViewBuilder
    func sheetView(for sheet: Sheet) -> some View {
        switch sheet {
        case .favorites:
            FavouriteLocationsSheet(selectedMode: selectedMode, onLocationSelected: onLocationSelected)
        case .recents:
            RecentLocationsSheet(selectedMode: selectedMode, onLocationSelected: onLocationSelected)
        }
    }

    private var isLocationDenied: Bool {
        locationManager.authorizationStatus == .denied || locationManager.authorizationStatus == .restricted
    }

    private var currentLocationIcon: String {
        (showLocationError || isLocationDenied) && !isGettingLocation ? "location.slash" : "location.fill"
    }

    private var currentLocationColor: Color {
        (showLocationError || isLocationDenied) && !isGettingLocation ? .secondary : theme.primaryColor
    }

    private var currentLocationTitle: String {
        if isGettingLocation {
            return OTPLoc("current_location.getting", comment: "Title while acquiring the device's location")
        } else if isLocationDenied {
            return OTPLoc("current_location.access_denied", comment: "Title when location permission is denied")
        } else if showLocationError {
            return OTPLoc("current_location.unavailable", comment: "Title when the location can't be determined")
        } else {
            return OTPLoc("location_picker.current_location_title", comment: "Option to use the device's location")
        }
    }

    private var currentLocationSubtitle: String {
        if isGettingLocation {
            return OTPLoc("current_location.getting_subtitle", comment: "Subtitle while acquiring the device's location")
        } else if isLocationDenied {
            return OTPLoc("current_location.enable_in_settings", comment: "Subtitle when location permission is denied")
        } else if showLocationError {
            return OTPLoc("current_location.unable_subtitle", comment: "Subtitle when the location can't be determined")
        } else {
            return OTPLoc("location_picker.current_location_subtitle", comment: "Describes the current location option")
        }
    }

    private func handleAuthorizationChange(_ status: CLAuthorizationStatus) {
        switch status {
        case .denied, .restricted:
            pendingPermissionRequest = false
            locationTask?.cancel()
            locationTask = nil
            isGettingLocation = false
            showLocationError = true
        case .authorizedWhenInUse, .authorizedAlways:
            showLocationError = false
            if pendingPermissionRequest {
                pendingPermissionRequest = false
                startLocationLookup()
            }
        case .notDetermined:
            showLocationError = false
        @unknown default:
            showLocationError = false
        }
    }

    private func requestCurrentLocation() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            pendingPermissionRequest = true
            locationManager.requestLocationPermission()
        case .denied, .restricted:
            showLocationError = true
        case .authorizedWhenInUse, .authorizedAlways:
            startLocationLookup()
        @unknown default:
            startLocationLookup()
        }
    }

    private func startLocationLookup() {
        locationTask?.cancel()
        errorResetTask?.cancel()
        locationTask = Task {
            await fetchCurrentLocation()
        }
    }

    @MainActor
    private func fetchCurrentLocation() async {
        isGettingLocation = true
        showLocationError = false

        let location = await locationManager.getCurrentLocation()
        guard !Task.isCancelled else { return }

        isGettingLocation = false

        if let location {
            onLocationSelected(location, selectedMode)
        } else {
            showLocationError = true
            errorResetTask?.cancel()
            errorResetTask = Task {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                showLocationError = false
            }
        }
    }

    private func cancelPendingTasks() {
        pendingPermissionRequest = false
        locationTask?.cancel()
        locationTask = nil
        errorResetTask?.cancel()
        errorResetTask = nil
        isGettingLocation = false
        if !isLocationDenied {
            showLocationError = false
        }
    }
}
