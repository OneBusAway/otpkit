//
//  FavouriteLocationsSheet.swift
//  OTPKit
//
//  Created by Manu on 2025-07-08.
//
import OSLog
import SwiftUI

/// A sheet that displays a list of user's favourite transit locations.
/// Users can select a location to set as origin/destination or dismiss the sheet.
struct FavouriteLocationsSheet: View {
    @Environment(\.dismiss) var dismiss
    @State private var favouriteLocations: [Location] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    let selectedMode: LocationMode
    let onLocationSelected: OnLocationSelectedHandler

    var body: some View {
        NavigationView {
            VStack {
                if isLoading {
                    ProgressView(OTPLoc("favorites.loading", comment: "Shown while favorite locations load"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    LocationsLoadErrorView(message: errorMessage)
                } else if favouriteLocations.isEmpty {
                    emptyStateView()
                } else {
                    locationsList()
                }
            }
            .navigationTitle(OTPLoc("favorites.sheet_title", comment: "Title of the favorite locations sheet"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(OTPLoc("common.cancel", comment: "Cancel button")) {
                        dismiss()
                    }
                }
            }
            .onAppear {
                loadFavouriteLocations()
            }
        }
    }

    private func locationsList() -> some View {
        List(favouriteLocations, id: \.id) { location in
            Button(action: {
                onLocationSelected(location, selectedMode)
                dismiss()
            }, label: {
                LocationRowView(location: location, showHeart: true)
            })
            .foregroundStyle(.foreground)
        }
    }

    private func emptyStateView() -> some View {
        VStack(spacing: 16) {
            Image(systemName: "heart.slash")
                .font(.system(size: 50))
                .foregroundColor(.gray)

            Text(OTPLoc("favorites.empty_title", comment: "Title shown when there are no favorite locations"))
                .font(.title2)
                .fontWeight(.semibold)

            Text(OTPLoc("favorites.empty_message", comment: "Advice shown when there are no favorite locations"))
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadFavouriteLocations() {
        isLoading = true

        switch UserDefaultsServices.shared.getFavoriteLocationsData() {
        case .success(let locations):
            favouriteLocations = locations
            errorMessage = nil
        case .failure(let error):
            favouriteLocations = []
            errorMessage = error.localizedDescription
            Logger.main.error("Failed to load favorite locations: \(error.localizedDescription)")
        }

        isLoading = false
    }
}
