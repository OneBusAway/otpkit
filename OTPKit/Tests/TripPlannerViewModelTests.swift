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
import CoreLocation
@testable import OTPKit

@Suite("TripPlannerViewModel Comprehensive Tests")
@MainActor
struct TripPlannerViewModelTests {

    // MARK: - Test Helpers

    /// Waits for the ViewModel's in-flight trip planning work to finish.
    ///
    /// This awaits the ViewModel's `activePlanTask` directly rather than polling
    /// `isLoading` against a wall-clock timeout. Polling was flaky under Swift
    /// Testing's parallel execution: every `@MainActor` test contends for the
    /// main actor, so the async response could be applied after the timeout
    /// fired. Awaiting the task is deterministic and has no timing dependence.
    /// If there is no active task (e.g. `planTrip()` returned early on a
    /// validation failure), this returns immediately.
    func waitForLoadingComplete(
        _ viewModel: TripPlannerViewModel
    ) async {
        await viewModel.activePlanTask?.value
    }

    func createViewModel(
        enabledModes: [TransportMode] = [.transit, .walk, .bike],
        mockAPIService: TestFixtures.MockAPIService? = nil,
        notificationCenter: NotificationCenter = .default,
        currentLocationProvider: @escaping @MainActor () async -> Location? = { nil },
        saveTripOptionsHandler: @escaping @Sendable (TripOptions) async -> Void = { options in
            UserDefaultsServices.shared.saveTripOptions(options)
        }
    ) -> TripPlannerViewModel {
        // Clear UserDefaults before each test to ensure clean state
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "OTPKit.TripOptions.wheelchairAccessible")
        defaults.removeObject(forKey: "OTPKit.TripOptions.maxWalkingDistance")
        defaults.removeObject(forKey: "OTPKit.TripOptions.routePreference")

        let config = TestFixtures.makeOTPConfiguration(enabledModes: enabledModes)

        let apiService = mockAPIService ?? TestFixtures.MockAPIService()
        let mapProvider = MockMapProvider()
        let mapCoordinator = MapCoordinator(mapProvider: mapProvider)

        return TripPlannerViewModel(
            config: config,
            apiService: apiService,
            mapCoordinator: mapCoordinator,
            notificationCenter: notificationCenter,
            currentLocationProvider: currentLocationProvider,
            saveTripOptionsHandler: saveTripOptionsHandler
        )
    }

    static let emptyPlanOrigin = TestHelpers.location(title: "Origin", lat: 37.78, lon: -122.41)
    static let emptyPlanDestination = TestHelpers.location(title: "Destination", lat: 37.80, lon: -122.40)

    /// Runs `planTrip()` against `response` on a private notification center and returns the
    /// reasons of every `tripPlanEmpty` notification it posted.
    func tripPlanEmptyReasons(for response: OTPResponse) async -> [String] {
        await tripPlanEmptyNotifications(for: response).map { $0.userInfo?[Notifications.tripPlanEmptyReasonKey] as? String ?? "" }
    }

    /// Runs `planTrip()` against `response` on a private notification center and returns every
    /// `tripPlanEmpty` notification it posted. `whileInFlight` runs after the request starts and
    /// before its response is handled.
    func tripPlanEmptyNotifications(
        for response: OTPResponse,
        whileInFlight: (TripPlannerViewModel) -> Void = { _ in }
    ) async -> [Notification] {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.mockResponse = response
        let center = NotificationCenter()
        var notifications: [Notification] = []
        let token = center.addObserver(forName: Notifications.tripPlanEmpty, object: nil, queue: nil) { note in
            notifications.append(note)
        }
        defer { center.removeObserver(token) }

        let viewModel = createViewModel(mockAPIService: mockAPIService, notificationCenter: center)
        viewModel.selectedOrigin = Self.emptyPlanOrigin
        viewModel.selectedDestination = Self.emptyPlanDestination
        viewModel.planTrip()
        let inFlight = viewModel.activePlanTask
        whileInFlight(viewModel)
        await inFlight?.value
        return notifications
    }

    // MARK: - Initialization Tests

    @Test("ViewModel initializes with correct defaults")
    func initializesWithCorrectDefaults() {
        let viewModel = createViewModel()

        #expect(viewModel.activeSheet == nil)
        #expect(viewModel.selectedOrigin == nil)
        #expect(viewModel.selectedDestination == nil)
        #expect(viewModel.selectedTransportMode == .transit)
        #expect(viewModel.departureTime == nil)
        #expect(viewModel.departureDate == nil)
        #expect(viewModel.isWheelchairAccessible == false)
        #expect(viewModel.maxWalkingDistance == .oneMile)
        #expect(viewModel.timePreference == .leaveNow)
        #expect(viewModel.routePreference == .fastestTrip)
        #expect(viewModel.isLoading == false)
        #expect(viewModel.tripPlanResponse == nil)
        #expect(viewModel.errorMessage == nil)
        #expect(viewModel.showingError == false)
        #expect(viewModel.selectedItinerary == nil)
    }

    @Test("ViewModel uses first enabled transport mode from config")
    func usesFirstEnabledTransportMode() {
        let viewModel = createViewModel(enabledModes: [.bike, .transit])

        #expect(viewModel.selectedTransportMode == .bike)
    }

    @Test("ViewModel falls back to transit if no modes enabled")
    func fallsBackToTransitIfNoModesEnabled() {
        let viewModel = createViewModel(enabledModes: [])

        #expect(viewModel.selectedTransportMode == .transit)
    }

    // MARK: - Computed Properties Tests

    @Test("selectedOriginTitle prompts to choose an origin when nil")
    func selectedOriginTitleWhenNil() {
        let viewModel = createViewModel()

        #expect(viewModel.selectedOriginTitle == OTPLoc("bottom.choose_origin", comment: ""))
        #expect(viewModel.selectedOriginTitle != OTPLoc("location_picker.current_location_title", comment: ""))
    }

    @Test("selectedOriginTitle returns the selected origin's title when set")
    func selectedOriginTitleWhenSet() {
        let viewModel = createViewModel()

        viewModel.selectedOrigin = Location.currentLocation(from: CLLocationCoordinate2D(latitude: 47.6062, longitude: -122.3321))
        #expect(viewModel.selectedOriginTitle == OTPLoc("location_picker.current_location_title", comment: ""))

        viewModel.selectedOrigin = TestHelpers.location(title: "Pike Place Market")
        #expect(viewModel.selectedOriginTitle == "Pike Place Market")
    }

    @Test("canPlanTrip returns false when origin is nil")
    func canPlanTripWithoutOrigin() {
        let viewModel = createViewModel()
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        #expect(viewModel.canPlanTrip == false)
    }

    @Test("canPlanTrip returns false when destination is nil")
    func canPlanTripWithoutDestination() {
        let viewModel = createViewModel()
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")

        #expect(viewModel.canPlanTrip == false)
    }

    @Test("canPlanTrip returns true when both locations are set")
    func canPlanTripWithBothLocations() {
        let viewModel = createViewModel()
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        #expect(viewModel.canPlanTrip == true)
    }

    @Test("availableTransportModes filters bike rental when the service lacks rental support")
    func availableTransportModesFiltersBikeRental() {
        let viewModel = createViewModel(enabledModes: [.transit, .walk, .bikeRental])

        #expect(viewModel.availableTransportModes == [.transit, .walk])
    }

    @Test("availableTransportModes keeps bike rental when the service supports rentals")
    func availableTransportModesKeepsBikeRentalWithCapableService() {
        let viewModel = createViewModel(
            enabledModes: [.transit, .walk, .bikeRental],
            mockAPIService: TestFixtures.MockRentalAPIService()
        )

        #expect(viewModel.availableTransportModes == [.transit, .walk, .bikeRental])
    }

    @Test("availableTransportModes passes non-rental modes through unchanged")
    func availableTransportModesPassesOtherModesThrough() {
        let viewModel = createViewModel(enabledModes: [.bike, .car])

        #expect(viewModel.availableTransportModes == [.bike, .car])
    }

    @Test("availableTransportModes filters transit + bikeshare when the service lacks rental support")
    func availableTransportModesFiltersTransitBikeRental() {
        let viewModel = createViewModel(enabledModes: [.transit, .walk, .transitBikeRental, .bikeRental])

        #expect(viewModel.availableTransportModes == [.transit, .walk])
    }

    @Test("availableTransportModes keeps transit + bikeshare when the service supports rentals")
    func availableTransportModesKeepsTransitBikeRentalWithCapableService() {
        let viewModel = createViewModel(
            enabledModes: [.transit, .walk, .transitBikeRental],
            mockAPIService: TestFixtures.MockRentalAPIService()
        )

        #expect(viewModel.availableTransportModes == [.transit, .walk, .transitBikeRental])
    }

    @Test("Default selected mode skips an unavailable rental mode listed first")
    func defaultSelectedModeSkipsUnavailableRentalMode() {
        // .bikeRental configured first, but the service has no rental support:
        // the default selection must agree with what the UI can actually offer.
        let viewModel = createViewModel(enabledModes: [.bikeRental, .bike, .walk])

        #expect(viewModel.selectedTransportMode == .bike)
    }

    @Test("Default selected mode honors a rental mode when the service supports it")
    func defaultSelectedModeHonorsAvailableRentalMode() {
        let viewModel = createViewModel(
            enabledModes: [.bikeRental, .walk],
            mockAPIService: TestFixtures.MockRentalAPIService()
        )

        #expect(viewModel.selectedTransportMode == .bikeRental)
    }

    @Test("itineraries returns empty array when no response")
    func itinerariesEmptyWhenNoResponse() {
        let viewModel = createViewModel()

        #expect(viewModel.itineraries.isEmpty)
    }

    // MARK: - Transport Mode Selection Tests

    @Test("selectTransportMode updates selected mode")
    func selectTransportModeUpdatesMode() {
        let viewModel = createViewModel()

        viewModel.selectTransportMode(.bike)

        #expect(viewModel.selectedTransportMode == .bike)
    }

    // MARK: - Time Management Tests

    @Test("updateDepartureTime sets departure time")
    func updateDepartureTimeSetsTime() {
        let viewModel = createViewModel()
        let testDate = Date()

        viewModel.updateDepartureTime(testDate)

        #expect(viewModel.departureTime == testDate)
    }

    // MARK: - planTrip Tests

    @Test("planTrip fails when origin is missing")
    func planTripFailsWhenOriginMissing() async throws {
        let viewModel = createViewModel()
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        viewModel.planTrip()

        // Allow async operations to complete
        try await Task.sleep(nanoseconds: 100_000_000) // 0.1 seconds

        #expect(viewModel.showingError == true)
        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.isLoading == false)
    }

    @Test("planTrip fails when destination is missing")
    func planTripFailsWhenDestinationMissing() async throws {
        let viewModel = createViewModel()
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")

        viewModel.planTrip()

        // Allow async operations to complete
        try await Task.sleep(nanoseconds: 100_000_000) // 0.1 seconds

        #expect(viewModel.showingError == true)
        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.isLoading == false)
    }

    @Test("planTrip succeeds with valid locations")
    func planTripSucceedsWithValidLocations() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        let mockResponse = TestHelpers.response(with: [])
        mockAPIService.mockResponse = mockResponse

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        viewModel.planTrip()

        // Wait for async operation to complete (polling instead of fixed sleep)
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.isLoading == false)
        #expect(viewModel.tripPlanResponse != nil)
        #expect(viewModel.showingError == false)
        #expect(mockAPIService.fetchPlanCallCount == 1)
    }

    @Test("planTrip posts tripPlanEmpty when the plan has no itineraries")
    func planTripPostsEmptyForEmptyPlan() async throws {
        let reasons = await tripPlanEmptyReasons(for: TestHelpers.response(with: []))
        #expect(reasons == [Notifications.tripPlanEmptyReasonEmpty])
    }

    @Test("planTrip posts tripPlanEmpty when the server reports an error")
    func planTripPostsEmptyForServerError() async throws {
        let errorResponse = try JSONDecoder().decode(OTPResponse.self, from: Fixtures.loadData(file: "otp_response_error.json"))
        let reasons = await tripPlanEmptyReasons(for: errorResponse)
        #expect(reasons == [Notifications.tripPlanEmptyReasonError])
    }

    @Test("tripPlanEmpty carries the planned origin and destination")
    func tripPlanEmptyCarriesEndpoints() async throws {
        let notifications = await tripPlanEmptyNotifications(for: TestHelpers.response(with: []))
        let userInfo = try #require(notifications.first?.userInfo)
        let origin = Self.emptyPlanOrigin
        let destination = Self.emptyPlanDestination
        #expect(userInfo[Notifications.tripPlanEmptyOriginLatitudeKey] as? Double == origin.latitude)
        #expect(userInfo[Notifications.tripPlanEmptyOriginLongitudeKey] as? Double == origin.longitude)
        #expect(userInfo[Notifications.tripPlanEmptyDestinationLatitudeKey] as? Double == destination.latitude)
        #expect(userInfo[Notifications.tripPlanEmptyDestinationLongitudeKey] as? Double == destination.longitude)
    }

    @Test("tripPlanEmpty carries the requested endpoints even if the selection changed in flight")
    func tripPlanEmptyUsesRequestEndpoints() async throws {
        let notifications = await tripPlanEmptyNotifications(for: TestHelpers.response(with: [])) { viewModel in
            viewModel.selectedOrigin = TestHelpers.location(title: "Elsewhere", lat: 47.6, lon: -122.3)
        }
        let userInfo = try #require(notifications.first?.userInfo)
        #expect(userInfo[Notifications.tripPlanEmptyOriginLatitudeKey] as? Double == Self.emptyPlanOrigin.latitude)
        #expect(userInfo[Notifications.tripPlanEmptyOriginLongitudeKey] as? Double == Self.emptyPlanOrigin.longitude)
    }

    @Test("a plan cancelled by reset does not post tripPlanEmpty")
    func resetCancelsInFlightPlan() async throws {
        let notifications = await tripPlanEmptyNotifications(for: TestHelpers.response(with: [])) { viewModel in
            viewModel.resetTripPlanner()
        }
        #expect(notifications.isEmpty)
    }

    @Test("planTrip does not post tripPlanEmpty when itineraries are returned")
    func planTripDoesNotPostEmptyForItineraries() async throws {
        let reasons = await tripPlanEmptyReasons(for: TestHelpers.response(with: [TestHelpers.itinerary()]))
        #expect(reasons.isEmpty)
    }

    @Test("planTrip sets loading state correctly")
    func planTripSetsLoadingState() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.mockResponse = TestHelpers.response(with: [])

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        viewModel.planTrip()

        // Check that loading state was set
        // Note: isLoading may already be false by the time we check due to async completion

        // Wait for async operation to complete (polling instead of fixed sleep)
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.isLoading == false)
    }

    @Test("planTrip handles API errors")
    func planTripHandlesAPIErrors() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.shouldThrowError = true
        mockAPIService.mockError = OTPKitError.apiError("Network error")

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        viewModel.planTrip()

        // Wait for async operation to complete (polling instead of fixed sleep)
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.showingError == true)
        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.isLoading == false)
    }

    @Test("planTrip clears previous errors")
    func planTripClearsPreviousErrors() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.mockResponse = TestHelpers.response(with: [])

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        // Set existing error state
        viewModel.errorMessage = "Previous error"
        viewModel.showingError = true

        viewModel.planTrip()

        // Wait for async operation to complete (polling instead of fixed sleep)
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.showingError == false)
        #expect(viewModel.errorMessage == nil)
    }

    @Test("planTrip uses wheelchair accessible setting")
    func planTripUsesWheelchairSetting() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.mockResponse = TestHelpers.response(with: [])

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")
        viewModel.isWheelchairAccessible = true

        viewModel.planTrip()

        // Wait for async operation to complete (polling instead of fixed sleep)
        await waitForLoadingComplete(viewModel)

        #expect(mockAPIService.lastRequest?.wheelchairAccessible == true)
    }

    @Test("planTrip uses maxWalkDistance setting")
    func planTripUsesMaxWalkDistance() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.mockResponse = TestHelpers.response(with: [])

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")
        viewModel.maxWalkingDistance = .halfMile

        viewModel.planTrip()

        // Wait for async operation to complete (polling instead of fixed sleep)
        await waitForLoadingComplete(viewModel)

        #expect(mockAPIService.lastRequest?.maxWalkDistance == WalkingDistance.halfMile.meters)
    }

    @Test("planTrip uses routePreference setting")
    func planTripUsesRoutePreference() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.mockResponse = TestHelpers.response(with: [])

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")
        viewModel.routePreference = .fewestTransfers

        viewModel.planTrip()

        await waitForLoadingComplete(viewModel)

        #expect(mockAPIService.lastRequest?.routePreference == .fewestTransfers)
    }

    @Test("planTrip uses arriveBy when timePreference is arriveBy")
    func planTripUsesArriveBy() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.mockResponse = TestHelpers.response(with: [])

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")
        viewModel.timePreference = .arriveBy

        viewModel.planTrip()

        // Wait for async operation to complete (polling instead of fixed sleep)
        await waitForLoadingComplete(viewModel)

        #expect(mockAPIService.lastRequest?.arriveBy == true)
    }

    @Test("planTrip uses leaveNow time preference")
    func planTripUsesLeaveNowTimePreference() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.mockResponse = TestHelpers.response(with: [])

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")
        viewModel.timePreference = .leaveNow

        viewModel.planTrip()

        // Wait for async operation to complete (polling instead of fixed sleep)
        await waitForLoadingComplete(viewModel)

        #expect(mockAPIService.lastRequest?.arriveBy == false)
    }

    // MARK: - Sheet Presentation Tests

    @Test("presentSheet sets active sheet")
    func presentSheetSetsActiveSheet() {
        let viewModel = createViewModel()
        let location = TestHelpers.location()
        let itinerary = TestHelpers.itinerary()
        let trip = Trip(origin: location, destination: location, itinerary: itinerary)

        viewModel.presentSheet(.directions(trip))

        #expect(viewModel.activeSheet != nil)
    }

    @Test("dismissSheet clears active sheet")
    func dismissSheetClearsActiveSheet() {
        let viewModel = createViewModel()
        let location = TestHelpers.location()
        let itinerary = TestHelpers.itinerary()
        let trip = Trip(origin: location, destination: location, itinerary: itinerary)

        viewModel.presentSheet(.directions(trip))
        viewModel.dismissSheet()

        #expect(viewModel.activeSheet == nil)
    }

    // MARK: - Location Selection Tests

    @Test("handleLocationSelection sets origin")
    func handleLocationSelectionSetsOrigin() {
        let viewModel = createViewModel()
        let location = TestHelpers.location(title: "Test Origin")

        viewModel.handleLocationSelection(location, for: .origin)

        #expect(viewModel.selectedOrigin?.title == "Test Origin")
        #expect(viewModel.activeSheet == nil) // Should dismiss sheet
    }

    @Test("handleLocationSelection sets destination")
    func handleLocationSelectionSetsDestination() {
        let viewModel = createViewModel()
        let location = TestHelpers.location(title: "Test Destination")

        viewModel.handleLocationSelection(location, for: .destination)

        #expect(viewModel.selectedDestination?.title == "Test Destination")
        #expect(viewModel.activeSheet == nil) // Should dismiss sheet
    }

    @Test("handleLocationSelection clears stale itineraries when destination or origin changes")
    func handleLocationSelectionClearsStaleItinerariesOnChange() {
        let viewModel = createViewModel()
        let originA = TestHelpers.location(title: "Seattle Theatre", lat: 47.613, lon: -122.332)
        let destinationB = TestHelpers.location(title: "Seattle Aquarium", lat: 47.607, lon: -122.343)
        let destinationC = TestHelpers.location(title: "Space Needle", lat: 47.620, lon: -122.349)
        let originD = TestHelpers.location(title: "Pike Place Market", lat: 47.609, lon: -122.342)

        viewModel.selectedOrigin = originA
        viewModel.selectedDestination = destinationB
        viewModel.tripPlanResponse = TestHelpers.response(with: [TestHelpers.itinerary()])
        viewModel.selectedItinerary = TestHelpers.itinerary()

        // Changing destination clears stale itineraries
        viewModel.handleLocationSelection(destinationC, for: .destination)
        #expect(viewModel.selectedDestination == destinationC)
        #expect(viewModel.tripPlanResponse == nil)
        #expect(viewModel.selectedItinerary == nil)

        // Changing origin also clears stale itineraries
        viewModel.tripPlanResponse = TestHelpers.response(with: [TestHelpers.itinerary()])
        viewModel.selectedItinerary = TestHelpers.itinerary()
        viewModel.handleLocationSelection(originD, for: .origin)
        #expect(viewModel.selectedOrigin == originD)
        #expect(viewModel.tripPlanResponse == nil)
        #expect(viewModel.selectedItinerary == nil)
    }

    @Test("handleLocationSelection clears a displayed route, posts itineraryPreviewEnded, and keeps pins")
    func handleLocationSelectionClearsDisplayedRouteAndKeepsPins() {
        let mapProvider = MockMapProvider()
        let mapCoordinator = MapCoordinator(mapProvider: mapProvider)
        let center = NotificationCenter()
        var previewEndedCount = 0
        let token = center.addObserver(forName: Notifications.itineraryPreviewEnded, object: nil, queue: nil) { _ in
            previewEndedCount += 1
        }
        defer { center.removeObserver(token) }

        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(),
            apiService: TestFixtures.MockAPIService(),
            mapCoordinator: mapCoordinator,
            notificationCenter: center
        )

        let originA = TestHelpers.location(title: "Seattle Theatre", lat: 47.613, lon: -122.332)
        let destinationB = TestHelpers.location(title: "Seattle Aquarium", lat: 47.607, lon: -122.343)
        let destinationC = TestHelpers.location(title: "Space Needle", lat: 47.620, lon: -122.349)

        viewModel.handleLocationSelection(originA, for: .origin)
        viewModel.handleLocationSelection(destinationB, for: .destination)
        // Changing endpoints when no route is displayed must not post itineraryPreviewEnded.
        #expect(previewEndedCount == 0)

        viewModel.tripPlanResponse = TestHelpers.response(with: [TestHelpers.itinerary()])
        viewModel.handleTripStarted(TestHelpers.itinerary())
        #expect(mapCoordinator.displayedItinerary != nil)

        let clearCallsBefore = mapProvider.clearAllRoutesCalls
        mapProvider.addAnnotationCalls.removeAll()

        viewModel.handleLocationSelection(destinationC, for: .destination)

        #expect(viewModel.tripPlanResponse == nil)
        #expect(viewModel.selectedItinerary == nil)
        #expect(mapCoordinator.displayedItinerary == nil)
        #expect(mapProvider.clearAllRoutesCalls > clearCallsBefore)
        #expect(previewEndedCount == 1)
        #expect(mapProvider.addAnnotationCalls.contains { $0.identifier == "origin" && $0.title == originA.title })
        #expect(mapProvider.addAnnotationCalls.contains { $0.identifier == "destination" && $0.title == destinationC.title })
    }

    @Test("handleLocationSelection preserves itineraries when re-selecting the same location")
    func handleLocationSelectionPreservesItinerariesWhenUnchanged() {
        let viewModel = createViewModel()
        let destination = TestHelpers.location(title: "Seattle Aquarium", lat: 47.607, lon: -122.343)
        viewModel.selectedDestination = destination
        viewModel.tripPlanResponse = TestHelpers.response(with: [TestHelpers.itinerary()])

        viewModel.handleLocationSelection(destination, for: .destination)

        #expect(viewModel.tripPlanResponse != nil)
    }

    @Test("handleLocationSelection cancels an in-flight plan so stale results cannot land")
    func handleLocationSelectionCancelsInFlightPlan() async {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.mockResponse = TestHelpers.response(with: [TestHelpers.itinerary()])
        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Seattle Theatre", lat: 47.613, lon: -122.332)
        viewModel.selectedDestination = TestHelpers.location(title: "Seattle Aquarium", lat: 47.607, lon: -122.343)

        viewModel.planTrip()
        let inFlight = viewModel.activePlanTask

        viewModel.handleLocationSelection(
            TestHelpers.location(title: "Space Needle", lat: 47.620, lon: -122.349),
            for: .destination
        )
        await inFlight?.value

        #expect(viewModel.tripPlanResponse == nil)
        #expect(viewModel.isLoading == false)
    }

    @Test("selectTransportMode clears stale itineraries only when the mode changes")
    func selectTransportModeClearsStaleItinerariesOnChange() {
        let viewModel = createViewModel(enabledModes: [.transit, .walk, .bike])
        viewModel.tripPlanResponse = TestHelpers.response(with: [TestHelpers.itinerary()])

        viewModel.selectTransportMode(.transit)
        #expect(viewModel.tripPlanResponse != nil)

        viewModel.selectTransportMode(.walk)
        #expect(viewModel.tripPlanResponse == nil)
    }

    @Test("planTrip network error clears previous successful trip plan")
    func planTripNetworkErrorClearsPreviousSuccessfulPlan() async {
        let mockAPIService = TestFixtures.MockAPIService()
        mockAPIService.mockResponse = TestHelpers.response(with: [TestHelpers.itinerary()])

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)
        #expect(viewModel.tripPlanResponse != nil)

        mockAPIService.shouldThrowError = true
        mockAPIService.mockError = OTPKitError.apiError("Offline")

        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.tripPlanResponse == nil)
        #expect(viewModel.showingError == true)
        #expect(viewModel.isLoading == false)
    }

    // MARK: - Itinerary Handling Tests

    @Test("clearPreview clears selected itinerary")
    func clearPreviewClearsItinerary() {
        let viewModel = createViewModel()
        viewModel.selectedItinerary = TestHelpers.itinerary()

        viewModel.clearPreview()

        #expect(viewModel.selectedItinerary == nil)
    }

    @Test("handleTripStarted sets selected itinerary")
    func handleTripStartedSetsItinerary() {
        let viewModel = createViewModel()
        let origin = TestHelpers.location(title: "Origin")
        let destination = TestHelpers.location(title: "Destination")
        viewModel.selectedOrigin = origin
        viewModel.selectedDestination = destination

        let itinerary = TestHelpers.itinerary()
        viewModel.handleTripStarted(itinerary)

        #expect(viewModel.selectedItinerary != nil)
    }

    @Test("handleTripStarted opens directions sheet")
    func handleTripStartedOpensDirectionsSheet() {
        let viewModel = createViewModel()
        let origin = TestHelpers.location(title: "Origin")
        let destination = TestHelpers.location(title: "Destination")
        viewModel.selectedOrigin = origin
        viewModel.selectedDestination = destination

        let itinerary = TestHelpers.itinerary()
        viewModel.handleTripStarted(itinerary)

        #expect(viewModel.activeSheet != nil)
    }

    @Test("handleItineraryPreview opens preview sheet")
    func handleItineraryPreviewOpensSheet() {
        let viewModel = createViewModel()
        let origin = TestHelpers.location(title: "Origin")
        let destination = TestHelpers.location(title: "Destination")
        viewModel.selectedOrigin = origin
        viewModel.selectedDestination = destination

        let itinerary = TestHelpers.itinerary()
        viewModel.handleItineraryPreview(itinerary)

        #expect(viewModel.activeSheet != nil)
    }

    // MARK: - Plan Error Response Handling Test
    @Test("planTrip handles OTP error in successful HTTP response")
    func planTripHandlesOTPErrorInSuccessfulResponse() async throws {
        let mockAPIService = TestFixtures.MockAPIService()

        let errorResponse = TestHelpers.response(error: .init(id: 1, message: "Path not found", messageCode: .pathNotFound))
        mockAPIService.mockResponse = errorResponse

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        viewModel.planTrip()

        await waitForLoadingComplete(viewModel)

        #expect(viewModel.showingError == true)
        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.isLoading == false)
        #expect(viewModel.tripPlanResponse == nil)
    }

    @Test("planTrip error response clears previous successful trip plan")
    func planTripErrorResponseClearsPreviousSuccessfulPlan() async throws {
        let mockAPIService = TestFixtures.MockAPIService()

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        // First call: successful response with itineraries
        let successResponse = TestHelpers.response(with: [TestHelpers.itinerary()])
        mockAPIService.mockResponse = successResponse

        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.tripPlanResponse != nil)
        #expect(viewModel.showingError == false)

        // Second call: error response
        let errorResponse = TestHelpers.response(
            error: .init(
                id: 1,
                message: "Path not found",
                messageCode: .pathNotFound
            )
        )

        mockAPIService.mockResponse = errorResponse

        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        // Verify previous response is cleared and error is shown
        #expect(viewModel.tripPlanResponse == nil)
        #expect(viewModel.showingError == true)
        #expect(viewModel.errorMessage != nil)
        #expect(viewModel.isLoading == false)
    }

    @Test("planTrip OTP error response clears active trip, directions sheet, and map route")
    func planTripOTPErrorClearsActiveTripDirectionsSheetAndMapRoute() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        let notificationCenter = NotificationCenter()
        let mapCoordinator = MapCoordinator(mapProvider: MockMapProvider())
        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(),
            apiService: mockAPIService,
            mapCoordinator: mapCoordinator,
            notificationCenter: notificationCenter,
            currentLocationProvider: { nil }
        )

        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        let firstItinerary = TestHelpers.itinerary()
        mockAPIService.mockResponse = TestHelpers.response(with: [firstItinerary])
        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        viewModel.handleTripStarted(firstItinerary)
        #expect(viewModel.selectedItinerary == firstItinerary)
        #expect(mapCoordinator.displayedItinerary == firstItinerary)
        if case .directions = viewModel.activeSheet {} else {
            Issue.record("Expected .directions sheet after starting trip")
        }

        var previewEndedCount = 0
        let observer = notificationCenter.addObserver(
            forName: Notifications.itineraryPreviewEnded,
            object: nil,
            queue: nil
        ) { _ in
            previewEndedCount += 1
        }
        defer { notificationCenter.removeObserver(observer) }

        mockAPIService.mockResponse = TestHelpers.response(
            error: .init(id: 1, message: "Path not found", messageCode: .pathNotFound)
        )
        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.tripPlanResponse == nil)
        #expect(viewModel.selectedItinerary == nil)
        #expect(viewModel.activeSheet == nil)
        #expect(mapCoordinator.displayedItinerary == nil)
        #expect(previewEndedCount == 1)
    }

    @Test("planTrip re-plan clears prior active trip on empty or refreshed results while keeping new paging")
    func planTripReplanClearsActiveTripAndKeepsNewPaging() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        let notificationCenter = NotificationCenter()
        let mapCoordinator = MapCoordinator(mapProvider: MockMapProvider())
        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(),
            apiService: mockAPIService,
            mapCoordinator: mapCoordinator,
            notificationCenter: notificationCenter,
            currentLocationProvider: { nil }
        )

        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        var previewEndedCount = 0
        let observer = notificationCenter.addObserver(
            forName: Notifications.itineraryPreviewEnded,
            object: nil,
            queue: nil
        ) { _ in
            previewEndedCount += 1
        }
        defer { notificationCenter.removeObserver(observer) }

        let firstItinerary = TestHelpers.itinerary()
        viewModel.handleTripStarted(firstItinerary)
        #expect(viewModel.selectedItinerary == firstItinerary)

        // Empty re-plan clears the active trip, directions sheet, and map route.
        mockAPIService.mockResponse = TestHelpers.response(with: [])
        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.selectedItinerary == nil)
        #expect(viewModel.activeSheet == nil)
        #expect(mapCoordinator.displayedItinerary == nil)
        #expect(previewEndedCount == 1)

        // Refreshed re-plan clears the prior active trip and preserves paging for the new results.
        viewModel.handleTripStarted(firstItinerary)
        let refreshedItinerary = TestHelpers.itinerary()
        mockAPIService.mockResponse = TestHelpers.response(with: [refreshedItinerary])
        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.tripPlanResponse?.plan?.itineraries == [refreshedItinerary])
        #expect(viewModel.selectedItinerary == nil)
        #expect(viewModel.activeSheet == nil)
        #expect(mapCoordinator.displayedItinerary == nil)
        #expect(previewEndedCount == 2)
        #expect(viewModel.paging != nil)
    }

    @Test("planTrip stops applying response if itineraryPreviewEnded observer resets the planner")
    func planTripRespectsCancellationDuringPreviewEndedNotification() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        let notificationCenter = NotificationCenter()
        let mapCoordinator = MapCoordinator(mapProvider: MockMapProvider())
        let viewModel = TripPlannerViewModel(
            config: TestFixtures.makeOTPConfiguration(),
            apiService: mockAPIService,
            mapCoordinator: mapCoordinator,
            notificationCenter: notificationCenter,
            currentLocationProvider: { nil }
        )

        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        let firstItinerary = TestHelpers.itinerary()
        viewModel.handleTripStarted(firstItinerary)

        let observer = notificationCenter.addObserver(
            forName: Notifications.itineraryPreviewEnded,
            object: nil,
            queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                viewModel.resetTripPlanner()
            }
        }
        defer { notificationCenter.removeObserver(observer) }

        mockAPIService.mockResponse = TestHelpers.response(with: [TestHelpers.itinerary()])
        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.tripPlanResponse == nil)
        #expect(viewModel.paging == nil)
        #expect(viewModel.selectedItinerary == nil)
        #expect(viewModel.activeSheet == nil)
        #expect(viewModel.showingError == false)
    }

    @Test("planTrip handles PATH_NOT_FOUND error code with correct message")
    func planTripHandlesPathNotFoundError() async throws {
        let mockAPIService = TestFixtures.MockAPIService()

        let errorResponse = TestHelpers.response(error: .init(id: 1, message: "Path not found", messageCode: .pathNotFound))
        mockAPIService.mockResponse = errorResponse

        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        #expect(viewModel.showingError == true)
        #expect(viewModel.errorMessage == errorResponse.error?.messageCode.displayMessage)
        #expect(viewModel.isLoading == false)
        #expect(viewModel.tripPlanResponse == nil)
    }

    @Test("planTrip differentiates between OTP errors and network errors")
    func planTripDistinguishesBetweenOTPAndNetworkErrors() async throws {
        let mockAPIService = TestFixtures.MockAPIService()
        let viewModel = createViewModel(mockAPIService: mockAPIService)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        // Test 1: Network error
        mockAPIService.shouldThrowError = true
        mockAPIService.mockError = OTPKitError.apiError("Network timeout")

        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        let networkErrorMessage = viewModel.errorMessage
        #expect(viewModel.showingError == true)
        #expect(networkErrorMessage != nil)
        #expect(viewModel.isLoading == false)

        // Reset error state
        viewModel.errorMessage = nil
        viewModel.showingError = false

        // Test 2: OTP error
        mockAPIService.shouldThrowError = false
        let errorResponse = TestHelpers.response(error: .init(id: 1, message: "Path not found", messageCode: .pathNotFound))
        mockAPIService.mockResponse = errorResponse

        viewModel.planTrip()
        await waitForLoadingComplete(viewModel)

        let otpErrorMessage = viewModel.errorMessage
        #expect(viewModel.showingError == true)
        #expect(otpErrorMessage != nil)
        #expect(viewModel.isLoading == false)

        #expect(networkErrorMessage != otpErrorMessage)
    }

    // MARK: - Reset Tests

    @Test("resetTripPlanner clears all state")
    func resetTripPlannerClearsAllState() {
        let viewModel = createViewModel()

        // Set up some state (trip-specific, not persisted preferences)
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")
        viewModel.tripPlanResponse = TestHelpers.response(with: [])
        viewModel.selectedItinerary = TestHelpers.itinerary()
        viewModel.errorMessage = "Test error"
        viewModel.showingError = true
        viewModel.isLoading = true
        viewModel.selectedTransportMode = .bike
        viewModel.timePreference = .arriveBy
        viewModel.departureTime = Date()
        viewModel.departureDate = Date()
        // Note: Not modifying isWheelchairAccessible/maxWalkingDistance/routePreference
        // as these are persisted to UserDefaults asynchronously, which would create
        // a race condition with resetTripPlanner()'s reload from UserDefaults

        // Clear UserDefaults again right before reset to avoid race conditions
        // with async saves from other tests
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "OTPKit.TripOptions.wheelchairAccessible")
        defaults.removeObject(forKey: "OTPKit.TripOptions.maxWalkingDistance")
        defaults.removeObject(forKey: "OTPKit.TripOptions.routePreference")

        // Reset
        viewModel.resetTripPlanner()

        // Verify everything is reset
        #expect(viewModel.selectedOrigin == nil)
        #expect(viewModel.selectedDestination == nil)
        #expect(viewModel.tripPlanResponse == nil)
        #expect(viewModel.selectedItinerary == nil)
        #expect(viewModel.errorMessage == nil)
        #expect(viewModel.showingError == false)
        #expect(viewModel.isLoading == false)
        #expect(viewModel.selectedTransportMode == .transit)
        #expect(viewModel.isWheelchairAccessible == false)
        #expect(viewModel.maxWalkingDistance == .oneMile)
        #expect(viewModel.timePreference == .leaveNow)
        #expect(viewModel.routePreference == .fastestTrip)
        #expect(viewModel.departureTime == nil)
        #expect(viewModel.departureDate == nil)
        #expect(viewModel.activeSheet == nil)
    }

    // MARK: - End Trip Tests

    @Test("endTrip restores current location as origin so another trip can be planned")
    func endTripRestoresCurrentLocationOrigin() async {
        let here = TestHelpers.location(title: "Here")
        let viewModel = createViewModel(currentLocationProvider: { here })
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")
        viewModel.selectedDestination = TestHelpers.location(title: "Destination")

        await viewModel.endTrip()

        #expect(viewModel.selectedOrigin?.title == "Here")
        #expect(viewModel.selectedDestination == nil)

        viewModel.selectedDestination = TestHelpers.location(title: "New Destination")
        #expect(viewModel.canPlanTrip == true)
    }

    @Test("endTrip leaves origin nil when no location is available")
    func endTripWithoutLocation() async {
        let viewModel = createViewModel(currentLocationProvider: { nil })
        viewModel.selectedOrigin = TestHelpers.location(title: "Origin")

        await viewModel.endTrip()

        #expect(viewModel.selectedOrigin == nil)
        #expect(viewModel.selectedOriginTitle == OTPLoc("bottom.choose_origin", comment: ""))
    }

    @Test("endTrip keeps an origin chosen while the location lookup was in flight")
    func endTripKeepsOriginChosenDuringLookup() async {
        let chosen = TestHelpers.location(title: "Chosen")
        var viewModel: TripPlannerViewModel?
        viewModel = createViewModel(currentLocationProvider: {
            // The rider picks an origin before the location fix arrives.
            viewModel?.selectedOrigin = chosen
            return TestHelpers.location(title: "Here")
        })

        await viewModel?.endTrip()

        #expect(viewModel?.selectedOrigin?.title == "Chosen")
    }

    @Test("endTrip sets no origin when the planner is reset during the location lookup")
    func endTripIgnoresLookupAfterReset() async {
        var viewModel: TripPlannerViewModel?
        viewModel = createViewModel(currentLocationProvider: {
            // The rider closes the planner before the location fix arrives.
            viewModel?.resetTripPlanner()
            return TestHelpers.location(title: "Here")
        })

        await viewModel?.endTrip()

        #expect(viewModel?.selectedOrigin == nil)
    }

    // MARK: - Location Permission Retry Tests

    @Test("retryAutoOriginIfAuthorized sets the current location after permission is granted")
    func retryAutoOriginAfterPermissionGrant() async {
        let here = TestHelpers.location(title: "Here")
        let viewModel = createViewModel(currentLocationProvider: { here })
        #expect(viewModel.selectedOrigin == nil)

        let task = viewModel.retryAutoOriginIfAuthorized(
            previousStatus: .notDetermined,
            status: .authorizedWhenInUse
        )
        await task?.value

        #expect(viewModel.selectedOrigin?.title == "Here")
    }

    @Test("retryAutoOriginIfAuthorized ignores the initial replay, denied statuses, and a chosen origin")
    func retryAutoOriginSkipsNonGrantedTransitions() async {
        let here = TestHelpers.location(title: "Here")
        let chosen = TestHelpers.location(title: "Chosen")
        let viewModel = createViewModel(currentLocationProvider: { here })

        // The publisher replays the current value on subscription; not a transition.
        #expect(viewModel.retryAutoOriginIfAuthorized(
            previousStatus: nil,
            status: .authorizedWhenInUse
        ) == nil)
        #expect(viewModel.retryAutoOriginIfAuthorized(
            previousStatus: .notDetermined,
            status: .denied
        ) == nil)
        #expect(viewModel.selectedOrigin == nil)

        viewModel.selectedOrigin = chosen
        #expect(viewModel.retryAutoOriginIfAuthorized(
            previousStatus: .notDetermined,
            status: .authorizedWhenInUse
        ) == nil)
        #expect(viewModel.selectedOrigin == chosen)
    }

    // MARK: - Trip Options Persistence Tests

    private final class SaveGate: @unchecked Sendable {
        private let lock = NSLock()
        private var saved: [TripOptions] = []
        private var startedFirst = false
        private var firstStartedContinuation: CheckedContinuation<Void, Never>?
        private var releaseFirstContinuation: CheckedContinuation<Void, Never>?
        private var releasedFirst = false

        var savedSnapshots: [TripOptions] {
            lock.withLock { saved }
        }

        func waitUntilFirstStarted() async {
            await withCheckedContinuation { continuation in
                let alreadyStarted = lock.withLock {
                    if startedFirst {
                        return true
                    }
                    firstStartedContinuation = continuation
                    return false
                }
                if alreadyStarted {
                    continuation.resume()
                }
            }
        }

        func releaseFirst() {
            let continuation: CheckedContinuation<Void, Never>? = lock.withLock {
                releasedFirst = true
                let pending = releaseFirstContinuation
                releaseFirstContinuation = nil
                return pending
            }
            continuation?.resume()
        }

        func record(_ options: TripOptions) async {
            let isFirst = lock.withLock {
                if !startedFirst {
                    startedFirst = true
                    let started = firstStartedContinuation
                    firstStartedContinuation = nil
                    started?.resume()
                    return true
                }
                return false
            }

            if isFirst {
                await withCheckedContinuation { continuation in
                    let alreadyReleased = lock.withLock {
                        if releasedFirst {
                            return true
                        }
                        releaseFirstContinuation = continuation
                        return false
                    }
                    if alreadyReleased {
                        continuation.resume()
                    }
                }
            }

            lock.withLock {
                saved.append(options)
            }
        }
    }

    @Test("Rapid trip option changes save in order so the final combination wins")
    func tripOptionSavesAreSerialized() async {
        let gate = SaveGate()
        let viewModel = createViewModel { options in
            await gate.record(options)
        }

        viewModel.isWheelchairAccessible = true
        await gate.waitUntilFirstStarted()

        viewModel.maxWalkingDistance = .halfMile
        viewModel.routePreference = .fewestTransfers

        #expect(gate.savedSnapshots.isEmpty)

        gate.releaseFirst()
        await viewModel.saveTripOptionsTask?.value

        let final = gate.savedSnapshots.last
        #expect(gate.savedSnapshots.count == 3)
        #expect(final?.isWheelchairAccessible == true)
        #expect(final?.maxWalkingDistance == .halfMile)
        #expect(final?.routePreference == .fewestTransfers)
    }

    @Test("resetTripPlanner does not trigger redundant trip option saves")
    func resetTripPlannerDoesNotTriggerSpuriousSaves() async {
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            func increment() { lock.withLock { count += 1 } }
            var value: Int { lock.withLock { count } }
        }

        let saves = Counter()
        let viewModel = createViewModel { _ in
            saves.increment()
        }

        viewModel.resetTripPlanner()
        await viewModel.saveTripOptionsTask?.value

        #expect(saves.value == 0)
    }

    @Test("resetTripPlanner preserves in-flight trip option saves instead of overwriting them with stale defaults")
    func resetTripPlannerPreservesInFlightTripOptionsSave() async {
        let gate = SaveGate()
        let viewModel = createViewModel { options in
            await gate.record(options)
        }

        viewModel.isWheelchairAccessible = true
        await gate.waitUntilFirstStarted()

        // Reset before the detached save completes; UserDefaults still has no saved options.
        viewModel.resetTripPlanner()

        gate.releaseFirst()
        await viewModel.saveTripOptionsTask?.value

        #expect(viewModel.isWheelchairAccessible == true)
        #expect(gate.savedSnapshots.count == 1)
        #expect(gate.savedSnapshots.last?.isWheelchairAccessible == true)
    }

    // MARK: - Fallback Request Clock Tests

    @Test("Fallback request date and time share one instant across midnight")
    func fallbackDateTimeUsesSingleInstant() {
        let beforeMidnight = Date(timeIntervalSince1970: 1_798_588_799) // 2026-12-29 23:59:59 UTC
        let afterMidnight = Date(timeIntervalSince1970: 1_798_588_801)  // 2026-12-30 00:00:01 UTC
        let instants = [beforeMidnight, afterMidnight]
        var index = 0
        let clock: () -> Date = {
            defer { index += 1 }
            return instants[min(index, instants.count - 1)]
        }

        let viewModel = createViewModel()
        viewModel.timePreference = .departAt
        viewModel.departureDate = nil
        viewModel.departureTime = nil

        let (departDate, departTime) = viewModel.getRequestDateTime(now: clock)
        #expect(index == 1)
        #expect(departDate == beforeMidnight)
        #expect(departTime == beforeMidnight)

        index = 0
        viewModel.timePreference = .arriveBy
        let (arriveDate, arriveTime) = viewModel.getRequestDateTime(now: clock)
        #expect(index == 1)
        #expect(arriveDate == beforeMidnight)
        #expect(arriveTime == beforeMidnight)

        index = 0
        viewModel.departureDate = beforeMidnight
        viewModel.departureTime = afterMidnight
        let (explicitDate, explicitTime) = viewModel.getRequestDateTime(now: clock)
        #expect(index == 0)
        #expect(explicitDate == beforeMidnight)
        #expect(explicitTime == afterMidnight)
    }
}
