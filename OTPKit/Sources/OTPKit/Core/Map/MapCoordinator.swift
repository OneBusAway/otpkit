//
//  MapCoordinator.swift
//  OTPKit
//
//  Created by OTPKit on 2025-09-02.
//

import Foundation
import CoreLocation
import MapKit
import SwiftUI
import OSLog

// swiftlint:disable file_length

/// Coordinates all map operations between OTPKit and the external map provider
/// This class manages routes, annotations, and user interactions with the map
@MainActor
public class MapCoordinator: ObservableObject { // swiftlint:disable:this type_body_length
    let originIdentifier = "origin"
    let destinationIdentifier = "destination"
    // MARK: - Properties
    private let mapProvider: OTPMapProvider
    private let locationManager = LocationManager.shared
    /// Currently displayed itinerary on the map
    @Published public var displayedItinerary: Itinerary?
    /// Whether a route is currently being displayed
    @Published public var isShowingRoute: Bool = false

    /// Current map region
    @Published public var currentRegion: MKCoordinateRegion?

    /// The live vehicles drawn over `displayedItinerary`.
    private(set) var vehicleMarkers: [VehicleMarker] = []

    // MARK: - Constants

    private enum Constants {
        static let routeLineWidth: CGFloat = 4.0
        static let routeHaloWidth: CGFloat = 6.0
        static let mapPadding: CGFloat = 50.0
    }

    // MARK: - Initialization

    /// Creates a new map coordinator with the provided map provider
    /// - Parameter mapProvider: The map provider to coordinate
    public init(mapProvider: OTPMapProvider) {
        self.mapProvider = mapProvider
        setupMapInteractions()
    }

    private func setupMapInteractions() {
        // Set up tap handler for location selection
        mapProvider.onMapTap { [weak self] coordinate in
            self?.handleMapTap(at: coordinate)
        }

        // Set up annotation selection handler
        mapProvider.onAnnotationSelected { [weak self] identifier in
            self?.handleAnnotationSelected(identifier: identifier)
        }
    }

    // MARK: - Route Display

    /// Displays an itinerary route on the map
    /// - Parameter itinerary: The itinerary to display
    public func showItinerary(_ itinerary: Itinerary) {
        // Drawing the same trip again (the directions sheet does, at its full height)
        // keeps its vehicles; any other trip has none of them.
        let keptVehicles = displayedItinerary == itinerary ? vehicleMarkers : []
        clearRoute()

        displayedItinerary = itinerary
        isShowingRoute = true

        // Add route segments for each leg
        for (index, leg) in itinerary.legs.enumerated() {
            if let coordinates = leg.decodePolyline(), !coordinates.isEmpty {
                // Use route-specific color if available, otherwise fall back to mode color
                let legColor = leg.routeUIColor ?? colorForTransportMode(leg.mode)
                let dashPattern = dashPatternForTransportMode(leg.mode)

                // Add white halo for better visibility
                mapProvider.addRoute(
                    coordinates: coordinates,
                    color: .white.opacity(0.8),
                    lineWidth: Constants.routeHaloWidth,
                    identifier: "halo_leg_\(index)",
                    lineDashPattern: dashPattern
                )

                // Add colored route
                mapProvider.addRoute(
                    coordinates: coordinates,
                    color: legColor,
                    lineWidth: Constants.routeLineWidth,
                    identifier: "leg_\(index)",
                    lineDashPattern: dashPattern
                )

                // Add mode icon at midpoint
                addTransportModeAnnotation(for: leg, index: index, coordinates: coordinates)

                // Add station annotations
                addStationAnnotations(for: leg, index: index, totalLegs: itinerary.legs.count)
            }
        }

        // After the stops, so each vehicle is drawn above the ones it passes.
        showVehicles(keptVehicles)

        // Fit all routes in view
        fitRoutesInView(itinerary: itinerary)
    }

    /// Clears the currently displayed route from the map
    public func clearRoute() {
        mapProvider.clearAllRoutes()
        mapProvider.clearAllAnnotations()
        displayedItinerary = nil
        isShowingRoute = false
        vehicleMarkers = []
    }

    // MARK: - Live Vehicles

    /// Replaces the live vehicles drawn over the trip with `markers`. An empty list
    /// takes them all off.
    func showVehicles(_ markers: [VehicleMarker]) {
        for marker in vehicleMarkers {
            mapProvider.removeAnnotation(identifier: marker.identifier)
        }
        vehicleMarkers = markers
        for marker in markers {
            mapProvider.addAnnotation(
                coordinate: marker.coordinate,
                title: marker.title,
                subtitle: nil,
                identifier: marker.identifier,
                type: .transitVehicle,
                routeName: marker.routeName,
                routeBackgroundColor: marker.routeBackgroundColor,
                routeTextColor: marker.routeTextColor
            )
        }
    }

    // MARK: - Location Management

    /// Sets an origin location on the map
    /// - Parameter location: The origin location
    public func setOrigin(_ location: Location) {
        mapProvider.addAnnotation(
            coordinate: location.coordinate,
            title: location.title,
            subtitle: location.subTitle,
            identifier: originIdentifier,
            type: .origin,
            routeName: nil,
            routeBackgroundColor: nil,
            routeTextColor: nil
        )
    }

    /// Sets a destination location on the map
    /// - Parameter location: The destination location
    public func setDestination(_ location: Location) {
        mapProvider.addAnnotation(
            coordinate: location.coordinate,
            title: location.title,
            subtitle: location.subTitle,
            identifier: destinationIdentifier,
            type: .destination,
            routeName: nil,
            routeBackgroundColor: nil,
            routeTextColor: nil
        )
    }

    /// Clears origin and destination from the map
    public func clearLocations() {
        mapProvider.removeAnnotation(identifier: originIdentifier)
        mapProvider.removeAnnotation(identifier: destinationIdentifier)
    }

    // MARK: - Camera Control

    /// Centers the map on a specific coordinate
    /// - Parameters:
    ///   - coordinate: The coordinate to center on
    ///   - animated: Whether to animate the movement
    public func centerOn(coordinate: CLLocationCoordinate2D, animated: Bool = true) {
        let region = MKCoordinateRegion(
            center: coordinate,
            latitudinalMeters: 1000,
            longitudinalMeters: 1000
        )
        mapProvider.setRegion(region, animated: animated)
    }

    /// Centers the map on the user's current location
    /// - Parameter animated: Whether to animate the movement
    public func centerOnUserLocation(animated: Bool = true) {
        mapProvider.centerOnUserLocation(animated: animated)
    }

    /// Focuses the map on a specific leg, showing the entire leg route
    /// - Parameters:
    ///   - leg: The leg to focus on
    ///   - bottomPadding: Additional bottom padding to account for overlays like sheets (default: 0)
    ///   - animated: Whether to animate the movement (default: true)
    public func focusOnLeg(_ leg: Leg, bottomPadding: CGFloat = 0, animated: Bool = true) {
        let mapRect = leg.polylineMapRect

        // Only reject null rects (empty/invalid polyline). Straight N-S or E-W legs
        // have zero width or height (so `isEmpty` is true) yet still have a valid span.
        guard !mapRect.isNull else {
            Logger.main.warning("focusOnLeg: No coordinates available for leg")
            return
        }

        // Add padding to ensure route is fully visible
        // Use additional bottom padding to account for sheets or other UI overlays
        let padding = UIEdgeInsets(
            top: Constants.mapPadding * 2,
            left: Constants.mapPadding * 2,
            bottom: Constants.mapPadding * 2 + bottomPadding,
            right: Constants.mapPadding * 2
        )

        mapProvider.setVisibleMapRect(mapRect, edgePadding: padding, animated: animated)
    }

    // MARK: - User Location

    /// Shows or hides the user location on the map
    /// - Parameter show: Whether to show the user location
    public func showUserLocation(_ show: Bool) {
        mapProvider.showUserLocation(show)
    }

    // MARK: - Private Methods

    private func colorForTransportMode(_ mode: String) -> Color {
        switch mode.uppercased() {
        case "WALK":
            return .gray
        case "BUS", "TRAM", "TRAIN", "SUBWAY", "FERRY":
            return .blue
        // OTP 2.x spells bicycle legs "BICYCLE" (rental rides included); "BIKE" is
        // the OTP 1.x REST spelling.
        case "BIKE", "BICYCLE", "CAR":
            return .orange
        default:
            return .gray
        }
    }

    private func dashPatternForTransportMode(_ mode: String) -> [NSNumber]? {
        switch mode.uppercased() {
        case "WALK":
            // Apple Maps style dotted line for walking
            return [3, 10]
        default:
            // Solid line for all other transport modes
            return nil
        }
    }

    private func iconForTransportMode(_ mode: String) -> String {
        switch mode.uppercased() {
        case "WALK":
            return "figure.walk"
        case "BUS":
            return "bus"
        case "TRAM":
            return "tram"
        case "BIKE", "BICYCLE":
            return "bicycle"
        case "CAR":
            return "car"
        case "TRAIN", "SUBWAY":
            return "train.side.front.car"
        case "FERRY":
            return "ferry"
        default:
            return "questionmark"
        }
    }

    private func addTransportModeAnnotation(for leg: Leg, index: Int, coordinates: [CLLocationCoordinate2D]) {
        // Only add route legends for transit legs with route names
        guard leg.transitLeg == true,
              let routeName = leg.route,
              !routeName.isEmpty,
              coordinates.count >= 4 else {
            return
        }

        // Calculate positions at 25% and 75% along the route
        let firstIndex = coordinates.count / 4
        let secondIndex = (coordinates.count * 3) / 4

        let firstPosition = coordinates[firstIndex]
        let secondPosition = coordinates[secondIndex]

        // Convert route colors from hex to UIColor
        let backgroundColor = leg.routeColor.flatMap { UIColor(hex: $0) }
        let textColor = leg.routeTextColor.flatMap { UIColor(hex: $0) }

        // Add first route legend annotation
        mapProvider.addAnnotation(
            coordinate: firstPosition,
            title: routeName,
            subtitle: nil,
            identifier: "route_legend_\(index)_1",
            type: .routeLegend,
            routeName: routeName,
            routeBackgroundColor: backgroundColor,
            routeTextColor: textColor
        )

        // Add second route legend annotation
        mapProvider.addAnnotation(
            coordinate: secondPosition,
            title: routeName,
            subtitle: nil,
            identifier: "route_legend_\(index)_2",
            type: .routeLegend,
            routeName: routeName,
            routeBackgroundColor: backgroundColor,
            routeTextColor: textColor
        )
    }

    private func addStationAnnotations(for leg: Leg, index: Int, totalLegs: Int) {
        // Rental legs get pickup/dropoff markers; transit legs get embark/debark markers.
        if leg.isRentalRide {
            addRentalAnnotations(for: leg, index: index)
            return
        }

        // Only add embark/debark markers for transit legs
        guard leg.transitLeg == true else { return }
        // Add annotation for "from" location (embark point)
        if shouldShowStation(for: leg.from) {
            mapProvider.addAnnotation(
                coordinate: CLLocationCoordinate2D(latitude: leg.from.lat, longitude: leg.from.lon),
                title: leg.from.name,
                subtitle: nil,
                identifier: "station_from_\(index)",
                type: .embark,
                routeName: nil,
                routeBackgroundColor: nil,
                routeTextColor: nil
            )
        }

        // Add annotation for "to" location (debark point)
        if shouldShowStation(for: leg.to) {
            mapProvider.addAnnotation(
                coordinate: CLLocationCoordinate2D(latitude: leg.to.lat, longitude: leg.to.lon),
                title: leg.to.name,
                subtitle: nil,
                identifier: "station_to_\(index)",
                type: .debark,
                routeName: nil,
                routeBackgroundColor: nil,
                routeTextColor: nil
            )
        }
        // Add intermediate stop markers
            addIntermediateStopAnnotations(for: leg, index: index)
    }
    /// Marks the rental pickup and dropoff points of a rental ride leg. Rental places
    /// carry a `bikeShareId` instead of a `vertexType`/`stopId`, so the transit-station
    /// checks never match them. Only vehicles on the planned route are annotated — the
    /// browse layer is a separate surface owned by the host.
    private func addRentalAnnotations(for leg: Leg, index: Int) {
        let endpoints = [(leg.from, "rental_pickup_\(index)"), (leg.to, "rental_dropoff_\(index)")]
        for (place, identifier) in endpoints where place.bikeShareId != nil {
            mapProvider.addAnnotation(
                coordinate: CLLocationCoordinate2D(latitude: place.lat, longitude: place.lon),
                title: Leg.riderFacingName(of: place),
                subtitle: nil,
                identifier: identifier,
                type: .rentalVehicle,
                routeName: nil,
                routeBackgroundColor: nil,
                routeTextColor: nil
            )
        }
    }

    private func addIntermediateStopAnnotations(for leg: Leg, index: Int) {
        guard leg.transitLeg == true, let stops = leg.intermediateStops, !stops.isEmpty else { return }
        let routeColor = leg.routeColor.flatMap { UIColor(hex: $0) }
        for (stopIndex, stop) in stops.enumerated() {
            mapProvider.addAnnotation(
                coordinate: CLLocationCoordinate2D(latitude: stop.lat, longitude: stop.lon),
                title: stop.name, subtitle: nil,
                identifier: "intermediate_\(index)_\(stopIndex)",
                type: .intermediateStop, routeName: nil,
                routeBackgroundColor: routeColor, routeTextColor: nil)
        }
    }
    private func shouldShowStation(for place: Place) -> Bool {
        return place.vertexType == "STOP" ||
               place.vertexType == "STATION" ||
               place.stopId != nil
    }
    private func fitRoutesInView(itinerary: Itinerary) {
        Logger.main.debug("fitRoutesInView: Attempting to fit \(itinerary.legs.count) legs")

        guard let mapRect = itinerary.boundingBox else {
            Logger.main.warning("fitRoutesInView: No bounding box available")
            return
        }
        // swiftlint:disable line_length
        Logger.main.debug("fitRoutesInView: Setting visible rect - (\(mapRect.origin.x), \(mapRect.origin.y)), size: (\(mapRect.size.width), \(mapRect.size.height))")
        // swiftlint:enable line_length
        let padding = UIEdgeInsets(
            top: Constants.mapPadding,
            left: Constants.mapPadding,
            bottom: Constants.mapPadding,
            right: Constants.mapPadding
        )

        mapProvider.setVisibleMapRect(mapRect, edgePadding: padding, animated: true)
    }

    // MARK: - Event Handlers
    private func handleMapTap(at coordinate: CLLocationCoordinate2D) {
        // This will be connected to the view model for location selection
        // For now, we'll just update the current region
        currentRegion = mapProvider.getCurrentRegion()
    }
    private func handleAnnotationSelected(identifier: String) {
        // Handle annotation selection if needed
        Logger.main.info("Annotation selected: \(identifier)")
    }
}

/// A live vehicle on the trip map: the vehicle running one of the trip's rides.
struct VehicleMarker: Equatable {
    /// "vehicle_" and the ride's leg index, so a ride's vehicle replaces its last one.
    let identifier: String
    let coordinate: CLLocationCoordinate2D
    /// How far the vehicle is from the rider's stop, or that its location is live.
    let title: String
    let routeName: String?
    let routeBackgroundColor: UIColor?
    let routeTextColor: UIColor?

    static func == (lhs: VehicleMarker, rhs: VehicleMarker) -> Bool {
        lhs.identifier == rhs.identifier
            && lhs.title == rhs.title
            && lhs.routeName == rhs.routeName
            && lhs.coordinate.latitude == rhs.coordinate.latitude
            && lhs.coordinate.longitude == rhs.coordinate.longitude
            && lhs.routeBackgroundColor == rhs.routeBackgroundColor
            && lhs.routeTextColor == rhs.routeTextColor
    }
}

// swiftlint:enable file_length
