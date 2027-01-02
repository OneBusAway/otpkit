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
public class TripPlannerViewModel: ObservableObject { // swiftlint:disable:this type_body_length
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

    /// Response from the OTP API containing trip plans. After a page of earlier or later
    /// trips loads, its plan holds the merged list and its cursors are the next steps.
    @Published var tripPlanResponse: OTPResponse?

    /// Earlier and later trips for the results on screen, or nil without a plan.
    @Published private(set) var paging: ItineraryPaging?

    /// Handle to the in-flight page load, if any. Exposed so tests can await it.
    private(set) var activePageTask: Task<Void, Never>?

    /// Error message to display to user
    @Published var errorMessage: String?

    /// Whether to show error alert
    @Published var showingError = false

    /// Currently previewed itinerary for map display
    @Published var selectedItinerary: Itinerary?

    /// The started trip with the latest times the server has for its rides. Nil until a
    /// fetch changes a time, and while no trip is underway. The trip as planned stays in
    /// `selectedItinerary` and in the directions sheet, so neither changes identity as
    /// the times do; read the live times through `itineraryWithLiveTimes(_:)`.
    @Published private(set) var liveItinerary: Itinerary?

    /// Where the vehicle on each of the started trip's rides is, keyed by leg id. Empty
    /// while no trip is underway, and on servers without vehicle positions.
    @Published private(set) var liveVehicles: [String: LegVehicle] = [:]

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

    /// The clock, waits and lifecycle notifications that live trip times use.
    private let liveTimesEnvironment: LiveTripTimesEnvironment

    /// Fetches the started trip's times, with the trip as it was planned.
    private var liveTrip: (planned: Itinerary, times: LiveTripTimes)?

    /// The departures after the started trip's rides, which the rail shows a rider who
    /// missed one. Nil for a server that can't find them: a REST server.
    let laterDepartures: LaterDepartures?

    private var resetCount = 0

    /// Saves trip options off the main thread. Tests inject a handler to control completion order.
    private let saveTripOptionsHandler: @Sendable (TripOptions) async -> Void

    /// Handle to the latest scheduled trip-options save so writes stay serialized in change order.
    private(set) var saveTripOptionsTask: Task<Void, Never>?

    /// Latest trip options snapshot still being written off the main thread.
    private var pendingTripOptions: TripOptions?
    private var pendingTripOptionsGeneration: UInt64 = 0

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
        },
        liveTimesEnvironment: LiveTripTimesEnvironment = LiveTripTimesEnvironment(),
        saveTripOptionsHandler: @escaping @Sendable (TripOptions) async -> Void = { options in
            UserDefaultsServices.shared.saveTripOptions(options)
        }
    ) {
        self.config = config
        self.apiService = apiService
        self.mapCoordinator = mapCoordinator
        self.notificationCenter = notificationCenter
        self.currentLocationProvider = currentLocationProvider
        self.liveTimesEnvironment = liveTimesEnvironment
        self.saveTripOptionsHandler = saveTripOptionsHandler
        self.laterDepartures = (apiService as? LaterDeparturesService).map {
            LaterDepartures(service: $0, environment: liveTimesEnvironment)
        }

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

    /// Sets the intermediate via point, invalidating any trip plan that was made
    /// for different inputs. Re-applying the same coordinate leaves the plan alone.
    func setViaPoint(_ newViaPoint: CLLocationCoordinate2D?) {
        guard !Self.sameCoordinate(viaPoint, newViaPoint) else { return }
        viaPoint = newViaPoint
        invalidateTripPlan()
    }

    private static func sameCoordinate(
        _ lhs: CLLocationCoordinate2D?,
        _ rhs: CLLocationCoordinate2D?
    ) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (lhs?, rhs?):
            return lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude
        default:
            return false
        }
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

        let inputs = planInputs

        // Start loading state
        isLoading = true
        errorMessage = nil
        showingError = false

        // A newer plan supersedes any request still in flight, and any page of the old
        // results; their late responses must not overwrite this one's results or notify
        // the host about stale endpoints.
        cancelPaging()
        activePlanTask?.cancel()
        activePlanTask = Task {
            do {
                let response = try await apiService.fetchPlan(request)
                guard !Task.isCancelled else { return }
                self.handlePlanResponse(response, for: request, inputs: inputs)
            } catch {
                guard !Task.isCancelled else { return }
                self.handleError(error)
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
    func getRequestDateTime(now: () -> Date = Date.init) -> (Date, Date) {
        switch timePreference {
        case .leaveNow:
            // Use current date and time
            let instant = now()
            return (instant, instant)
        case .departAt, .arriveBy:
            // Capture a single fallback instant so date and time cannot straddle midnight.
            if let departureDate, let departureTime {
                return (departureDate, departureTime)
            }
            let instant = now()
            return (departureDate ?? instant, departureTime ?? instant)
        }
    }

    private func handlePlanResponse(
        _ response: OTPResponse,
        for request: TripPlanRequest,
        inputs: PlanInputs?
    ) {
        isLoading = false
        clearTripPlanResults()
        // A synchronous `itineraryPreviewEnded` observer inside `clearTripPlanResults()`
        // may reset, invalidate, or supersede this plan; stop before applying its response.
        guard !Task.isCancelled else { return }

        if let error = response.error {
            Logger.main.error("Planner Error: \(error.message)")
            Logger.main.error("Planner Error Code: \(error.messageCode.rawValue)")

            showError(error.messageCode.displayMessage)
            postTripPlanEmpty(reason: Notifications.tripPlanEmptyReasonError, for: request)
        } else {
            // Before the response is handled: an itinerariesUpdated observer that
            // clears the results then clears their pages with them.
            if let inputs {
                paging = ItineraryPaging(request: request, inputs: inputs, response: response)
            }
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
        guard !Task.isCancelled else { return }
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
        startLiveTimes(for: itinerary)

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
        pendingTripOptionsGeneration &+= 1
        let generation = pendingTripOptionsGeneration
        pendingTripOptions = options
        let previousTask = saveTripOptionsTask
        let handler = saveTripOptionsHandler
        // Serialize detached writes so an older snapshot can never finish after a newer one.
        saveTripOptionsTask = Task.detached(priority: .background) { [weak self] in
            await previousTask?.value
            await handler(options)
            await MainActor.run {
                guard let self, self.pendingTripOptionsGeneration == generation else { return }
                self.pendingTripOptions = nil
            }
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
        cancelPaging()
        stopLiveTimes()

        // Capture any displayed route or open preview before clearing state.
        let previewed: Itinerary?
        if let displayed = mapCoordinator.displayedItinerary {
            previewed = displayed
        } else if case .preview(let trip) = activeSheet {
            previewed = trip.itinerary
        } else {
            previewed = nil
        }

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

        // Reload persisted options (preferring any in-flight save over stale UserDefaults)
        // without re-triggering didSet saves.
        let wasInitializationComplete = isInitializationComplete
        isInitializationComplete = false
        if let savedOptions = pendingTripOptions ?? UserDefaultsServices.shared.loadTripOptions() {
            isWheelchairAccessible = savedOptions.isWheelchairAccessible
            maxWalkingDistance = savedOptions.maxWalkingDistance
            routePreference = savedOptions.routePreference
        } else {
            // No saved options, use factory defaults
            isWheelchairAccessible = false
            maxWalkingDistance = .oneMile
            routePreference = .fastestTrip
        }
        isInitializationComplete = wasInitializationComplete

        // Dismiss any active sheets
        activeSheet = nil

        if let previewed {
            post(Notifications.itineraryPreviewEnded, itinerary: previewed)
        }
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
        cancelPaging()
        tripPlanResponse = nil
        selectedItinerary = nil
        stopLiveTimes()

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

    /// Completes the auto-origin attempt after location permission becomes authorized.
    /// The first lookup only asks for permission and returns nil, so the view calls
    /// this when the authorization status changes. The started task is returned so
    /// callers (and tests) can await it.
    @discardableResult
    func retryAutoOriginIfAuthorized(
        previousStatus: CLAuthorizationStatus?,
        status: CLAuthorizationStatus
    ) -> Task<Void, Never>? {
        guard previousStatus != nil,
              status == .authorizedWhenInUse || status == .authorizedAlways,
              selectedOrigin == nil else { return nil }
        return Task { await setCurrentLocationAsOrigin() }
    }

    /// Ends the trip the rider is taking. Posts `Notifications.tripEnded`, then resets
    /// the planner. A plain reset, such as closing the planner, does not post it.
    func endTrip() async {
        post(Notifications.tripEnded, itinerary: selectedItinerary)
        resetTripPlanner()
        await setCurrentLocationAsOrigin()
    }
}
// MARK: - Earlier and Later Trips

extension TripPlannerViewModel {
    /// The inputs a plan made now would use, or nil without both ends.
    var planInputs: PlanInputs? {
        guard let selectedOrigin, let selectedDestination else { return nil }
        let usesClock = timePreference != .leaveNow
        return PlanInputs(
            originLatitude: selectedOrigin.coordinate.latitude,
            originLongitude: selectedOrigin.coordinate.longitude,
            destinationLatitude: selectedDestination.coordinate.latitude,
            destinationLongitude: selectedDestination.coordinate.longitude,
            transportMode: selectedTransportMode,
            viaLatitude: viaPoint?.latitude,
            viaLongitude: viaPoint?.longitude,
            timePreference: timePreference,
            departureDate: usesClock ? departureDate : nil,
            departureTime: usesClock ? departureTime : nil,
            wheelchairAccessible: isWheelchairAccessible,
            maxWalkingDistance: maxWalkingDistance,
            routePreference: routePreference
        )
    }

    /// Whether the results still belong to the planner's inputs, so their page cursors
    /// are still good. False as soon as any input changes.
    private var pagingIsCurrent: Bool {
        guard let paging else { return false }
        return paging.inputs == planInputs && !itineraries.isEmpty
    }

    /// Whether to offer the trips in `direction`: the server gave a cursor for them,
    /// there are trips on screen, and nothing the plan was made with has changed.
    func offersPage(_ direction: ResultsPageDirection) -> Bool {
        pagingIsCurrent && paging?.cursor(for: direction) != nil
    }

    /// The note to show beside `direction`'s button, while the results are current.
    func pageNote(_ direction: ResultsPageDirection) -> ItineraryPaging.Note? {
        pagingIsCurrent ? paging?.notes[direction] : nil
    }

    /// Loads the page of trips in `direction` and adds them to the results. One page at a
    /// time; does nothing when that page is not on offer.
    func loadPage(_ direction: ResultsPageDirection) {
        guard offersPage(direction), var paging, paging.loading == nil,
              let cursor = paging.cursor(for: direction) else { return }

        paging.loading = direction
        paging.notes[direction] = nil
        self.paging = paging

        let planID = paging.planID
        let request = paging.request.page(cursor)
        activePageTask = Task {
            do {
                let response = try await apiService.fetchPlan(request)
                await MainActor.run {
                    guard !Task.isCancelled, self.paging?.planID == planID else { return }
                    self.handlePage(response, direction: direction)
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled, self.paging?.planID == planID else { return }
                    self.handlePageFailure(error, direction: direction)
                }
            }
        }
    }

    /// Adds a page's new trips to the results.
    ///
    /// Only the list changes. The trip the rider picked, its preview, a started trip and
    /// the map stay as they are. Neither `itinerariesUpdated` nor `tripPlanEmpty` is
    /// posted: both mean a new plan arrived, and a host acts on them (OBA iOS moves its
    /// planner panel to full height and clears its on-demand card), which a rider who
    /// asked for later trips must not see.
    private func handlePage(_ response: OTPResponse, direction: ResultsPageDirection) {
        guard var paging, let current = tripPlanResponse, let plan = current.plan else { return }
        if let error = response.error, error.messageCode.isRetryablePageError {
            handlePageFailure(
                OTPKitError.tripPlanningFailed("\(error.messageCode.rawValue): \(error.message)"),
                direction: direction
            )
            return
        }
        paging.loading = nil

        let page = response.error == nil ? (response.plan?.itineraries ?? []) : []
        let merge = ItineraryPaging.merged(
            plan.itineraries, page: page, direction: direction, arriveBy: paging.request.arriveBy
        )
        paging.takeCursor(for: direction, from: response)
        paging.notes[direction] = merge.added == 0 ? .noneFound : nil

        if merge.added > 0 {
            tripPlanResponse = OTPResponse(
                requestParameters: current.requestParameters,
                plan: Plan(date: plan.date, from: plan.from, to: plan.to, itineraries: merge.itineraries),
                error: current.error,
                previousPageCursor: paging.cursor(for: .earlier),
                nextPageCursor: paging.cursor(for: .later)
            )
        }
        self.paging = paging
        announce(ResultsPageText.announcement(added: merge.added, direction: direction))
    }

    private func handlePageFailure(_ error: Error, direction: ResultsPageDirection) {
        Logger.main.warning("Could not load a page of trips: \(error.localizedDescription)")
        guard var paging else { return }
        paging.loading = nil
        paging.notes[direction] = .failed
        self.paging = paging
        announce(ResultsPageText.note(.failed, direction: direction))
    }

    /// Drops the pages of the results on screen and any page still loading.
    private func cancelPaging() {
        activePageTask?.cancel()
        activePageTask = nil
        paging = nil
    }

    private func announce(_ message: String) {
        AccessibilityNotification.Announcement(message).post()
    }
}

// MARK: - Live Trip Times

extension TripPlannerViewModel {
    /// `itinerary` with the latest times the server has for it, when it is the trip the
    /// rider started, and as it is otherwise.
    func itineraryWithLiveTimes(_ itinerary: Itinerary) -> Itinerary {
        guard let liveItinerary, liveTrip?.planned == itinerary else { return itinerary }
        return liveItinerary
    }

    /// Tells the started trip's live times whether its directions are on screen, so they
    /// are fetched only while someone can see them.
    func setLiveTimesOnScreen(_ onScreen: Bool) {
        liveTrip?.times.setOnScreen(onScreen)
    }

    /// The running fetches of the started trip's times, for tests to wait on.
    var liveTimesTask: Task<Void, Never>? {
        liveTrip?.times.runningTask
    }

    /// Starts fetching the started trip's times. A REST server can't fetch legs, so its
    /// trips keep their planned times, as they always have.
    private func startLiveTimes(for itinerary: Itinerary) {
        stopLiveTimes()
        guard let service = apiService as? LegTimesService else { return }

        let times = LiveTripTimes(
            itinerary: itinerary,
            service: service,
            environment: liveTimesEnvironment,
            onVehicles: { [weak self] vehicles in
                self?.showLiveVehicles(vehicles)
            },
            onUpdate: { [weak self] current in
                self?.liveItinerary = current
            }
        )
        liveTrip = (planned: itinerary, times: times)
        times.start()
    }

    private func stopLiveTimes() {
        liveTrip?.times.stop()
        liveTrip = nil
        laterDepartures?.clear()
        if liveItinerary != nil {
            liveItinerary = nil
        }
        if !liveVehicles.isEmpty {
            liveVehicles = [:]
            mapCoordinator.showVehicles([])
        }
    }

    /// Shows the started trip's vehicles in its directions and on the map.
    private func showLiveVehicles(_ vehicles: [String: LegVehicle]) {
        guard let planned = liveTrip?.planned else { return }
        liveVehicles = vehicles
        mapCoordinator.showVehicles(Self.vehicleMarkers(for: planned, vehicles: vehicles))
    }

    /// A map marker for each of `itinerary`'s rides that has a vehicle in `vehicles`,
    /// in the ride's route colors.
    static func vehicleMarkers(for itinerary: Itinerary, vehicles: [String: LegVehicle]) -> [VehicleMarker] {
        itinerary.legs.enumerated().compactMap { index, leg in
            guard let id = leg.id, let vehicle = vehicles[id] else { return nil }
            return VehicleMarker(
                identifier: "vehicle_\(index)",
                coordinate: vehicle.coordinate,
                title: RailText.vehicleMapTitle(vehicle),
                routeName: leg.riderFacingRouteName,
                routeBackgroundColor: leg.routeColor.flatMap { UIColor(hex: $0) },
                routeTextColor: leg.routeTextColor.flatMap { UIColor(hex: $0) }
            )
        }
    }
}

// swiftlint:enable file_length
