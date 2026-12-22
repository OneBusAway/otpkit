//
//  TripPlannerViewModel.swift
//  OTPKit
//
//  Created by Manu on 2025-07-05.
//

import Foundation
import CoreLocation
import MapKit
import SwiftUI
import OSLog

// swiftlint:disable file_length
/// Main view model for handling trip planning functionality
/// Manages location selection, transport modes, API calls, and UI state
@MainActor
public class TripPlannerViewModel: ObservableObject {
    // MARK: - Published Properties

    /// Currently active sheet being presented
    @Published var activeSheet: Sheet?
    /// Selected origin location for the trip
    @Published var selectedOrigin: Location?
    /// Selected destination location for the trip
    @Published var selectedDestination: Location?
    /// Currently selected transport mode (transit, walk, bike, car)
    @Published var selectedTransportMode: TransportMode = .transit
    /// User-selected departure time
    @Published var departureTime: Date?
    /// User-selected departure date
    @Published var departureDate: Date?
    /// An intermediate coordinate every planned trip must pass through — e.g. a rental
    /// vehicle's location for "plan a trip using this bike". Cleared on reset.
    @Published var viaPoint: CLLocationCoordinate2D?

    // MARK: - Advanced Options

    /// Whether the route should be wheelchair accessible
    @Published var isWheelchairAccessible: Bool = false {
        didSet {
            if isInitializationComplete {
                saveTripOptions()
            }
        }
    }

    /// Maximum walking distance preference
    @Published var maxWalkingDistance: WalkingDistance = .oneMile {
        didSet {
            if isInitializationComplete {
                saveTripOptions()
            }
        }
    }

    /// Time preference (leave now, depart at, arrive by)
    @Published var timePreference: TimePreference = .leaveNow

    /// Route optimization preference
    @Published var routePreference: RoutePreference = .fastestTrip {
        didSet {
            if isInitializationComplete {
                saveTripOptions()
            }
        }
    }

    /// Loading state for API calls
    @Published var isLoading = false

    /// Handle to the in-flight trip planning task, if any.
    /// Exposed so callers (and tests) can deterministically await completion
    /// instead of polling `isLoading`.
    private(set) var activePlanTask: Task<Void, Never>?

    /// Response from the OTP API containing trip plans
    @Published var tripPlanResponse: OTPResponse?

    /// Error message to display to user
    @Published var errorMessage: String?

    /// Whether to show error alert
    @Published var showingError = false

    /// Currently previewed itinerary for map display
    @Published var selectedItinerary: Itinerary?

    // MARK: - Configuration

    /// OTP configuration containing server URL and enabled transport modes
    let config: OTPConfiguration

    /// API service for making trip planning requests
    private let apiService: APIService

    /// Map coordinator for managing map operations
    private let mapCoordinator: MapCoordinator

    /// NotificationCenter object for sending notifications.
    let notificationCenter: NotificationCenter

    /// The planner that owns this view model, which every notification names as its
    /// object. Weak because the planner holds this view model strongly.
    weak var owner: TripPlanner?

    private let currentLocationProvider: @MainActor () async -> Location?

    private var resetCount = 0

    /// Flag to prevent saving during initialization
    private var isInitializationComplete = false

    /// Initialize with OTP configuration, API service, and map coordinator
    init(
        config: OTPConfiguration,
        apiService: APIService,
        mapCoordinator: MapCoordinator,
        notificationCenter: NotificationCenter = NotificationCenter.default,
        currentLocationProvider: @escaping @MainActor () async -> Location? = {
            await LocationManager.shared.getCurrentLocation()
        }
    ) {
        self.config = config
        self.apiService = apiService
        self.mapCoordinator = mapCoordinator
        self.notificationCenter = notificationCenter
        self.currentLocationProvider = currentLocationProvider

        // Set the first *available* transport mode as default, fallback to transit.
        // (Static helper because computed properties aren't usable until init completes.)
        self.selectedTransportMode = Self.defaultTransportMode(config: config, apiService: apiService)

        // Load saved trip options from UserDefaults
        if let savedOptions = UserDefaultsServices.shared.loadTripOptions() {
            self.isWheelchairAccessible = savedOptions.isWheelchairAccessible
            self.maxWalkingDistance = savedOptions.maxWalkingDistance
            self.routePreference = savedOptions.routePreference
        }

        // Mark initialization as complete to enable saving
        self.isInitializationComplete = true
    }

    // MARK: - Computed Properties

    /// Title for the selected origin or a placeholder if it is nil
    var selectedOriginTitle: String {
        selectedOrigin?.title ?? OTPLoc("bottom.choose_origin", comment: "Placeholder when no origin is chosen")
    }

    /// Title for the selected destination or a placeholder if it is nil
    var selectedDestinationTitle: String {
        selectedDestination?.title ?? OTPLoc("bottom.choose_destination", comment: "Placeholder when no destination is chosen")
    }

    /// Returns true if both origin and destination are selected
    var canPlanTrip: Bool {
        selectedOrigin != nil && selectedDestination != nil
    }

    /// Transport modes the UI should offer: the configured modes, minus any the
    /// injected API service cannot support. `.bikeRental` is part of the GraphQL-era
    /// rental feature set (browse layer + rental trip modes ship together), so it is
    /// hidden unless the service provides vehicle rental support — a REST-only host
    /// never sees rental UI. This is the single source of truth for mode lists;
    /// read `config.enabledTransportModes` only for raw configuration.
    var availableTransportModes: [TransportMode] {
        config.enabledTransportModes.filter { Self.isModeAvailable($0, apiService: apiService) }
    }

    /// Whether the API service can actually plan trips for the given mode.
    private static func isModeAvailable(_ mode: TransportMode, apiService: APIService) -> Bool {
        !mode.requiresVehicleRentalSupport || apiService is VehicleRentalService
    }

    /// The default selected mode: the first capability-available configured mode.
    /// Must agree with `availableTransportModes` so the default is always offerable.
    private static func defaultTransportMode(config: OTPConfiguration, apiService: APIService) -> TransportMode {
        config.enabledTransportModes.first { isModeAvailable($0, apiService: apiService) } ?? .transit
    }

    /// All available itineraries from the current trip plan response
    var itineraries: [Itinerary] {
        tripPlanResponse?.plan?.itineraries ?? []
    }

    // MARK: - Transport & Time Management

    /// Update the selected transport mode
    /// - Parameter mode: The transport mode to select
    func selectTransportMode(_ mode: TransportMode) {
        // A via point exists to route through a specific rental vehicle. A rider who
        // switches modes has abandoned that plan — keeping the via would silently
        // force every later trip through a detour with no visible cause.
        if mode != selectedTransportMode {
            viaPoint = nil
            invalidateTripPlan()
        }
        selectedTransportMode = mode
    }

    /// Update the departure time for the trip
    /// - Parameter time: The selected departure time
    func updateDepartureTime(_ time: Date) {
        departureTime = time
    }

    // MARK: - Trip Planning

    /// Plan a trip using the current origin, destination,
    /// Plans a trip using the current origin, destination, and transport mode settings.
    /// Makes an API call to the OTP server and updates the UI state accordingly.
    func planTrip() {
        // Validate that we have required locations
        guard let origin = selectedOrigin, let destination = selectedDestination else {
            showError(OTPKitError.missingOriginOrDestination.displayMessage)
            return
        }

        // Determine date and time based on time preference
        let (requestDate, requestTime) = getRequestDateTime()

        // Create trip plan request
        let request = TripPlanRequest(
            origin: origin.coordinate,
            destination: destination.coordinate,
            date: requestDate,
            time: requestTime,
            transportModes: selectedTransportMode.apiModes,
            maxWalkDistance: maxWalkingDistance.meters,
            wheelchairAccessible: isWheelchairAccessible,
            arriveBy: timePreference == .arriveBy,
            viaPoint: viaPoint,
            routePreference: routePreference
        )

        // Start loading state
        isLoading = true
        errorMessage = nil
        showingError = false

        // A newer plan supersedes any request still in flight; its late response must not
        // overwrite this one's results or notify the host about stale endpoints.
        activePlanTask?.cancel()
        activePlanTask = Task {
            do {
                let response = try await apiService.fetchPlan(request)
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.handlePlanResponse(response, for: request)
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.handleError(error)
                }
            }
        }
    }

    // MARK: - Sheet Presentation

    /// Show a new sheet by assigning it
    /// - Parameter sheet: The enum value of the sheet to present
    func presentSheet(_ sheet: Sheet) {
        activeSheet = sheet
    }

    /// Close any currently shown sheet
    func dismissSheet() {
        activeSheet = nil
    }

    // MARK: - Private Helpers

    /// Determines the appropriate date and time for the trip request based on time preference
    /// - Returns: A tuple containing the date and time to use for the request
    private func getRequestDateTime() -> (Date, Date) {
        switch timePreference {
        case .leaveNow:
            // Use current date and time
            let now = Date()
            return (now, now)
        case .departAt, .arriveBy:
            // Use stored departure date and time, fallback to current if nil
            let requestDate = departureDate ?? Date()
            let requestTime = departureTime ?? Date()
            return (requestDate, requestTime)
        }
    }

    private func handlePlanResponse(_ response: OTPResponse, for request: TripPlanRequest) {
        isLoading = false

        if let error = response.error {
            Logger.main.error("Planner Error: \(error.message)")
            Logger.main.error("Planner Error Code: \(error.messageCode.rawValue)")

            tripPlanResponse = nil
            showError(error.messageCode.displayMessage)
            postTripPlanEmpty(reason: Notifications.tripPlanEmptyReasonError, for: request)
        } else {
            // Classify from the response itself: an itinerariesUpdated observer may change state.
            let isEmpty = response.plan?.itineraries.isEmpty ?? true
            tripPlanResponse = response
            if !isEmpty {
                HapticManager.shared.success()
            }
            post(Notifications.itinerariesUpdated)
            if isEmpty {
                postTripPlanEmpty(reason: Notifications.tripPlanEmptyReasonEmpty, for: request)
            }
        }
    }

    private func handleError(_ error: Error) {
        let otpError = error as? OTPKitError ?? OTPKitError.tripPlanningFailed(error.localizedDescription)
        isLoading = false
        clearTripPlanResults()
        showError(otpError.displayMessage)
    }

    private func showError(_ message: String) {
        errorMessage = message
        showingError = true
    }

    // MARK: - Preview Management

    /// Clear the current route preview from the map
    func clearPreview() {
        let previewed = mapCoordinator.displayedItinerary
        selectedItinerary = nil
        mapCoordinator.clearRoute()
        post(Notifications.itineraryPreviewEnded, itinerary: previewed)
    }

    // MARK: - Action Handlers

    /// Handle itinerary selection (user wants to use this route)
    /// Shows preview on map, dismisses current sheet, and opens route details
    /// - Parameter itinerary: The selected itinerary
    func handleTripStarted(_ itinerary: Itinerary) {
        guard let selectedOrigin, let selectedDestination else {
            // TODO: consider whether we should raise an error.
            return
        }

        selectedItinerary = itinerary
        mapCoordinator.showItinerary(itinerary)

        dismissSheet()

        let trip = Trip(origin: selectedOrigin, destination: selectedDestination, itinerary: itinerary)
        presentSheet(.directions(trip))

        post(Notifications.tripStarted, itinerary: itinerary)
    }

    /// Handle itinerary preview (user wants to see route on map)
    /// Shows preview on map
    /// - Parameter itinerary: The itinerary to preview
    func handleItineraryPreview(_ itinerary: Itinerary) {
        guard let selectedOrigin, let selectedDestination else {
            // TODO: consider whether we should raise an error.
            return
        }

        presentSheet(.preview(Trip(origin: selectedOrigin, destination: selectedDestination, itinerary: itinerary)))
        post(Notifications.itineraryPreviewStarted, itinerary: itinerary)
    }

    // MARK: - Persistence

    /// Saves current trip options to UserDefaults
    /// Uses background task to avoid blocking the main thread
    private func saveTripOptions() {
        let options = TripOptions(
            isWheelchairAccessible: isWheelchairAccessible,
            maxWalkingDistance: maxWalkingDistance,
            routePreference: routePreference
        )
        // UserDefaults is thread-safe, use background task to avoid blocking main thread
        Task.detached(priority: .background) {
            UserDefaultsServices.shared.saveTripOptions(options)
        }
    }

    // MARK: - Reset Functionality

    /// Reset all trip planner state to initial values
    /// Clears locations, itineraries, and returns to clean state
    func resetTripPlanner() {
        resetCount += 1

        // Drop any plan still in flight so its response can't repopulate the cleared state.
        activePlanTask?.cancel()
        activePlanTask = nil

        // Clear location selections
        selectedOrigin = nil
        selectedDestination = nil
        viaPoint = nil

        // Clear trip planning results
        tripPlanResponse = nil
        selectedItinerary = nil

        // Reset map state
        mapCoordinator.clearRoute()
        mapCoordinator.clearLocations()

        // TODO: Notify that route preview ended

        // Clear error states
        errorMessage = nil
        showingError = false
        isLoading = false

        // Reset to default transport mode
        selectedTransportMode = Self.defaultTransportMode(config: config, apiService: apiService)

        // Reset time preferences (not persisted)
        timePreference = .leaveNow
        departureTime = nil
        departureDate = nil

        // Reload persisted options from UserDefaults (or use factory defaults if none saved)
        if let savedOptions = UserDefaultsServices.shared.loadTripOptions() {
            isWheelchairAccessible = savedOptions.isWheelchairAccessible
            maxWalkingDistance = savedOptions.maxWalkingDistance
            routePreference = savedOptions.routePreference
        } else {
            // No saved options, use factory defaults
            isWheelchairAccessible = false
            maxWalkingDistance = .oneMile
            routePreference = .fastestTrip
        }

        // Dismiss any active sheets
        activeSheet = nil
    }
}

// MARK: - Current Location & Ending a Trip

extension TripPlannerViewModel {
    /// Updates the selected origin or destination and its map pin, invalidating any
    /// stale trip plan when the endpoint actually changes.
    func setLocation(_ location: Location, for mode: LocationMode) {
        switch mode {
        case .origin:
            guard selectedOrigin != location else { return }
            selectedOrigin = location
            mapCoordinator.setOrigin(location)
        case .destination:
            guard selectedDestination != location else { return }
            selectedDestination = location
            mapCoordinator.setDestination(location)
        }

        invalidateTripPlan()
    }

    /// Handle location selection from various UI components.
    /// Updates the appropriate location (origin/destination), invalidates any stale
    /// trip plan when the endpoint changed, and moves the map camera.
    /// - Parameters:
    ///   - location: The selected location
    ///   - mode: Whether this is for origin or destination
    func handleLocationSelection(_ location: Location, for mode: LocationMode) {
        setLocation(location, for: mode)

        // Center map on the new location
        mapCoordinator.centerOn(coordinate: location.coordinate)

        // Dismiss the current sheet
        dismissSheet()
    }

    /// Drops any displayed or in-flight trip plan when the inputs it was planned for
    /// change, so stale itineraries cannot be paired with newer endpoints or options.
    func invalidateTripPlan() {
        activePlanTask?.cancel()
        activePlanTask = nil
        isLoading = false
        clearTripPlanResults()
    }

    private func clearTripPlanResults() {
        tripPlanResponse = nil
        selectedItinerary = nil

        switch activeSheet {
        case .directions, .preview:
            activeSheet = nil
        case .locationOptions, .search, .advancedOptions, .none:
            break
        }

        if let previewed = mapCoordinator.displayedItinerary {
            mapCoordinator.clearRoute()
            post(Notifications.itineraryPreviewEnded, itinerary: previewed)
            if let selectedOrigin {
                mapCoordinator.setOrigin(selectedOrigin)
            }
            if let selectedDestination {
                mapCoordinator.setDestination(selectedDestination)
            }
        }
    }

    /// Sets the current location as the origin for trip planning
    func setCurrentLocationAsOrigin() async {
        let resetCountAtStart = resetCount
        // Checked after the lookup, which can take seconds: an origin the rider
        // picked, or a reset, in the meantime wins.
        guard let currentLocation = await currentLocationProvider(),
              resetCount == resetCountAtStart,
              selectedOrigin == nil else { return }
        selectedOrigin = currentLocation
        mapCoordinator.setOrigin(currentLocation)
    }

    /// Ends the trip the rider is taking. Posts `Notifications.tripEnded`, then resets
    /// the planner. A plain reset, such as closing the planner, does not post it.
    func endTrip() async {
        post(Notifications.tripEnded, itinerary: selectedItinerary)
        resetTripPlanner()
        await setCurrentLocationAsOrigin()
    }
}
// swiftlint:enable file_length
