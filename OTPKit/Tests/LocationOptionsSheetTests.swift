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

import CoreLocation
import Foundation
import SwiftUI
import Testing
import UIKit
import ViewInspector
@testable import OTPKit

@Suite("LocationOptionsSheet Tests", .serialized)
@MainActor
struct LocationOptionsSheetTests {

    private struct Container<Content: View>: View {
        @ViewBuilder let content: () -> Content
        var body: some View { content() }
    }

    private static let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)
    private static let neverTimesOut: TimeInterval = 3600

    private func makeCLLocation(lat: Double = 47.6062, lon: Double = -122.3321) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            altitude: 0,
            horizontalAccuracy: 10,
            verticalAccuracy: 10,
            timestamp: Self.referenceDate
        )
    }

    private func waitUntil(
        _ condition: @MainActor () -> Bool,
        maxYields: Int = 10_000,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        var yields = 0
        while !condition() {
            if yields >= maxYields {
                Issue.record("Condition not met after \(maxYields) yields", sourceLocation: sourceLocation)
                return
            }
            yields += 1
            await Task.yield()
        }
    }

    private func waitForCondition(
        _ condition: @MainActor () -> Bool,
        timeoutSeconds: Double = 2.0,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while !condition() {
            if Date() >= deadline {
                Issue.record("Condition not met within \(timeoutSeconds)s", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func drainMainActor() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    @Test("Uses NavigationStack instead of deprecated NavigationView")
    func usesNavigationStack() throws {
        let manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate }
        )
        let sut = LocationOptionsSheet(
            selectedMode: .origin,
            locationManager: manager,
            onLocationSelected: { _, _ in }
        )

        let body = try sut.inspect()
        #expect(throws: Never.self) { try body.find(ViewType.NavigationStack.self) }
        #expect(throws: (any Error).self) { try body.find(ViewType.NavigationView.self) }
    }

    @Test("Current Location awaits a fresh fix from LocationManager and forwards selection")
    func currentLocationAwaitsFreshFixAndForwardsSelection() async throws {
        var locationRequestCount = 0
        let dummyCLManager = CLLocationManager()
        let fix = makeCLLocation(lat: 47.6205, lon: -122.3493)

        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate },
            requestLocationAction: {
                locationRequestCount += 1
                manager.locationManager(dummyCLManager, didUpdateLocations: [fix])
            }
        )

        var selected: [(Location, LocationMode)] = []
        var tapError: Error?

        let sut = LocationOptionsSheet(
            selectedMode: .destination,
            locationManager: manager,
            onLocationSelected: { location, mode in
                selected.append((location, mode))
            },
            didAppear: { view in
                do {
                    let button = try view.inspect().find(ViewType.Button.self) { button in
                        (try? button.find(text: OTPLoc("location_picker.current_location_title", comment: ""))) != nil
                    }
                    try button.tap()
                } catch {
                    tapError = error
                }
            }
        )

        let viewID = "\(Self.self).\(#function)"
        ViewHosting.host(view: sut, function: viewID)
        defer { ViewHosting.expel(function: viewID) }

        if let tapError {
            throw tapError
        }

        await waitUntil { !selected.isEmpty }
        #expect(locationRequestCount == 1)
        #expect(selected.count == 1)
        let selection = try #require(selected.first)
        #expect(selection.0.latitude == 47.6205)
        #expect(selection.0.longitude == -122.3493)
        #expect(selection.1 == .destination)
    }

    @Test("Tapping Current Location while .notDetermined resumes automatically after permission grant")
    func grantingPermissionAfterTapResumesLocationLookup() async throws {
        var permissionRequestCount = 0
        var locationRequestCount = 0
        let dummyCLManager = CLLocationManager()
        let fix = makeCLLocation(lat: 47.6205, lon: -122.3493)

        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .notDetermined,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate },
            requestLocationAction: {
                locationRequestCount += 1
                manager.locationManager(dummyCLManager, didUpdateLocations: [fix])
            },
            requestPermissionAction: {
                permissionRequestCount += 1
            }
        )

        var selected: [(Location, LocationMode)] = []
        var tapError: Error?

        let sut = LocationOptionsSheet(
            selectedMode: .origin,
            locationManager: manager,
            onLocationSelected: { location, mode in
                selected.append((location, mode))
            },
            didAppear: { view in
                do {
                    let button = try view.inspect().find(ViewType.Button.self) { button in
                        (try? button.find(text: OTPLoc("location_picker.current_location_title", comment: ""))) != nil
                    }
                    try button.tap()
                } catch {
                    tapError = error
                }
            }
        )

        let viewID = "\(Self.self).\(#function)"
        ViewHosting.host(view: sut, function: viewID)
        defer { ViewHosting.expel(function: viewID) }

        if let tapError {
            throw tapError
        }

        #expect(permissionRequestCount == 1)
        #expect(locationRequestCount == 0)
        #expect(selected.isEmpty)

        manager.authorizationStatus = .authorizedWhenInUse

        await waitUntil { !selected.isEmpty }
        #expect(locationRequestCount == 1)
        #expect(selected.count == 1)
        #expect(selected.first?.0.latitude == 47.6205)
        #expect(selected.first?.1 == .origin)
    }

    @Test("Dismissing LocationOptionsSheet cancels an in-flight location lookup")
    func dismissingCancelsInFlightLookup() async throws {
        var requestCount = 0
        let manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate },
            requestLocationAction: { requestCount += 1 }
        )

        var selected: [(Location, LocationMode)] = []
        var tapError: Error?

        let sut = LocationOptionsSheet(
            selectedMode: .origin,
            locationManager: manager,
            onLocationSelected: { location, mode in
                selected.append((location, mode))
            },
            didAppear: { view in
                do {
                    let button = try view.inspect().find(ViewType.Button.self) { button in
                        (try? button.find(text: OTPLoc("location_picker.current_location_title", comment: ""))) != nil
                    }
                    try button.tap()
                } catch {
                    tapError = error
                }
            }
        )

        let viewID = "\(Self.self).\(#function)"
        ViewHosting.host(view: sut, function: viewID)
        if let tapError {
            ViewHosting.expel(function: viewID)
            throw tapError
        }

        await waitUntil { manager.pendingRequestCount == 1 }
        #expect(requestCount == 1)

        ViewHosting.expel(function: viewID)
        await waitUntil { manager.pendingRequestCount == 0 }

        manager.locationManager(CLLocationManager(), didUpdateLocations: [makeCLLocation()])
        await drainMainActor()

        #expect(selected.isEmpty)
    }

    @Test("Shows unavailable feedback when location lookup fails instead of failing silently")
    func failedLookupShowsUnavailableState() async throws {
        let dummyCLManager = CLLocationManager()
        var manager: LocationManager!
        manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate },
            requestLocationAction: {
                manager.locationManager(dummyCLManager, didFailWithError: CLError(.locationUnknown))
            }
        )

        var hostedView: LocationOptionsSheet?
        var selected: [(Location, LocationMode)] = []
        var tapError: Error?

        let sut = LocationOptionsSheet(
            selectedMode: .origin,
            locationManager: manager,
            onLocationSelected: { location, mode in
                selected.append((location, mode))
            },
            didAppear: { view in
                hostedView = view
                do {
                    let button = try view.inspect().find(ViewType.Button.self) { button in
                        (try? button.find(text: OTPLoc("location_picker.current_location_title", comment: ""))) != nil
                    }
                    try button.tap()
                } catch {
                    tapError = error
                }
            }
        )

        let viewID = "\(Self.self).\(#function)"
        ViewHosting.host(view: sut, function: viewID)
        defer { ViewHosting.expel(function: viewID) }

        if let tapError {
            throw tapError
        }

        let view = try #require(hostedView)
        let unavailableTitle = OTPLoc("current_location.unavailable", comment: "")
        await waitUntil {
            (try? view.inspect().find(text: unavailableTitle)) != nil
        }
        #expect(selected.isEmpty)
        #expect(throws: Never.self) { try view.inspect().find(text: unavailableTitle) }
    }

    @Test("Shows denied message and disables Current Location when permission is denied")
    func deniedPermissionDisablesCurrentLocation() throws {
        let manager = LocationManager(
            authorizationStatus: .denied,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate }
        )

        let sut = LocationOptionsSheet(
            selectedMode: .origin,
            locationManager: manager,
            onLocationSelected: { _, _ in }
        )

        let body = try sut.inspect()
        let deniedTitle = OTPLoc("current_location.access_denied", comment: "")
        #expect(throws: Never.self) { try body.find(text: deniedTitle) }

        let optionButton = try body.find(LocationOptionButton.self) { button in
            (try? button.find(text: deniedTitle)) != nil
        }
        #expect(optionButton.isDisabled() == true)
    }

    @Test("Favorites row presents a modal FavouriteLocationsSheet")
    func favoritesRowPresentsFavoritesSheet() async throws {
        let manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate }
        )
        var hostedView: LocationOptionsSheet?
        var inspectionError: Error?

        let sut = LocationOptionsSheet(
            selectedMode: .origin,
            locationManager: manager,
            onLocationSelected: { _, _ in },
            didAppear: { view in
                guard hostedView == nil else { return }
                hostedView = view
                do {
                    #expect(view.activeSheet == nil)
                    let favoritesButton = try view.inspect().find(ViewType.Button.self) { button in
                        (try? button.find(text: OTPLoc("location_picker.favorites_title", comment: ""))) != nil
                    }
                    try favoritesButton.tap()
                } catch {
                    inspectionError = error
                }
            }
        )

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: sut)
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }

        await waitForCondition { hostedView != nil }
        if let inspectionError {
            throw inspectionError
        }

        let view = try #require(hostedView)
        #expect(view.activeSheet == .favorites)
        #expect(throws: Never.self) {
            try Container { view.sheetView(for: .favorites) }.inspect().find(FavouriteLocationsSheet.self)
        }

        await waitForCondition { host.presentedViewController != nil }
        let presented = try #require(host.presentedViewController)
        #expect(presented.isBeingDismissed == false)
    }

    @Test("Recents row presents a modal RecentLocationsSheet")
    func recentsRowPresentsRecentsSheet() async throws {
        let manager = LocationManager(
            authorizationStatus: .authorizedWhenInUse,
            requestTimeout: Self.neverTimesOut,
            now: { Self.referenceDate }
        )
        var hostedView: LocationOptionsSheet?
        var inspectionError: Error?

        let sut = LocationOptionsSheet(
            selectedMode: .destination,
            locationManager: manager,
            onLocationSelected: { _, _ in },
            didAppear: { view in
                guard hostedView == nil else { return }
                hostedView = view
                do {
                    #expect(view.activeSheet == nil)
                    let recentsButton = try view.inspect().find(ViewType.Button.self) { button in
                        (try? button.find(text: OTPLoc("location_picker.recents_title", comment: ""))) != nil
                    }
                    try recentsButton.tap()
                } catch {
                    inspectionError = error
                }
            }
        )

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: sut)
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }

        await waitForCondition { hostedView != nil }
        if let inspectionError {
            throw inspectionError
        }

        let view = try #require(hostedView)
        #expect(view.activeSheet == .recents)
        #expect(throws: Never.self) {
            try Container { view.sheetView(for: .recents) }.inspect().find(RecentLocationsSheet.self)
        }

        await waitForCondition { host.presentedViewController != nil }
        let presented = try #require(host.presentedViewController)
        #expect(presented.isBeingDismissed == false)
    }
}
