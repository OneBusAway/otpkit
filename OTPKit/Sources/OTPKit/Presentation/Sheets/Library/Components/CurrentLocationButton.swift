//
//  CurrentLocationButton.swift
//  OTPKit
//
//  Created by Manu on 2025-08-28.
//

import SwiftUI
import CoreLocation

/// A prominent button for selecting the user's current location
struct CurrentLocationButton: View {
    let onLocationSelected: (Location) -> Void

    @Environment(\.otpTheme) private var theme
    @ObservedObject private var locationManager: LocationManager
    @State private var isGettingLocation = false
    @State private var showError = false
    @State private var pendingPermissionRequest = false
    @State private var locationTask: Task<Void, Never>?
    @State private var errorResetTask: Task<Void, Never>?
    var didAppear: ((Self) -> Void)?

    init(
        locationManager: LocationManager = .shared,
        onLocationSelected: @escaping (Location) -> Void
    ) {
        self.locationManager = locationManager
        self.onLocationSelected = onLocationSelected
    }

    var body: some View {
        Button(action: handleCurrentLocationTap) {
            HStack(spacing: 16) {
                // Icon
                Group {
                    if isGettingLocation {
                        ProgressView()
                            .scaleEffect(0.8)
                    } else if showError {
                        Image(systemName: "location.slash")
                            .font(.system(size: 20))
                            .foregroundColor(.secondary)
                    } else {
                        Image(systemName: "location.fill")
                            .font(.system(size: 20))
                            .foregroundColor(theme.primaryColor)
                    }
                }
                .frame(width: 24)

                // Text
                VStack(alignment: .leading, spacing: 2) {
                    Text(buttonTitle)
                        .font(.headline)
                        .foregroundColor(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(buttonSubtitle)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(isGettingLocation || isLocationDenied)
        .background(Color(.systemBackground))
        .cornerRadius(12)
        .onReceive(locationManager.$authorizationStatus) { status in
            switch status {
            case .denied, .restricted:
                pendingPermissionRequest = false
                showError = true
            case .authorizedWhenInUse, .authorizedAlways:
                showError = false
                if pendingPermissionRequest {
                    pendingPermissionRequest = false
                    startLocationLookup()
                }
            case .notDetermined:
                showError = false
            @unknown default:
                showError = false
            }
        }
        .onAppear {
            didAppear?(self)
        }
        .onDisappear {
            pendingPermissionRequest = false
            locationTask?.cancel()
            locationTask = nil
            errorResetTask?.cancel()
            errorResetTask = nil
            isGettingLocation = false
            if !isLocationDenied {
                showError = false
            }
        }
    }

    // MARK: - Computed Properties

    private var buttonTitle: String {
        if isGettingLocation {
            return OTPLoc("current_location.getting", comment: "Title while acquiring the device's location")
        } else if showError {
            return isLocationDenied
                ? OTPLoc("current_location.access_denied", comment: "Title when location permission is denied")
                : OTPLoc("current_location.unavailable", comment: "Title when the location can't be determined")
        } else {
            return OTPLoc("current_location.use_current", comment: "Title of the use-current-location button")
        }
    }

    private var buttonSubtitle: String {
        if isGettingLocation {
            return OTPLoc("current_location.getting_subtitle", comment: "Subtitle while acquiring the device's location")
        } else if showError {
            return isLocationDenied
                ? OTPLoc("current_location.enable_in_settings", comment: "Subtitle when location permission is denied")
                : OTPLoc("current_location.unable_subtitle", comment: "Subtitle when the location can't be determined")
        } else {
            return OTPLoc("current_location.default_subtitle", comment: "Subtitle of the use-current-location button")
        }
    }

    private var isLocationDenied: Bool {
        locationManager.authorizationStatus == .denied || locationManager.authorizationStatus == .restricted
    }

    // MARK: - Actions

    private func handleCurrentLocationTap() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            pendingPermissionRequest = true
            locationManager.requestLocationPermission()
        case .denied, .restricted:
            showError = true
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
            await getCurrentLocation()
        }
    }

    @MainActor
    private func getCurrentLocation() async {
        isGettingLocation = true
        showError = false

        let location = await locationManager.getCurrentLocation()
        guard !Task.isCancelled else { return }

        isGettingLocation = false

        if let location {
            onLocationSelected(location)
        } else {
            showError = true
            errorResetTask?.cancel()
            errorResetTask = Task {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                showError = false
            }
        }
    }
}

// MARK: - Preview

#Preview {
    CurrentLocationButton { location in
        print("Selected location: \(location.title)")
    }
    .padding()
}
