//
//  LocationManager.swift
//  OTPKit
//
//  Created by Manu on 2025-07-14.
//

import Foundation
import CoreLocation
import Combine
import OSLog

// Singleton manager to handle CoreLocation tasks across the app
public class LocationManager: NSObject, ObservableObject {
    public static let shared = LocationManager()

    static let defaultMaxLocationAge: TimeInterval = 30
    static let defaultRequestTimeout: TimeInterval = 5

    private struct PendingLocationRequest {
        let continuation: CheckedContinuation<CLLocation?, Never>
        var timeoutTask: Task<Void, Never>?
    }

    private let geocoder = CLGeocoder()
    private let locationManager: CLLocationManager?
    private let maxLocationAge: TimeInterval
    private let requestTimeout: TimeInterval
    private let now: () -> Date
    private let requestLocationAction: (() -> Void)?
    private let requestPermissionAction: (() -> Void)?

    @MainActor private var pendingRequests: [UUID: PendingLocationRequest] = [:]

    @MainActor var pendingRequestCount: Int { pendingRequests.count }

    // Publishes the user’s current location updates
    @Published public var currentLocation: CLLocation?
    // Publishes the current permission/authorization status
    @Published public var authorizationStatus: CLAuthorizationStatus = .notDetermined
    // Publishes any error encountered during location updates
    @Published public var locationError: Error?

    public override init() {
        self.locationManager = CLLocationManager()
        self.maxLocationAge = Self.defaultMaxLocationAge
        self.requestTimeout = Self.defaultRequestTimeout
        self.now = Date.init
        self.requestLocationAction = nil
        self.requestPermissionAction = nil
        super.init()
        setupLocationManager()
    }

    /// Internal initializer for unit tests: skips CoreLocation setup so tests are
    /// isolated from simulator authorization callbacks and hardware timers.
    init(
        authorizationStatus: CLAuthorizationStatus = .notDetermined,
        maxLocationAge: TimeInterval = LocationManager.defaultMaxLocationAge,
        requestTimeout: TimeInterval = LocationManager.defaultRequestTimeout,
        now: @escaping () -> Date = Date.init,
        requestLocationAction: (() -> Void)? = nil,
        requestPermissionAction: (() -> Void)? = nil
    ) {
        self.locationManager = nil
        self.maxLocationAge = maxLocationAge
        self.requestTimeout = requestTimeout
        self.now = now
        self.requestLocationAction = requestLocationAction
        self.requestPermissionAction = requestPermissionAction
        super.init()
        self.authorizationStatus = authorizationStatus
    }

    private func setupLocationManager() {
        guard let locationManager else { return }
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        authorizationStatus = locationManager.authorizationStatus
    }

    public func requestLocationPermission() {
        if let requestPermissionAction {
            requestPermissionAction()
        } else {
            locationManager?.requestWhenInUseAuthorization()
        }
    }

    public func startLocationUpdates() {
        guard authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways else {
            requestLocationPermission()
            return
        }
        locationManager?.startUpdatingLocation()
    }

    public func stopLocationUpdates() {
        locationManager?.stopUpdatingLocation()
    }

    @MainActor
    public func reverseGeocode(coordinate: CLLocationCoordinate2D) async -> Location? {
        let clLocation = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)

        do {
            let placemarks = try await geocoder.reverseGeocodeLocation(clLocation)
            guard let placemark = placemarks.first else { return nil }

            let title = formatTitle(from: placemark)
            let subtitle = formatSubtitle(from: placemark, title: title)

            return Location(
                title: title,
                subTitle: subtitle,
                latitude: coordinate.latitude,
                longitude: coordinate.longitude
            )
        } catch {
            Logger.main.warning("Geocoding failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Formatting Helpers

    private func formatTitle(from placemark: CLPlacemark) -> String {
        if let pointOfInterest = placemark.areasOfInterest?.first {
            // Use POI name (e.g., "Starbucks", "Central Park")
            return pointOfInterest
        } else if let name = placemark.name,
                  !name.contains(placemark.thoroughfare ?? "") {
            // Use place name if it's not just the street address
            return name
        } else {
            // Fall back to street address
            let streetComponents = [placemark.subThoroughfare, placemark.thoroughfare]
                .compactMap { $0 }
            return streetComponents.isEmpty
                ? OTPLoc("location.unknown_place", comment: "Title for a place whose street address can't be resolved")
                : streetComponents.joined(separator: " ")
        }
    }

    private func formatSubtitle(from placemark: CLPlacemark, title: String) -> String {
        var components: [String] = []

        // Add street address if different from title
        let streetComponents = [placemark.subThoroughfare, placemark.thoroughfare]
            .compactMap { $0 }
        let streetAddress = streetComponents.joined(separator: " ")

        if !streetAddress.isEmpty && title != streetAddress {
            components.append(streetAddress)
        }

        // Add area info (neighborhood, city)
        if let subLocality = placemark.subLocality {
            components.append(subLocality)
        }
        if let locality = placemark.locality {
            components.append(locality)
        }

        return components.isEmpty
            ? OTPLoc("location.no_address", comment: "Shown when a place has no resolvable address")
            : components.joined(separator: ", ")
    }

    // MARK: - Current Location

    @MainActor
    public func getCurrentLocation() async -> Location? {
        if let location = currentLocation, isFresh(location) {
            return Location.currentLocation(from: location.coordinate)
        }

        guard authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways else {
            requestLocationPermission()
            return nil
        }

        guard let location = await requestFreshLocation() else { return nil }
        return Location.currentLocation(from: location.coordinate)
    }

    private func isFresh(_ location: CLLocation) -> Bool {
        let age = now().timeIntervalSince(location.timestamp)
        return location.horizontalAccuracy >= 0 && age >= 0 && age <= maxLocationAge
    }

    @MainActor
    private func requestFreshLocation() async -> CLLocation? {
        guard !Task.isCancelled else { return nil }

        let id = UUID()
        let timeout = requestTimeout

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }

                let shouldRequest = pendingRequests.isEmpty
                pendingRequests[id] = PendingLocationRequest(continuation: continuation)

                if shouldRequest {
                    if let requestLocationAction {
                        requestLocationAction()
                    } else {
                        locationManager?.requestLocation()
                    }
                }

                // `requestLocationAction` may have resolved this waiter synchronously in tests.
                guard pendingRequests[id] != nil else { return }

                pendingRequests[id]?.timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(timeout))
                    guard !Task.isCancelled else { return }
                    self?.resolvePendingRequest(id: id, with: nil)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.resolvePendingRequest(id: id, with: nil)
            }
        }
    }

    @MainActor
    private func resolvePendingRequest(id: UUID, with location: CLLocation?) {
        guard let request = pendingRequests.removeValue(forKey: id) else { return }
        request.timeoutTask?.cancel()
        request.continuation.resume(returning: location)
    }

    @MainActor
    private func resolveAllPendingRequests(with location: CLLocation?) {
        let requests = pendingRequests
        pendingRequests.removeAll()
        for request in requests.values {
            request.timeoutTask?.cancel()
            request.continuation.resume(returning: location)
        }
    }

    private func performOnMainActor(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated(work)
            }
        }
    }
}

// MARK: - CLLocationManagerDelegate
extension LocationManager: CLLocationManagerDelegate {
    public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async {
            self.authorizationStatus = manager.authorizationStatus
        }

        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.startUpdatingLocation()
        case .denied, .restricted:
            DispatchQueue.main.async {
                self.locationError = CLError(.locationUnknown)
            }
        case .notDetermined:
            break
        @unknown default:
            break
        }
    }

    public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        // Accept whatever fix CoreLocation delivers (including an occasional older fix
        // or an overlapping `startUpdatingLocation()` callback) as the best available
        // result for pending one-shot requests.
        performOnMainActor {
            self.currentLocation = location
            self.locationError = nil
            self.resolveAllPendingRequests(with: location)
        }
        manager.stopUpdatingLocation()
    }

    public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        performOnMainActor {
            self.locationError = error
            self.resolveAllPendingRequests(with: nil)
        }
        manager.stopUpdatingLocation()
    }
}
