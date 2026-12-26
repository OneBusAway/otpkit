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
import Testing
@testable import OTPKit

@Suite("SearchManager Tests")
@MainActor
struct SearchManagerTests {

    private final class StubCompletion: MKLocalSearchCompletion {
        private let stubTitle: String
        private let stubSubtitle: String

        init(title: String = "Space Needle", subtitle: String = "400 Broad St") {
            self.stubTitle = title
            self.stubSubtitle = subtitle
            super.init()
        }

        override var title: String { stubTitle }
        override var subtitle: String { stubSubtitle }
    }

    private let region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 47.6097, longitude: -122.3331),
        span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)
    )

    private func makeIsolatedServices() -> (services: UserDefaultsServices, cleanup: () -> Void) {
        let suiteName = "org.onebusaway.otpkit.tests.search.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let services = UserDefaultsServices(userDefaults: defaults)
        return (services, { defaults.removePersistentDomain(forName: suiteName) })
    }

    @Test("cancel() stops an in-flight search, resets isSearching, and ignores late callbacks")
    func cancelIgnoresLateDetailedSearchCallback() {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        var pendingHandler: ((Result<Location, Error>) -> Void)?
        var cancelCallCount = 0

        let manager = SearchManager(
            region: region,
            userDefaultsServices: services,
            detailedSearchRunner: { _, handler in
                pendingHandler = handler
                return { cancelCallCount += 1 }
            }
        )

        var selectedLocations: [Location] = []
        manager.performDetailedSearch(for: StubCompletion()) { location in
            selectedLocations.append(location)
        }

        #expect(manager.isSearching == true)

        manager.cancel()
        #expect(cancelCallCount == 1)
        #expect(manager.isSearching == false)

        // Simulate an already-queued callback arriving after Cancel / sheet dismissal.
        let ghostLocation = TestHelpers.location(title: "Space Needle", lat: 47.6205, lon: -122.3493)
        pendingHandler?(.success(ghostLocation))

        #expect(selectedLocations.isEmpty)
        #expect(manager.isSearching == false)
        // Cancelled search must not pollute Recents either.
        if case let .success(recents) = services.getRecentLocations() {
            #expect(recents.isEmpty)
        }
    }

    @Test("clear() cancels an in-flight search and resets isSearching")
    func clearCancelsInFlightDetailedSearch() {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        var pendingHandler: ((Result<Location, Error>) -> Void)?
        var cancelCallCount = 0

        let manager = SearchManager(
            region: region,
            userDefaultsServices: services,
            detailedSearchRunner: { _, handler in
                pendingHandler = handler
                return { cancelCallCount += 1 }
            }
        )

        var selectedLocations: [Location] = []
        manager.performDetailedSearch(for: StubCompletion()) { location in
            selectedLocations.append(location)
        }
        #expect(manager.isSearching == true)

        manager.clear()
        #expect(cancelCallCount == 1)
        #expect(manager.isSearching == false)
        #expect(manager.searchCompletions.isEmpty)

        pendingHandler?(.success(TestHelpers.location(title: "Pike Place Market")))
        #expect(selectedLocations.isEmpty)
    }

    @Test("Starting a second detailed search cancels the first and ignores out-of-order completion")
    func secondDetailedSearchCancelsAndIgnoresFirst() {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        var handlers: [(Result<Location, Error>) -> Void] = []
        var cancelledIndices: [Int] = []

        let manager = SearchManager(
            region: region,
            userDefaultsServices: services,
            detailedSearchRunner: { _, handler in
                let index = handlers.count
                handlers.append(handler)
                return { cancelledIndices.append(index) }
            }
        )

        var selectedLocations: [Location] = []
        manager.performDetailedSearch(for: StubCompletion(title: "First")) { location in
            selectedLocations.append(location)
        }
        manager.performDetailedSearch(for: StubCompletion(title: "Second")) { location in
            selectedLocations.append(location)
        }

        #expect(cancelledIndices == [0])
        #expect(manager.isSearching == true)

        let firstLocation = TestHelpers.location(title: "First", lat: 47.61, lon: -122.33)
        let secondLocation = TestHelpers.location(title: "Second", lat: 47.62, lon: -122.34)

        // Second finishes first, then the stale first finishes out of order.
        handlers[1](.success(secondLocation))
        #expect(manager.isSearching == false)
        #expect(selectedLocations == [secondLocation])

        handlers[0](.success(firstLocation))
        #expect(selectedLocations == [secondLocation])

        let recents = try? services.getRecentLocations().get()
        #expect(recents?.map(\.title) == ["Second"])
    }

    @Test("cancel() ignores queued autocomplete delegate callbacks")
    func cancelIgnoresQueuedAutocompleteCallbacks() async {
        let (services, cleanup) = makeIsolatedServices()
        defer { cleanup() }

        let manager = SearchManager(
            region: region,
            userDefaultsServices: services,
            detailedSearchRunner: { _, _ in {} }
        )

        let existing = StubCompletion(title: "Space Needle")
        manager.search(query: "Space")
        manager.searchCompletions = [existing]

        // Enqueue a delegate error before cancel(), then cancel before main queue drains it.
        manager.completer(MKLocalSearchCompleter(), didFailWithError: NSError(domain: "test", code: 1))
        manager.cancel()

        // Drain FIFO main-queue blocks queued before this point.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }

        // The cancelled delegate callback must not have cleared searchCompletions.
        #expect(manager.searchCompletions.count == 1)
    }
}
