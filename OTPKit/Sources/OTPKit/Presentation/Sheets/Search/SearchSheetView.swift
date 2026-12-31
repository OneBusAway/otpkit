//
//  SearchSheetView.swift
//  OTPKit
//
//  Created by Manu on 2025-07-14.
//
import SwiftUI
import MapKit

/// A sheet that allows users to search for a location.
/// Integrates with MapKit to fetch and display search suggestions and details.
struct SearchSheetView: View {
    enum Sheet: Identifiable, Equatable {
        case favorites
        case recents

        var id: Self { self }
    }

    @Environment(\.otpTheme) private var theme
    @Environment(\.otpSearchRegion) private var searchRegion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let selectedMode: LocationMode
    let userDefaultsServices: UserDefaultsServices
    let onLocationSelected: OnLocationSelectedHandler
    var didAppear: ((Self) -> Void)?

    @State private var searchText = ""
    @State private var searchResults: [Location] = []
    /// Exposed internally so `SearchSheetViewTests` can assert which sheet is active.
    @State var activeSheet: Sheet?

    // MapKit search - initialized lazily with region from environment
    @State private var searchManager: SearchManager?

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
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    headerLayout {
                        Text(buildNavigationTitle())
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                            .frame(maxWidth: .infinity)

                        Button(OTPLoc("common.cancel", comment: "Cancel button")) {
                            searchManager?.cancel()
                            dismiss()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 20)
                    .padding(.bottom, 12)

                    SearchBar(searchText: $searchText) { newValue in
                        guard let manager = searchManager else { return }
                        if newValue.isEmpty {
                            manager.clear()
                        } else {
                            manager.search(query: newValue)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)

                    Divider()
                }
                .background(Color(UIColor.systemBackground))
                Group {
                    if let manager = searchManager {
                        if manager.isSearching {
                            buildSearchingView()
                        } else if manager.searchCompletions.isEmpty && !searchText.isEmpty {
                            buildNoSearchResultsView()
                        } else if !manager.searchCompletions.isEmpty {
                            buildSearchResultsView(manager: manager)
                        } else {
                            buildDefaultView()
                        }
                    } else {
                        buildDefaultView()
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .sheet(item: $activeSheet, content: sheetView)
        .onAppear {
            if searchManager == nil {
                searchManager = SearchManager(region: searchRegion, userDefaultsServices: userDefaultsServices)
            }
            didAppear?(self)
        }
        .onDisappear {
            searchManager?.cancel()
        }
    }

    @ViewBuilder
    private func buildDefaultView() -> some View {
        ScrollView {
            VStack(spacing: 24) {
                CurrentLocationButton { location in
                    onLocationSelected(location, selectedMode)
                }

                FavoritesSectionView(
                    selectedMode: selectedMode,
                    userDefaultsServices: userDefaultsServices,
                    onLocationSelected: { loc in
                        onLocationSelected(loc, selectedMode)
                    },
                    onMoreTapped: {
                        activeSheet = .favorites
                    }
                )

                RecentsSectionView(
                    selectedMode: selectedMode,
                    userDefaultsServices: userDefaultsServices,
                    onLocationSelected: { loc in
                        onLocationSelected(loc, selectedMode)
                    },
                    onMoreTapped: {
                        activeSheet = .recents
                    }
                )
            }
            .padding(.top, 20)
        }
    }

    @ViewBuilder
    private func buildSearchingView() -> some View {
        VStack(spacing: 16) {
            ProgressView().scaleEffect(1.2)
            Text(OTPLoc("search.searching", comment: "Shown while a location search is in flight"))
                .font(.subheadline)
                .foregroundColor(theme.secondaryColor)
        }
        .padding(.top, 60)
        Spacer()
    }

    @ViewBuilder
    private func buildNoSearchResultsView() -> some View {
        VStack(spacing: 16) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 48))
                .foregroundColor(theme.secondaryColor)

            Text(OTPLoc("search.no_results_title", comment: "Title shown when a search returns nothing"))
                .font(.headline)
                .foregroundColor(theme.secondaryColor)

            Text(OTPLoc("search.no_results_message", comment: "Advice shown when a search returns nothing"))
                .font(.subheadline)
                .foregroundColor(theme.secondaryColor)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 60)
        Spacer()
    }

    @ViewBuilder
    private func buildSearchResultsView(manager: SearchManager) -> some View {
        List(manager.searchCompletions, id: \.self) { completion in
            SearchCompletionRow(completion: completion) {
                manager.performDetailedSearch(for: completion) { location in
                    onLocationSelected(location, selectedMode)
                }
            }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
        .listStyle(PlainListStyle())
    }

    @ViewBuilder
    func sheetView(for sheet: Sheet) -> some View {
        switch sheet {
        case .favorites:
            FavouriteLocationsSheet(
                selectedMode: selectedMode,
                userDefaultsServices: userDefaultsServices,
                onLocationSelected: onLocationSelected
            )
        case .recents:
            RecentLocationsSheet(
                selectedMode: selectedMode,
                userDefaultsServices: userDefaultsServices,
                onLocationSelected: onLocationSelected
            )
        }
    }

    /// The title centred with Cancel over its trailing end. At the accessibility sizes
    /// the two ran into each other, so the title takes its own line and Cancel goes
    /// under it at the trailing edge.
    private var headerLayout: AnyLayout {
        LargeTextLayout.stacksControls(at: dynamicTypeSize)
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
            : AnyLayout(ZStackLayout(alignment: .trailing))
    }

    private func buildNavigationTitle() -> String {
        switch selectedMode {
        case .origin:
            return OTPLoc("location_picker.choose_start", comment: "Title when picking the trip's starting point")
        case .destination:
            return OTPLoc("location_picker.choose_destination", comment: "Title when picking the trip's destination")
        }
    }
}

#Preview {
    SearchSheetView(selectedMode: .origin) { _, _ in }
}
