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
import MapKit

// swiftlint:disable identifier_name file_length

public enum RouteType: Int, Codable {
    case nonTransit = -1
    case tram = 0
    case subway = 1
    case train = 2
    case bus = 3
    case ferry = 4
    case cableCar = 5
    case gondola = 6
    case funicular = 7
}

/// Represents a single segment or leg of a travel itinerary.
/// Conforms to `Codable` (`Decodable` is implemented in `Leg+Decodable.swift`).
public struct Leg: Encodable, Hashable {
    /// The server's identifier for this transit leg, which fetches the leg's current
    /// times while the rider takes the trip. Nil for walk, bike and car legs, for a
    /// ride joined from two legs, from OTP's REST API, and from OTP 2.x servers before
    /// 2.7, which don't have it.
    public let id: String?

    /// Start time of the leg.
    public let startTime: Date

    /// End time of the leg.
    public let endTime: Date

    /// Mode of transportation used in this leg (e.g., "BUS", "TRAIN").
    public let mode: String

    /// true if this Leg represents a walking step.
    public var walkMode: Bool {
        mode.lowercased() == "walk"
    }

    /// True when this leg is ridden on a rented vehicle. The ride leg's `mode` is
    /// plain "BICYCLE", so `rentedBike` is the only reliable rental discriminator.
    public var isRentalRide: Bool {
        rentedBike == true
    }

    public let routeType: RouteType?

    public let routeColor: String?
    public let routeTextColor: String?

    /// Optional route identifier for this leg.
    public let route: String?

    /// Optional long name of this leg's route ("Red Line"). Some agencies publish routes
    /// with a long name only: OTP 2.x then sends no `route` at all, while OTP 1.x repeats
    /// the long name in `route`.
    public let routeLongName: String?

    /// Optional name of the transportation agency for this leg.
    public let agencyName: String?

    /// Starting point of the leg.
    public let from: Place

    /// Ending point of the leg.
    public let to: Place

    /// A container for the polyline of this leg.
    public let legGeometry: LegGeometry

    /// Distance covered in this leg, in meters.
    public let distance: Double

    /// Optional flag indicating whether this leg involves transit.
    public let transitLeg: Bool?

    /// True when this leg is ridden on a rented vehicle (bikeshare/micromobility).
    /// Present in both OTP 1.x REST and 2.x GraphQL responses; the ride leg's `mode`
    /// is plain "BICYCLE", so this flag is the only reliable rental discriminator.
    public let rentedBike: Bool?

    /// True when the rider stays on the previous leg's vehicle for this ride, false when
    /// they board another one. Nil when the server doesn't say.
    public let interlineWithPreviousLeg: Bool?

    /// Duration of the leg in seconds.
    public let duration: Int

    /// Optional flag indicating if the leg details are based on real-time data.
    public let realTime: Bool?

    /// Seconds the departure deviates from schedule (positive = late). Real-time data only.
    public let departureDelay: Int?

    /// Seconds the arrival deviates from schedule (positive = late). Real-time data only.
    public let arrivalDelay: Int?

    /// Optional list of street names traversed in this leg.
    public let streetNames: [String]?

    /// Optional flag indicating whether the leg involves a pathway.
    public let pathway: Bool?

    /// Optional detailed steps for navigating this leg.
    public let steps: [Step]?

    /// Optional head sign of the transit legs, bus and trams
    public let headsign: String?

    /// Whether this ride's vehicle can carry a rider in a wheelchair (GTFS
    /// `wheelchair_accessible`). Nil when the server doesn't say; OTP's REST API never does.
    public let tripWheelchairAccessible: WheelchairAccess?

    /// Optional list of intermediate stops along this transit leg
    public let intermediateStops: [Place]?

    /// Every alert OTP sent with this leg, each once. Empty when there are none.
    /// On walk, bike and car legs this can hold street notes rather than service
    /// alerts; show riders `serviceAlerts` instead.
    public let alerts: [ServiceAlert]

    /// The service alerts to show a rider for this leg: its alerts on a transit ride,
    /// and none on any other leg.
    ///
    /// OTP's REST API puts street notes in the same `alerts` field of walk, bike and
    /// car legs (OTP 2.5 adds one for any unpaved surface), so a walk through a park
    /// could otherwise be marked with a service alert.
    public var serviceAlerts: [ServiceAlert] {
        isTransitRide ? alerts : []
    }

    public init(
        startTime: Date,
        endTime: Date,
        mode: String,
        routeType: RouteType?,
        routeColor: String?,
        routeTextColor: String?,
        route: String?,
        agencyName: String?,
        from: Place,
        to: Place,
        legGeometry: LegGeometry,
        distance: Double,
        transitLeg: Bool?,
        duration: Int,
        realTime: Bool?,
        streetNames: [String]?,
        pathway: Bool?,
        steps: [Step]?,
        headsign: String?,
        intermediateStops: [Place]?,
        tripWheelchairAccessible: WheelchairAccess? = nil,
        departureDelay: Int? = nil,
        arrivalDelay: Int? = nil,
        rentedBike: Bool? = nil,
        interlineWithPreviousLeg: Bool? = nil,
        routeLongName: String? = nil,
        alerts: [ServiceAlert] = [],
        id: String? = nil
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.mode = mode
        self.routeType = routeType
        self.routeColor = routeColor
        self.routeTextColor = routeTextColor
        self.route = route
        self.agencyName = agencyName
        self.from = from
        self.to = to
        self.legGeometry = legGeometry
        self.distance = distance
        self.transitLeg = transitLeg
        self.duration = duration
        self.realTime = realTime
        self.streetNames = streetNames
        self.pathway = pathway
        self.steps = steps
        self.headsign = headsign
        self.intermediateStops = intermediateStops
        self.tripWheelchairAccessible = tripWheelchairAccessible
        self.departureDelay = departureDelay
        self.arrivalDelay = arrivalDelay
        self.rentedBike = rentedBike
        self.interlineWithPreviousLeg = interlineWithPreviousLeg
        self.routeLongName = routeLongName
        self.alerts = alerts
    }

    /// Merges `Itinerary` `Leg`s that are part of the same route on the same vehicle.
    /// The merged leg carries both legs' alerts, each once.
    /// - Parameters:
    ///   - leg1: The earlier leg
    ///   - leg2: The later leg
    /// - Returns: A merged Leg object
    public static func mergeLegs(leg1: Leg, leg2: Leg) -> Leg {
        return Leg(
            startTime: leg1.startTime,
            endTime: leg2.endTime,
            mode: leg1.mode,
            routeType: leg1.routeType,
            routeColor: leg1.routeColor,
            routeTextColor: leg1.routeTextColor,
            route: leg1.route,
            agencyName: leg1.agencyName,
            from: leg1.from,
            to: leg2.to,
            legGeometry: joinedGeometry(leg1: leg1, leg2: leg2),
            distance: leg1.distance + leg2.distance,
            transitLeg: leg1.transitLeg,
            duration: leg1.duration + leg2.duration,
            realTime: leg1.realTime,
            streetNames: leg1.streetNames,
            pathway: leg1.pathway,
            steps: leg1.steps,
            headsign: leg1.headsign,
            intermediateStops: joinedStops(leg1: leg1, leg2: leg2),
            // Interlined trips can differ; the merged ride is only as accessible as both.
            tripWheelchairAccessible: WheelchairAccess.least(of: [leg1.tripWheelchairAccessible, leg2.tripWheelchairAccessible]),
            departureDelay: leg1.departureDelay,
            arrivalDelay: leg2.arrivalDelay,
            rentedBike: leg1.rentedBike,
            interlineWithPreviousLeg: leg1.interlineWithPreviousLeg,
            routeLongName: leg1.routeLongName,
            alerts: ServiceAlert.deduplicated(leg1.alerts + leg2.alerts)
        )
    }

    /// The stops a merged ride passes: the first half's, the stop where the halves meet
    /// (once, since the rider stays aboard through it), then the second half's. Nil when
    /// neither half lists its stops.
    private static func joinedStops(leg1: Leg, leg2: Leg) -> [Place]? {
        guard leg1.intermediateStops != nil || leg2.intermediateStops != nil else { return nil }
        let junction = leg1.to.withTimes(arrival: leg1.endTime, departure: leg2.startTime)
        return (leg1.intermediateStops ?? []) + [junction] + (leg2.intermediateStops ?? [])
    }

    /// The polyline a merged ride follows: the first half's coordinates followed by
    /// the second's, dropping the repeated junction point when they meet.
    private static func joinedGeometry(leg1: Leg, leg2: Leg) -> LegGeometry {
        let coords1 = leg1.decodePolyline() ?? []
        let coords2 = leg2.decodePolyline() ?? []

        guard !coords1.isEmpty else {
            return coords2.isEmpty ? leg1.legGeometry : leg2.legGeometry
        }
        guard !coords2.isEmpty else {
            return leg1.legGeometry
        }

        let tail: ArraySlice<CLLocationCoordinate2D>
        if let last = coords1.last, let first = coords2.first,
           Int(round(last.latitude * 1e5)) == Int(round(first.latitude * 1e5)),
           Int(round(last.longitude * 1e5)) == Int(round(first.longitude * 1e5)) {
            tail = coords2.dropFirst()
        } else {
            tail = coords2[...]
        }

        let combined = coords1 + tail
        return LegGeometry(points: OTPKit.encodeCoordinates(combined), length: combined.count)
    }

    /// Returns true if the two legs should be merged (with mergeLegs) and false otherwise:
    /// the same route, continuing from the stop where the first leg ends, unless the server
    /// says the rider changes vehicles there.
    /// - Parameters:
    ///   - leg1: The earlier leg
    ///   - leg2: The later leg
    /// - Returns: Whether or not to merge the legs.
    public static func shouldMergeLegs(leg1: Leg, leg2: Leg) -> Bool {
        // A merge must never cross a rental boundary: a merged leg keeps leg1's
        // rentedBike flag, which would silently absorb a pickup or dropoff. In
        // practice rental legs are non-transit and can't match the conditions
        // below anyway — this guard keeps that invariant explicit.
        guard leg1.isRentalRide == leg2.isRentalRide else { return false }

        // The same route from the same stop can still be another vehicle: a merge would
        // hide the transfer and its wait, and keep the rider aboard past their stop.
        guard leg2.interlineWithPreviousLeg != false else { return false }

        return leg1.route != nil &&
        leg2.route != nil &&
        leg1.route == leg2.route &&
        leg1.to.stopId == leg2.from.stopId &&
        leg1.transitLeg == true &&
        leg2.transitLeg == true
    }

    // MARK: - Polyline

    /// Returns an array of `CLLocationCoordinate2D`s representing the geometry of this `Leg`.
    public func decodePolyline() -> [CLLocationCoordinate2D]? {
        OTPKit.decodePolyline(legGeometry.points)
    }

    /// Creates an `MKMapRect` from the Leg's encoded polyline.
    /// - Returns: The `MKMapRect` from the polyline or `MKMapRect.null` if the polyilne is empty or invalid.
    public var polylineMapRect: MKMapRect {
        guard let coordinates = decodePolyline(), !coordinates.isEmpty else {
            return MKMapRect.null
        }

        // Calculate bounding box for the leg
        var minLat = coordinates[0].latitude
        var maxLat = coordinates[0].latitude
        var minLon = coordinates[0].longitude
        var maxLon = coordinates[0].longitude

        for coordinate in coordinates {
            minLat = min(minLat, coordinate.latitude)
            maxLat = max(maxLat, coordinate.latitude)
            minLon = min(minLon, coordinate.longitude)
            maxLon = max(maxLon, coordinate.longitude)
        }

        // Convert to MKMapRect
        let topLeft = MKMapPoint(CLLocationCoordinate2D(latitude: maxLat, longitude: minLon))
        let bottomRight = MKMapPoint(CLLocationCoordinate2D(latitude: minLat, longitude: maxLon))

        let mapRect = MKMapRect(
            x: min(topLeft.x, bottomRight.x),
            y: min(topLeft.y, bottomRight.y),
            width: abs(topLeft.x - bottomRight.x),
            height: abs(topLeft.y - bottomRight.y)
        )

        return mapRect
    }

    // MARK: - Computed Properties

    /// Returns a SwiftUI Color from the routeColor hex string if valid
    public var routeUIColor: Color? {
        guard let routeColor = routeColor else { return nil }
        return Color(hex: routeColor)
    }

    /// Returns a SwiftUI Color from the routeTextColor hex string if valid
    public var routeTextUIColor: Color? {
        guard let routeTextColor = routeTextColor else { return nil }
        return Color(hex: routeTextColor)
    }

    /// The route's name as the agency publishes it: its short name ("C Line", "2"), or
    /// its long name ("Red Line") when it has no short name. Nil when OTP sent neither.
    var routeName: String? {
        if let route, !route.isEmpty { return route }
        if let routeLongName, !routeLongName.isEmpty { return routeLongName }
        return nil
    }

    /// The route's short name, or nil when the route only has a long name. OTP 1.x
    /// repeats the long name in `route` for such routes, so that case is excluded here.
    var routeShortName: String? {
        guard let route, !route.isEmpty, route != routeLongName else { return nil }
        return route
    }

    /// The rider-facing route name ("C Line", "2", "Red Line"), falling back to the
    /// localized mode name so raw OTP wire tokens never reach the UI.
    public var riderFacingRouteName: String {
        routeName ?? modeDisplayName
    }

    /// The rider-facing name of this leg's ending place. Rental feeds ship the
    /// literal placeholder "Default vehicle type" as a free-floating vehicle's
    /// name; it is replaced with a localized generic so it never reaches the UI.
    public var riderFacingToName: String {
        Self.riderFacingName(of: to)
    }

    static func riderFacingName(of place: Place) -> String {
        let trimmed = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isRentalPlaceholderName || (trimmed.isEmpty && place.bikeShareId != nil) {
            return OTPLoc("place.rental_bike", comment: "Generic name for a rental bike location")
        }
        return trimmed
    }

    // MARK: - Real-Time Status

    /// Real-time status of this leg's departure, from `realTime` and `departureDelay`.
    public var departureStatus: RealTimeStatus {
        RealTimeStatus(realTime: realTime, delaySeconds: departureDelay)
    }

    /// Real-time status of this leg's arrival, from `realTime` and `arrivalDelay`.
    public var arrivalStatus: RealTimeStatus {
        RealTimeStatus(realTime: realTime, delaySeconds: arrivalDelay)
    }
}

// MARK: - Color Extension

private extension Color {
    init?(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")

        var rgb: UInt64 = 0

        guard Scanner(string: hexSanitized).scanHexInt64(&rgb) else { return nil }

        let length = hexSanitized.count
        var r, g, b: Double

        if length == 6 {
            r = Double((rgb & 0xFF0000) >> 16) / 255.0
            g = Double((rgb & 0x00FF00) >> 8) / 255.0
            b = Double(rgb & 0x0000FF) / 255.0
        } else if length == 3 {
            r = Double((rgb & 0xF00) >> 8) / 15.0
            g = Double((rgb & 0x0F0) >> 4) / 15.0
            b = Double(rgb & 0x00F) / 15.0
        } else {
            return nil
        }

        self.init(red: r, green: g, blue: b)
    }
}

// swiftlint:enable identifier_name file_length
