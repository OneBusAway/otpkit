//
//  RecentLocationsSheet.swift
//  OTPKit
//
//  Created by Manu on 2025-07-08.
//

import OSLog
import SwiftUI

/// A sheet that displays the user's recently selected locations.
struct RecentLocationsSheet: View {
    @Environment(\.dismiss) var dismiss
    @State private var recentLocations: [Location] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    let selectedMode: LocationMode
    let userDefaultsServices: UserDefaultsServices
    let onLocationSelected: OnLocationSelectedHandler
    var didAppear: ((Self) -> Void)?

    init(
        selectedMode: LocationMode,
        userDefaultsServices: UserDefaultsServices = .shared,
        onLocationSelected: @escaping OnLocationSelectedHandler,
        didAppear: ((Self) -> Void)? = nil
    ) {
        self.selectedMode = selectedMode
        self.userDefaultsServices = userDefaultsServices
        self.onLocationSelected = onLocationSelected
        self.didAppear = didAppear
    }

    var body: some View {
        NavigationStack {
            VStack {
                if isLoading {
                    ProgressView(OTPLoc("recents.loading", comment: "Shown while recent locations load"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    LocationsLoadErrorView(message: errorMessage)
                } else if recentLocations.isEmpty {
                    emptyStateView()
                } else {
                    locationsList()
                }
            }
            .navigationTitle(OTPLoc("recents.sheet_title", comment: "Title of the recent locations sheet"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(OTPLoc("common.cancel", comment: "Cancel button")) {
                        dismiss()
                    }
                }
            }
            .onAppear {
                loadRecentLocations()
                didAppear?(self)
            }
        }
    }

    private func locationsList() -> some View {
        List(recentLocations, id: \.id) { location in
            Button(action: {
                onLocationSelected(location, selectedMode)
                // Update the recent location date when selected
                if case let .failure(error) = userDefaultsServices.updateRecentLocations(location) {
                    Logger.main.error("Failed to update recent location: \(error.localizedDescription)")
                }
                dismiss()
            }, label: {
                LocationRowView(location: location, showClock: true)
            })
            .foregroundStyle(.foreground)
        }
    }

    private func emptyStateView() -> some View {
        VStack(spacing: 16) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 50))
                .foregroundColor(.gray)

            Text(OTPLoc("recents.empty_title", comment: "Title shown when there are no recent locations"))
                .font(.title2)
                .fontWeight(.semibold)

            Text(OTPLoc("recents.empty_message", comment: "Advice shown when there are no recent locations"))
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadRecentLocations() {
        isLoading = true
        let state = userDefaultsServices.loadRecentLocationsState()
        recentLocations = state.locations
        errorMessage = state.errorMessage
        isLoading = false
    }
}
