//
//  SearchManager.swift
//  OTPKit
//
//  Created by Manu on 2025-07-14.
//

import Foundation
import SwiftUI
import MapKit
import OSLog

/// Manages location search functionality using MapKit's search completer
/// Handles search suggestions, detailed location lookups, and favorites management
@Observable
class SearchManager: NSObject, MKLocalSearchCompleterDelegate {
    /// Starts a detailed lookup for a completion and returns a cancellation closure.
    typealias DetailedSearchRunner = (
        MKLocalSearchCompletion,
        @escaping (Result<Location, Error>) -> Void
    ) -> () -> Void

    var searchCompletions: [MKLocalSearchCompletion] = []
    var isSearching = false

    private let searchCompleter = MKLocalSearchCompleter()
    private let userDefaultsServices: UserDefaultsServices
    private let detailedSearchRunner: DetailedSearchRunner
    private var autocompleteGeneration = 0
    private var isAutocompleteActive = false
    private var searchGeneration = 0
    private var activeSearchCancel: (() -> Void)?

    init(
        region: MKCoordinateRegion,
        userDefaultsServices: UserDefaultsServices = .shared,
        detailedSearchRunner: @escaping DetailedSearchRunner = SearchManager.liveDetailedSearch
    ) {
        self.userDefaultsServices = userDefaultsServices
        self.detailedSearchRunner = detailedSearchRunner
        super.init()
        searchCompleter.delegate = self
        searchCompleter.resultTypes = [.address, .pointOfInterest]
        searchCompleter.region = region
        searchCompleter.regionPriority = .required  // iOS 18+ - strictly enforce region
    }

    deinit {
        searchCompleter.cancel()
        activeSearchCancel?()
    }

    func search(query: String) {
        autocompleteGeneration += 1
        isAutocompleteActive = !query.isEmpty
        searchCompleter.queryFragment = query
    }

    /// Cancels any in-flight autocomplete or detailed location lookup and ignores late callbacks.
    func cancel() {
        autocompleteGeneration += 1
        isAutocompleteActive = false
        searchCompleter.cancel()
        cancelActiveDetailedSearch()
    }

    func clear() {
        cancel()
        searchCompletions = []
        searchCompleter.queryFragment = ""
    }

    private func cancelActiveDetailedSearch() {
        searchGeneration += 1
        activeSearchCancel?()
        activeSearchCancel = nil
        isSearching = false
    }

    // MARK: - MKLocalSearchCompleterDelegate
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let generation = autocompleteGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.isAutocompleteActive,
                  self.autocompleteGeneration == generation,
                  !completer.queryFragment.isEmpty else { return }
            self.searchCompletions = completer.results
        }
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        let generation = autocompleteGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.isAutocompleteActive,
                  self.autocompleteGeneration == generation else { return }
            Logger.main.warning("Search completer error: \(error.localizedDescription)")
            self.searchCompletions = []
        }
    }

    // MARK: - Business Logic Methods

    func performDetailedSearch(
        for completion: MKLocalSearchCompletion,
        onLocationSelected: @escaping (Location) -> Void
    ) {
        cancelActiveDetailedSearch()
        let generation = searchGeneration
        isSearching = true

        let cancelHandle = detailedSearchRunner(completion) { [weak self] result in
            guard let self, self.searchGeneration == generation else { return }
            self.activeSearchCancel = nil
            self.isSearching = false

            switch result {
            case .success(let location):
                // Add to recent locations
                if case let .failure(error) = self.userDefaultsServices.saveRecentLocations(data: location) {
                    Logger.main.error("Failed to save recent location: \(error.localizedDescription)")
                }

                onLocationSelected(location)

            case .failure(let error):
                Logger.main.error("Search error: \(error.localizedDescription)")
            }
        }

        if searchGeneration == generation && isSearching {
            activeSearchCancel = cancelHandle
        }
    }

    private static func liveDetailedSearch(
        completion: MKLocalSearchCompletion,
        handler: @escaping (Result<Location, Error>) -> Void
    ) -> () -> Void {
        let request = MKLocalSearch.Request(completion: completion)
        let search = MKLocalSearch(request: request)

        search.start { response, error in
            let result: Result<Location, Error>
            if let item = response?.mapItems.first {
                let location = Location(
                    title: item.name ?? completion.title,
                    subTitle: item.placemark.title ?? completion.subtitle,
                    latitude: item.placemark.coordinate.latitude,
                    longitude: item.placemark.coordinate.longitude
                )
                result = .success(location)
            } else {
                result = .failure(error ?? OTPKitError.invalidResponse())
            }
            DispatchQueue.main.async {
                handler(result)
            }
        }

        return { search.cancel() }
    }

    func addToFavorites(completion: MKLocalSearchCompletion) {
        let request = MKLocalSearch.Request(completion: completion)
        let search = MKLocalSearch(request: request)

        search.start { response, error in
            DispatchQueue.main.async {
                guard let response = response,
                      let item = response.mapItems.first else {
                    Logger.main.error("Failed to get location details for favorites: \(error?.localizedDescription ?? "Unknown error")")
                    return
                }

                let location = Location(
                    title: item.name ?? completion.title,
                    subTitle: item.placemark.title ?? completion.subtitle,
                    latitude: item.placemark.coordinate.latitude,
                    longitude: item.placemark.coordinate.longitude
                )

                let result = UserDefaultsServices.shared.saveFavoriteLocationData(data: location)
                switch result {
                case .success:
                    Logger.main.info("Successfully added to favorites: \(location.title)")
                    HapticManager.shared.success()
                case .failure(let error):
                    Logger.main.error("Failed to add to favorites: \(error.localizedDescription)")
                }
            }
        }
    }
}
