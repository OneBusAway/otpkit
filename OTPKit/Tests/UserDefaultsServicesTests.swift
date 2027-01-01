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

    private func makeIsolatedDefaults() -> (defaults: UserDefaults, cleanup: () -> Void) {
        let suiteName = "org.onebusaway.otpkit.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, { defaults.removePersistentDomain(forName: suiteName) })
    }

    private func makeIsolatedServices() -> (services: UserDefaultsServices, cleanup: () -> Void) {
        let (defaults, cleanup) = makeIsolatedDefaults()
        return (UserDefaultsServices(userDefaults: defaults), cleanup)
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

    @Test("saveRecentLocations does not regress a stored location's timestamp when given an older copy")
    func saveRecentLocationsKeepsNewerDate() throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let olderA = makeLocation(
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
        let newerA = makeLocation(
            title: "Seattle Aquarium",
            subTitle: "1483 Alaskan Way",
            lat: 47.6077,
            lon: -122.3430,
            date: Date(timeIntervalSince1970: 3_000)
        )

        _ = try services.saveRecentLocations(data: placeB).get()
        _ = try services.saveRecentLocations(data: newerA).get()
        _ = try services.saveRecentLocations(data: olderA).get()

        let stored = try services.getRecentLocations().get()
        #expect(stored.map(\.title) == ["Seattle Aquarium", "Space Needle"])
        #expect(stored.first?.date == Date(timeIntervalSince1970: 3_000))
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

    @Test("Missing stored lists read as empty instead of failing")
    func missingListsReadAsEmpty() throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        #expect(try services.getRecentLocations().get().isEmpty)
        #expect(try services.getFavoriteLocationsData().get().isEmpty)
    }

    @Test("loadRecentLocationsState returns saved locations on success and error message on unreadable data")
    func loadRecentLocationsStateSuccessAndFailure() throws {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let services = UserDefaultsServices(userDefaults: defaults)

        let place = makeLocation(title: "Pike Place", subTitle: "85 Pike St", lat: 47.6097, lon: -122.3421, date: Date(timeIntervalSince1970: 1_000))
        _ = try services.saveRecentLocations(data: place).get()

        let loaded = services.loadRecentLocationsState()
        #expect(loaded.locations.map(\.title) == ["Pike Place"])
        #expect(loaded.errorMessage == nil)

        defaults.set(Data("corrupt".utf8), forKey: "RecentLocations")
        let failed = services.loadRecentLocationsState()
        #expect(failed.locations.isEmpty)
        #expect(failed.errorMessage != nil)
    }

    @Test("Present non-Data values fail on read instead of reading as empty")
    func nonDataStoredValuesFailOnRead() {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let services = UserDefaultsServices(userDefaults: defaults)

        defaults.set("not-data", forKey: "RecentLocations")
        defaults.set(["invalid": 1], forKey: "SavedLocations")

        if case let .success(locations) = services.getRecentLocations() {
            Issue.record("Expected non-Data recents to fail, got \(locations.count) locations")
        }
        #expect(defaults.string(forKey: "RecentLocations") == "not-data")

        if case let .success(locations) = services.getFavoriteLocationsData() {
            Issue.record("Expected non-Data favorites to fail, got \(locations.count) locations")
        }
        #expect((defaults.dictionary(forKey: "SavedLocations") as? [String: Int])?["invalid"] == 1)
    }

    @Test("saveRecentLocations backs up unreadable data and writes the new location")
    func saveRecentLocationsBacksUpUnreadableData() throws {
        try assertWriteBacksUpCorruptDataAndRecovers(
            key: "RecentLocations",
            write: { services, location in services.saveRecentLocations(data: location) },
            read: { services in services.getRecentLocations() },
            expectedRecoveredTitles: ["Seattle Aquarium"]
        )
    }

    @Test("Write paths back up non-Data values and recover")
    func nonDataValuesBackUpAndRecoverOnWrite() throws {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let services = UserDefaultsServices(userDefaults: defaults)
        defaults.set("not-data", forKey: "RecentLocations")
        defaults.set(["invalid": 1], forKey: "SavedLocations")

        let location = makeLocation(
            title: "Seattle Aquarium",
            subTitle: "1483 Alaskan Way",
            lat: 47.6077,
            lon: -122.3430,
            date: Date(timeIntervalSince1970: 1_000)
        )
        _ = try services.saveRecentLocations(data: location).get()
        _ = try services.saveFavoriteLocationData(data: location).get()

        #expect(defaults.string(forKey: "RecentLocations.unreadable") == "not-data")
        #expect((defaults.dictionary(forKey: "SavedLocations.unreadable") as? [String: Int])?["invalid"] == 1)
        #expect(try services.getRecentLocations().get().map(\.title) == ["Seattle Aquarium"])
        #expect(try services.getFavoriteLocationsData().get().map(\.title) == ["Seattle Aquarium"])
    }

    @Test("updateRecentLocations backs up unreadable data and resets to a valid empty list")
    func updateRecentLocationsBacksUpUnreadableData() throws {
        try assertWriteBacksUpCorruptDataAndRecovers(
            key: "RecentLocations",
            write: { services, location in services.updateRecentLocations(location) },
            read: { services in services.getRecentLocations() },
            expectedRecoveredTitles: []
        )
    }

    @Test("deleteRecentLocation backs up unreadable data and resets to a valid empty list")
    func deleteRecentLocationBacksUpUnreadableData() throws {
        try assertWriteBacksUpCorruptDataAndRecovers(
            key: "RecentLocations",
            write: { services, location in services.deleteRecentLocation(with: location.id) },
            read: { services in services.getRecentLocations() },
            expectedRecoveredTitles: []
        )
    }

    @Test("saveFavoriteLocationData backs up unreadable data and writes the new location")
    func saveFavoriteLocationDataBacksUpUnreadableData() throws {
        try assertWriteBacksUpCorruptDataAndRecovers(
            key: "SavedLocations",
            write: { services, location in services.saveFavoriteLocationData(data: location) },
            read: { services in services.getFavoriteLocationsData() },
            expectedRecoveredTitles: ["Seattle Aquarium"]
        )
    }

    @Test("deleteFavoriteLocationData backs up unreadable data and resets to a valid empty list")
    func deleteFavoriteLocationDataBacksUpUnreadableData() throws {
        try assertWriteBacksUpCorruptDataAndRecovers(
            key: "SavedLocations",
            write: { services, location in services.deleteFavoriteLocationData(with: location.id) },
            read: { services in services.getFavoriteLocationsData() },
            expectedRecoveredTitles: []
        )
    }

    @Test("Write recovery does not overwrite an existing unreadable backup")
    func writeRecoveryPreservesExistingBackup() throws {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let services = UserDefaultsServices(userDefaults: defaults)

        let existingBackup = Data("earlier unreadable payload".utf8)
        let newerCorrupt = Data("newer unreadable payload".utf8)

        for key in ["RecentLocations", "SavedLocations"] {
            defaults.set(existingBackup, forKey: "\(key).unreadable")
            defaults.set(newerCorrupt, forKey: key)
        }

        let location = makeLocation(
            title: "Seattle Aquarium",
            subTitle: "1483 Alaskan Way",
            lat: 47.6077,
            lon: -122.3430,
            date: Date(timeIntervalSince1970: 1_000)
        )

        _ = try services.saveRecentLocations(data: location).get()
        _ = try services.saveFavoriteLocationData(data: location).get()

        #expect(defaults.data(forKey: "RecentLocations.unreadable") == existingBackup)
        #expect(defaults.data(forKey: "SavedLocations.unreadable") == existingBackup)
        #expect(try services.getRecentLocations().get().map(\.title) == ["Seattle Aquarium"])
        #expect(try services.getFavoriteLocationsData().get().map(\.title) == ["Seattle Aquarium"])
    }

    @Test("saveFavoriteLocationData deduplicates across the antimeridian the same as near zero longitude")
    func saveFavoriteDeduplicatesAcrossDateLine() throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let eastOfDateLine = makeLocation(title: "Stop", subTitle: "A", lat: 0, lon: 179.99999, date: Date(timeIntervalSince1970: 1_000))
        let westOfDateLine = makeLocation(title: "Stop", subTitle: "A", lat: 0, lon: -179.99999, date: Date(timeIntervalSince1970: 2_000))
        let fartherWest = makeLocation(title: "Stop", subTitle: "A", lat: 0, lon: -179.9999, date: Date(timeIntervalSince1970: 3_000))

        _ = try services.saveFavoriteLocationData(data: eastOfDateLine).get()
        _ = try services.saveFavoriteLocationData(data: westOfDateLine).get()
        #expect(try services.getFavoriteLocationsData().get().count == 1)

        // 0.00011° apart across the date line stays distinct.
        _ = try services.saveFavoriteLocationData(data: fartherWest).get()
        #expect(try services.getFavoriteLocationsData().get().count == 2)

        let (zeroServices, zeroCleanup) = makeIsolatedServices()
        defer { zeroCleanup() }
        let justEast = makeLocation(title: "Zero", subTitle: "A", lat: 0, lon: 0.00001, date: Date(timeIntervalSince1970: 1_000))
        let justWest = makeLocation(title: "Zero", subTitle: "A", lat: 0, lon: -0.00001, date: Date(timeIntervalSince1970: 2_000))
        _ = try zeroServices.saveFavoriteLocationData(data: justEast).get()
        _ = try zeroServices.saveFavoriteLocationData(data: justWest).get()
        #expect(try zeroServices.getFavoriteLocationsData().get().count == 1)
    }

    @Test("saveFavoriteLocationData keeps entries with identical title and nearby coordinates when subtitles differ")
    func saveFavoriteKeepsDistinctSubtitles() throws {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let platformA = makeLocation(title: "King Street Station", subTitle: "Platform A", lat: 47.5984, lon: -122.3299, date: Date(timeIntervalSince1970: 1_000))
        let platformB = makeLocation(title: "King Street Station", subTitle: "Platform B", lat: 47.59841, lon: -122.32991, date: Date(timeIntervalSince1970: 2_000))
        let platformADuplicate = makeLocation(title: "King Street Station", subTitle: "Platform A", lat: 47.59842, lon: -122.32992, date: Date(timeIntervalSince1970: 3_000))

        _ = try services.saveFavoriteLocationData(data: platformA).get()
        _ = try services.saveFavoriteLocationData(data: platformB).get()
        _ = try services.saveFavoriteLocationData(data: platformADuplicate).get()

        let favorites = try services.getFavoriteLocationsData().get()
        #expect(favorites.map(\.subTitle) == ["Platform A", "Platform B"])
    }

    private func assertWriteBacksUpCorruptDataAndRecovers(
        key: String,
        write: (UserDefaultsServices, Location) -> Result<Void, Error>,
        read: (UserDefaultsServices) -> Result<[Location], Error>,
        expectedRecoveredTitles: [String]
    ) throws {
        let (defaults, cleanup) = makeIsolatedDefaults()
        defer { cleanup() }
        let services = UserDefaultsServices(userDefaults: defaults)
        let corruptData = Data("not valid json".utf8)
        defaults.set(corruptData, forKey: key)

        let location = makeLocation(
            title: "Seattle Aquarium",
            subTitle: "1483 Alaskan Way",
            lat: 47.6077,
            lon: -122.3430,
            date: Date(timeIntervalSince1970: 1_000)
        )
        _ = try write(services, location).get()

        #expect(defaults.data(forKey: "\(key).unreadable") == corruptData)
        let recovered = try read(services).get()
        #expect(recovered.map(\.title) == expectedRecoveredTitles)
    }
}
