//
//  FavoritesSectionView.swift
//  OTPKit
//
//  Created by Manu on 2025-08-28.
//

import OSLog
import SwiftUI

/// A horizontal scrolling section that displays user's favorite locations with circular icons
/// Shows loading state, empty state, and a "More" button when there are favorites
struct FavoritesSectionView: View {
    let selectedMode: LocationMode
    let userDefaultsServices: UserDefaultsServices
    let onLocationSelected: (Location) -> Void
    let onMoreTapped: () -> Void
    var didAppear: ((Self) -> Void)?

    @Environment(\.otpTheme) private var theme
    @State private var favoriteLocations: [Location] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private let maxDisplayCount = 4

    init(
        selectedMode: LocationMode,
        userDefaultsServices: UserDefaultsServices = .shared,
        onLocationSelected: @escaping (Location) -> Void,
        onMoreTapped: @escaping () -> Void,
        didAppear: ((Self) -> Void)? = nil
    ) {
        self.selectedMode = selectedMode
        self.userDefaultsServices = userDefaultsServices
        self.onLocationSelected = onLocationSelected
        self.onMoreTapped = onMoreTapped
        self.didAppear = didAppear
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerView
            contentView
        }
        .padding(.vertical, 16)
        .background(Color(.systemBackground))
        .cornerRadius(12)
        .onAppear {
            loadFavoriteLocations()
            didAppear?(self)
        }
    }

    // MARK: - View Components

    private var headerView: some View {
        HStack {
            Text(OTPLoc("favorites.title", comment: "Header of the favorites section"))
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(.primary)
                .accessibilityAddTraits(.isHeader)

            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private var contentView: some View {
        Group {
            if isLoading {
                loadingView
            } else if let errorMessage {
                errorStateView(message: errorMessage)
            } else if favoriteLocations.isEmpty {
                emptyStateView
            } else {
                favoritesScrollView
            }
        }
    }

    private var loadingView: some View {
        HStack(spacing: 16) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(spacing: 8) {
                    Circle()
                        .fill(Color(.systemGray5))
                        .frame(width: 60, height: 60)

                    Rectangle()
                        .fill(Color(.systemGray5))
                        .frame(width: 50, height: 12)
                        .cornerRadius(6)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var emptyStateView: some View {
        centeredMessageView(OTPLoc("favorites.empty", comment: "Shown when the favorites section is empty"))
    }

    private func errorStateView(message: String) -> some View {
        centeredMessageView(message)
    }

    private func centeredMessageView(_ message: String) -> some View {
        HStack {
            Spacer()
            Text(message)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private var favoritesScrollView: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                favoriteLocationButtons
                moreButton
            }
            .padding(.horizontal, 16)
        }
    }

    private var favoriteLocationButtons: some View {
        ForEach(Array(favoriteLocations.prefix(maxDisplayCount - 1).enumerated()), id: \.element.id) { _, location in
            FavoriteLocationCircle(location: location) {
                onLocationSelected(location)
            }
        }
    }

    private var moreButton: some View {
        Button(action: onMoreTapped) {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color(.systemGray5))
                        .frame(width: 60, height: 60)

                    Image(systemName: "ellipsis")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundColor(.secondary)
                }

                Text(OTPLoc("common.more", comment: "Shows the full list"))
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundColor(.secondary)
                    .frame(width: 70)
            }
        }
        .buttonStyle(PlainButtonStyle())
    }

    // MARK: - Private Methods

    private func loadFavoriteLocations() {
        isLoading = true

        switch userDefaultsServices.getFavoriteLocationsData() {
        case .success(let locations):
            favoriteLocations = locations
            errorMessage = nil
        case .failure(let error):
            favoriteLocations = []
            errorMessage = error.localizedDescription
            Logger.main.error("Failed to load favorite locations: \(error.localizedDescription)")
        }

        isLoading = false
    }
}

// MARK: - Preview

#Preview {
    FavoritesSectionView(
        selectedMode: .destination,
        onLocationSelected: { _ in },
        onMoreTapped: { }
    )
    .padding(.vertical)
    .padding(.horizontal)
}
