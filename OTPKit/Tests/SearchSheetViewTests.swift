/*
 * Copyright (C) Open Transit Software Foundation
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import Foundation
import MapKit
import SwiftUI
import Testing
import ViewInspector
@testable import OTPKit

@Suite("SearchSheetView More buttons", .serialized)
@MainActor
struct SearchSheetViewTests {

    private struct Container<Content: View>: View {
        @ViewBuilder let content: () -> Content
        var body: some View { content() }
    }

    private func makeIsolatedServices() -> (UserDefaultsServices, () -> Void) {
        let suiteName = "OTPKitTests.SearchSheetView.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let services = UserDefaultsServices(userDefaults: defaults)
        return (services, {
            defaults.removePersistentDomain(forName: suiteName)
        })
    }

    private func makeLocation(title: String, subTitle: String, lat: Double, lon: Double) -> Location {
        var location = Location(
            title: title,
            subTitle: subTitle,
            latitude: lat,
            longitude: lon
        )
        location.date = Date(timeIntervalSince1970: 1_700_000_000)
        return location
    }

    @Test("Tapping More in FavoritesSectionView invokes its onMoreTapped closure")
    func favoritesSectionMoreButtonFiresAction() throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let favorite = makeLocation(
            title: "Pike Place Market",
            subTitle: "85 Pike St, Seattle, WA",
            lat: 47.6097,
            lon: -122.3422
        )
        _ = try services.saveFavoriteLocationData(data: favorite).get()

        var didAppear = false
        var moreTapCount = 0
        var inspectionError: Error?

        let sut = FavoritesSectionView(
            selectedMode: .origin,
            userDefaultsServices: services,
            onLocationSelected: { _ in },
            onMoreTapped: { moreTapCount += 1 },
            didAppear: { view in
                didAppear = true
                do {
                    let moreLabel = OTPLoc("common.more", comment: "Shows the full list")
                    let moreButton = try view.inspect().find(ViewType.Button.self) { button in
                        (try? button.find(text: moreLabel)) != nil
                    }
                    try moreButton.tap()
                } catch {
                    inspectionError = error
                }
            }
        )

        ViewHosting.host(view: sut)
        defer { ViewHosting.expel() }

        if let inspectionError {
            throw inspectionError
        }
        #expect(didAppear == true)
        #expect(moreTapCount == 1)
    }

    @Test("Tapping More in RecentsSectionView invokes its onMoreTapped closure")
    func recentsSectionMoreButtonFiresAction() throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let recent = makeLocation(
            title: "Westlake Station",
            subTitle: "400 Pine St, Seattle, WA",
            lat: 47.6114,
            lon: -122.3375
        )
        _ = try services.saveRecentLocations(data: recent).get()

        var didAppear = false
        var moreTapCount = 0
        var inspectionError: Error?

        let sut = RecentsSectionView(
            selectedMode: .destination,
            userDefaultsServices: services,
            onLocationSelected: { _ in },
            onMoreTapped: { moreTapCount += 1 },
            didAppear: { view in
                didAppear = true
                do {
                    let moreLabel = OTPLoc("common.more", comment: "Shows the full list")
                    let moreButton = try view.inspect().find(ViewType.Button.self) { button in
                        (try? button.find(text: moreLabel)) != nil
                    }
                    try moreButton.tap()
                } catch {
                    inspectionError = error
                }
            }
        )

        ViewHosting.host(view: sut)
        defer { ViewHosting.expel() }

        if let inspectionError {
            throw inspectionError
        }
        #expect(didAppear == true)
        #expect(moreTapCount == 1)
    }

    @Test("Favorites onMoreTapped in SearchSheetView opens FavouriteLocationsSheet and forwards selection")
    func tappingFavoritesMorePresentsFavoritesSheet() throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let favorite = makeLocation(
            title: "Pike Place Market",
            subTitle: "85 Pike St, Seattle, WA",
            lat: 47.6097,
            lon: -122.3422
        )
        _ = try services.saveFavoriteLocationData(data: favorite).get()

        var selected: [(Location, LocationMode)] = []
        var hostedSearchView: SearchSheetView?
        var inspectionError: Error?

        let sut = SearchSheetView(
            selectedMode: .origin,
            userDefaultsServices: services,
            onLocationSelected: { location, mode in
                selected.append((location, mode))
            },
            didAppear: { view in
                do {
                    #expect(view.activeSheet == nil)
                    let favoritesSection = try view.inspect().find(FavoritesSectionView.self).actualView()
                    favoritesSection.onMoreTapped()
                    hostedSearchView = view
                } catch {
                    inspectionError = error
                }
            }
        )

        ViewHosting.host(view: sut)
        defer { ViewHosting.expel() }

        if let inspectionError {
            throw inspectionError
        }

        let searchView = try #require(hostedSearchView)
        #expect(searchView.activeSheet == .favorites)

        var sheetView = try Container { searchView.sheetView(for: .favorites) }
            .inspect()
            .find(FavouriteLocationsSheet.self)
            .actualView()
        var sheetAppeared = false
        sheetView.didAppear = { view in
            sheetAppeared = true
            do {
                let pickButton = try view.inspect().find(ViewType.Button.self) { button in
                    (try? button.find(text: "Pike Place Market")) != nil
                }
                try pickButton.tap()
            } catch {
                inspectionError = error
            }
        }

        ViewHosting.expel()
        ViewHosting.host(view: sheetView)

        if let inspectionError {
            throw inspectionError
        }
        #expect(sheetAppeared == true)
        #expect(selected.count == 1)
        let selection = try #require(selected.first)
        #expect(selection.0 == favorite)
        #expect(selection.1 == .origin)
    }

    @Test("Recents onMoreTapped in SearchSheetView opens RecentLocationsSheet and forwards selection")
    func tappingRecentsMorePresentsRecentsSheet() throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let recent = makeLocation(
            title: "Westlake Station",
            subTitle: "400 Pine St, Seattle, WA",
            lat: 47.6114,
            lon: -122.3375
        )
        _ = try services.saveRecentLocations(data: recent).get()

        var selected: [(Location, LocationMode)] = []
        var hostedSearchView: SearchSheetView?
        var inspectionError: Error?

        let sut = SearchSheetView(
            selectedMode: .destination,
            userDefaultsServices: services,
            onLocationSelected: { location, mode in
                selected.append((location, mode))
            },
            didAppear: { view in
                do {
                    #expect(view.activeSheet == nil)
                    let recentsSection = try view.inspect().find(RecentsSectionView.self).actualView()
                    recentsSection.onMoreTapped()
                    hostedSearchView = view
                } catch {
                    inspectionError = error
                }
            }
        )

        ViewHosting.host(view: sut)
        defer { ViewHosting.expel() }

        if let inspectionError {
            throw inspectionError
        }

        let searchView = try #require(hostedSearchView)
        #expect(searchView.activeSheet == .recents)

        var sheetView = try Container { searchView.sheetView(for: .recents) }
            .inspect()
            .find(RecentLocationsSheet.self)
            .actualView()
        var sheetAppeared = false
        sheetView.didAppear = { view in
            sheetAppeared = true
            do {
                let pickButton = try view.inspect().find(ViewType.Button.self) { button in
                    (try? button.find(text: "Westlake Station")) != nil
                }
                try pickButton.tap()
            } catch {
                inspectionError = error
            }
        }

        ViewHosting.expel()
        ViewHosting.host(view: sheetView)

        if let inspectionError {
            throw inspectionError
        }
        #expect(sheetAppeared == true)
        #expect(selected.count == 1)
        let selection = try #require(selected.first)
        #expect(selection.0 == recent)
        #expect(selection.1 == .destination)
    }
}
