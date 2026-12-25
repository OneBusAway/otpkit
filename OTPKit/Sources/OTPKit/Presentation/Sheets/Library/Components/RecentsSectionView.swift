//
//  RecentsSectionView.swift
//  OTPKit
//
//  Created by Manu on 2025-08-28.
//

import SwiftUI
import OSLog

/// A section that displays user's recent locations in a native List format
/// Shows loading state, empty state, and a "More" button in the header
struct RecentsSectionView: View {
    let selectedMode: LocationMode
    let userDefaultsServices: UserDefaultsServices
    let onLocationSelected: (Location) -> Void
    let onMoreTapped: () -> Void
    var didAppear: ((Self) -> Void)?

    @Environment(\.otpTheme) private var theme
    @State private var recentLocations: [Location] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private let maxDisplayCount = 6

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
            loadRecentLocations()
            didAppear?(self)
        }
    }

    // MARK: - View Components

    private var headerView: some View {
        HStack {
            Text(OTPLoc("recents.title", comment: "Header of the recent locations section"))
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(.primary)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            if !recentLocations.isEmpty && !isLoading {
                Button(OTPLoc("common.more", comment: "Shows the full list"), action: onMoreTapped)
                    .font(.subheadline)
                    .foregroundColor(theme.primaryColor)
            }
        }
        .padding(.horizontal, 16)
    }

    private var contentView: some View {
        Group {
            if isLoading {
                loadingView
            } else if let errorMessage {
                errorStateView(message: errorMessage)
            } else if recentLocations.isEmpty {
                emptyStateView
            } else {
                recentsListView
            }
        }
    }

    private var loadingView: some View {
        VStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color(.systemGray5))
                        .frame(width: 20, height: 20)

                    VStack(alignment: .leading, spacing: 4) {
                        Rectangle()
                            .fill(Color(.systemGray5))
                            .frame(height: 16)
                            .cornerRadius(8)

                        Rectangle()
                            .fill(Color(.systemGray5))
                            .frame(height: 12)
                            .cornerRadius(6)
                    }

                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }

    private var emptyStateView: some View {
        centeredMessageView(OTPLoc("recents.empty_title", comment: "Shown when the recents section is empty"))
    }

    private func errorStateView(message: String) -> some View {
        centeredMessageView(message)
    }

    private func centeredMessageView(_ message: String) -> some View {
        HStack {
            Spacer()
            Text(message)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
    }

    private var recentsListView: some View {
        List {
            ForEach(Array(recentLocations.prefix(maxDisplayCount)), id: \.id) { location in
                Button(action: {
                    if case let .failure(error) = userDefaultsServices.updateRecentLocations(location) {
                        Logger.main.error("Failed to update recent location: \(error.localizedDescription)")
                    }
                    onLocationSelected(location)
                }) {
                    HStack(spacing: 12) {
                        Image(systemName: "clock.fill")
                            .font(.system(size: 16))
                            .foregroundColor(theme.secondaryColor)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(location.title)
                                .font(.headline)
                                .foregroundColor(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if !location.subTitle.isEmpty {
                                Text(location.subTitle)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()
                    }
                }
                .buttonStyle(PlainButtonStyle())
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowSeparator(.visible)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        deleteLocation(location)
                    } label: {
                        Label(OTPLoc("common.delete", comment: "Deletes a recent location"), systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.plain)
        .frame(height: CGFloat(min(recentLocations.count, maxDisplayCount)) * 60)
        .scrollDisabled(true)
    }

    // MARK: - Private Methods

    private func loadRecentLocations() {
        isLoading = true

        switch userDefaultsServices.getRecentLocations() {
        case .success(let locations):
            recentLocations = locations
            errorMessage = nil
        case .failure(let error):
            recentLocations = []
            errorMessage = error.localizedDescription
            Logger.main.error("Failed to load recent locations: \(error.localizedDescription)")
        }

        isLoading = false
    }

    private func deleteLocation(_ location: Location) {
        // Optimistically remove from UI first
        recentLocations.removeAll { $0.id == location.id }

        // Then delete from UserDefaults
        let result = userDefaultsServices.deleteRecentLocation(with: location.id)
        switch result {
        case .success:
            break
        case .failure(let error):
            Logger.main.error("Failed to delete recent location: \(error.localizedDescription)")
            loadRecentLocations()
        }
    }
}

// MARK: - Preview

#Preview {
    RecentsSectionView(
        selectedMode: .destination,
        onLocationSelected: { _ in },
        onMoreTapped: { }
    )
    .padding(.vertical)
    .padding(.horizontal)
}
