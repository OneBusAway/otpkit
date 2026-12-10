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

import Testing
import Foundation
import SwiftUI
import ViewInspector
@testable import OTPKit

@Suite("UserDefaultsServices Recent Locations Tests")
struct UserDefaultsServicesTests {

    private func makeIsolatedServices() -> (services: UserDefaultsServices, cleanup: () -> Void) {
        let suiteName = "org.onebusaway.otpkit.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let services = UserDefaultsServices(userDefaults: defaults)
        return (services, { defaults.removePersistentDomain(forName: suiteName) })
    }

    private func makeLocation(title: String, subTitle: String, lat: Double, lon: Double, date: Date) -> Location {
        var location = Location(title: title, subTitle: subTitle, latitude: lat, longitude: lon)
        location.date = date
        return location
    }

    @Test("saveRecentLocations refreshes the timestamp and moves an existing location back to the top")
    func saveRecentLocationsRefreshesDateAndOrder() throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let placeA = makeLocation(
            title: "Seattle Aquarium",
            subTitle: "1483 Alaskan Way",
            lat: 47.6077,
            lon: -122.3430,
            date: Date(timeIntervalSince1970: 1_000)
        )
        let placeB = makeLocation(
            title: "Space Needle",
            subTitle: "400 Broad St",
            lat: 47.6205,
            lon: -122.3493,
            date: Date(timeIntervalSince1970: 2_000)
        )

        _ = try services.saveRecentLocations(data: placeA).get()
        _ = try services.saveRecentLocations(data: placeB).get()

        let initial = try services.getRecentLocations().get()
        #expect(initial.map(\.title) == ["Space Needle", "Seattle Aquarium"])

        // Simulate SearchManager selecting Place A again with a new UUID and fresher timestamp.
        let refreshedDate = Date(timeIntervalSince1970: 3_000)
        let placeAAgain = makeLocation(
            title: "Seattle Aquarium",
            subTitle: "1483 Alaskan Way",
            lat: 47.6077,
            lon: -122.3430,
            date: refreshedDate
        )
        _ = try services.saveRecentLocations(data: placeAAgain).get()

        let updated = try services.getRecentLocations().get()
        #expect(updated.count == 2)
        #expect(updated.map(\.title) == ["Seattle Aquarium", "Space Needle"])
        #expect(updated.first?.date == refreshedDate)
    }

    @Test("updateRecentLocations bumps an existing location to the top without creating duplicates")
    func updateRecentLocationsMovesToTop() throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let placeA = makeLocation(
            title: "Seattle Aquarium",
            subTitle: "1483 Alaskan Way",
            lat: 47.6077,
            lon: -122.3430,
            date: Date(timeIntervalSince1970: 1_000)
        )
        let placeB = makeLocation(
            title: "Space Needle",
            subTitle: "400 Broad St",
            lat: 47.6205,
            lon: -122.3493,
            date: Date(timeIntervalSince1970: 2_000)
        )

        _ = try services.saveRecentLocations(data: placeA).get()
        _ = try services.saveRecentLocations(data: placeB).get()
        _ = try services.updateRecentLocations(placeA).get()

        let updated = try services.getRecentLocations().get()
        #expect(updated.count == 2)
        #expect(updated.map(\.title) == ["Seattle Aquarium", "Space Needle"])
        #expect(try #require(updated.first).date > Date(timeIntervalSince1970: 2_000))
    }

    @Test("Tapping a row in RecentsSectionView refreshes its timestamp and notifies the handler")
    @MainActor
    func recentsSectionViewTapRefreshesTimestamp() async throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let placeA = makeLocation(
            title: "Seattle Aquarium",
            subTitle: "1483 Alaskan Way",
            lat: 47.6077,
            lon: -122.3430,
            date: Date(timeIntervalSince1970: 1_000)
        )
        let placeB = makeLocation(
            title: "Space Needle",
            subTitle: "400 Broad St",
            lat: 47.6205,
            lon: -122.3493,
            date: Date(timeIntervalSince1970: 2_000)
        )

        _ = try services.saveRecentLocations(data: placeA).get()
        _ = try services.saveRecentLocations(data: placeB).get()

        var selectedLocation: Location?
        var inspectionError: Error?

        defer { ViewHosting.expel() }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var hasResumed = false
            let sut = RecentsSectionView(
                selectedMode: .destination,
                userDefaultsServices: services,
                onLocationSelected: { location in
                    selectedLocation = location
                },
                onMoreTapped: {},
                didAppear: { view in
                    guard !hasResumed else { return }
                    hasResumed = true
                    do {
                        let button = try view.inspect().find(ViewType.Button.self) { button in
                            (try? button.find(text: "Seattle Aquarium")) != nil
                        }
                        try button.tap()
                    } catch {
                        inspectionError = error
                    }
                    continuation.resume()
                }
            )
            ViewHosting.host(view: sut)
        }

        if let inspectionError {
            throw inspectionError
        }
        #expect(selectedLocation == placeA)

        let updated = try services.getRecentLocations().get()
        #expect(updated.map(\.title) == ["Seattle Aquarium", "Space Needle"])
    }
}
