/*
 * Copyright (C) Open Transit Software Foundation
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy at:
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for specific language governing permissions and
 * limitations under the License.
 */

import Foundation
import OSLog

// Internal wire types for the OTP 2.x GTFS GraphQL API `plan` query, plus the
// mapping that converts them into the public models shared with the REST path.

/// The standard GraphQL response envelope, generic over the query's payload shape.
struct GraphQLEnvelope<Payload: Decodable>: Decodable {
    let data: Payload?
    let errors: [GraphQLErrorMessage]?
}

struct GraphQLErrorMessage: Decodable {
    let message: String

    /// Where in the answer the error happened, as field names and list indexes, or
    /// nil when the server gives no path or one this client cannot read.
    let path: [GraphQLPathSegment]?

    /// True when the server rejected the query for asking for `Leg.id`, which OTP's
    /// GTFS GraphQL API added in 2.7. graphql-java names the missing field the same way
    /// in every version OTP 2.x has used.
    var isMissingLegID: Bool {
        message.contains("Field 'id' in type 'Leg' is undefined")
    }

    /// True when the error is about one of a leg's alerts.
    ///
    /// The schema says an alert always has a description, but OTP 2.0 to 2.3 fail an
    /// alert that has none: the answer still carries the plan, with that alert null
    /// and an error whose path runs through `alerts`. Only such errors spare the plan.
    var isAboutAlerts: Bool {
        path?.contains(.field("alerts")) == true
    }

    private enum CodingKeys: String, CodingKey {
        case message, path
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try container.decode(String.self, forKey: .message)
        do {
            path = try container.decodeIfPresent([GraphQLPathSegment].self, forKey: .path)
        } catch {
            // An unreadable path only means the error counts as a whole-plan error, as
            // every error did before paths were read.
            Logger.main.warning("Reading a GraphQL error without its unreadable path: \(error.localizedDescription)")
            path = nil
        }
    }
}

/// One step of a GraphQL error's path: a field name or a list index.
enum GraphQLPathSegment: Decodable, Equatable {
    case field(String)
    case index(Int)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        do {
            self = .index(try container.decode(Int.self))
        } catch DecodingError.typeMismatch {
            self = .field(try container.decode(String.self))
        }
    }
}

struct GraphQLPlanData: Decodable {
    let plan: GraphQLPlan?
}

struct GraphQLPlan: Decodable {
    let date: Date
    let from: GraphQLPlace
    let to: GraphQLPlace
    let routingErrors: [GraphQLRoutingError]
    let itineraries: [GraphQLItinerary]
    let previousPageCursor: String?
    let nextPageCursor: String?
}

struct GraphQLRoutingError: Decodable {
    let code: String
    let description: String
}

struct GraphQLItinerary: Decodable {
    let duration: Int
    let startTime: Date
    let endTime: Date
    let walkTime: Int
    let waitingTime: Int
    let walkDistance: Double?
    let elevationLost: Double?
    let elevationGained: Double?
    let numberOfTransfers: Int
    let legs: [GraphQLLeg]
}

struct GraphQLLeg: Decodable {
    /// Asked for only while the server has it (OTP 2.7 and later); see
    /// `GraphQLAPIService.supportsLegIDs`. Null for walk, bike and car legs.
    let id: String?
    let startTime: Date
    let endTime: Date
    let mode: String
    let route: GraphQLRoute?
    let trip: GraphQLTrip?
    let from: GraphQLPlace
    let to: GraphQLPlace
    let legGeometry: GraphQLLegGeometry?
    let distance: Double
    let transitLeg: Bool?
    let rentedBike: Bool?
    let interlineWithPreviousLeg: Bool?
    let duration: Double
    let realTime: Bool?
    let departureDelay: Int?
    let arrivalDelay: Int?
    let headsign: String?
    /// Read one alert at a time, so an alert that can't be read costs only that alert,
    /// never the plan. Elements can be null: OTP 2.0 to 2.3 null an alert they fail to
    /// answer (see `GraphQLErrorMessage.isAboutAlerts`).
    let alerts: LossyList<GraphQLAlert>?
    let intermediatePlaces: [GraphQLPlace]?
    let steps: [GraphQLStep]?
}

struct GraphQLAlert: Decodable {
    let id: String?
    let alertHeaderText: String?
    let alertDescriptionText: String?
    let alertUrl: String?
    let alertSeverityLevel: String?
}

struct GraphQLRoute: Decodable {
    let shortName: String?
    let longName: String?
    let type: Int?
    let color: String?
    let textColor: String?
    let agency: GraphQLAgency?
}

struct GraphQLAgency: Decodable {
    let name: String
}

/// GraphQL rejects the whole query when a server lacks one field in it. These two,
/// `Trip.wheelchairAccessible` and `Stop.wheelchairBoarding`, are in OTP's GTFS GraphQL
/// schema at every 2.x release from 2.0 to 2.8 with the same three values, and the
/// Puget Sound, Huntsville and Boston servers all have both.
struct GraphQLTrip: Decodable {
    let wheelchairAccessible: WheelchairAccess?
}

struct GraphQLPlace: Decodable {
    let name: String?
    let lon: Double
    let lat: Double
    let vertexType: String?
    let stop: GraphQLStop?
    let vehicleRentalStation: GraphQLVehicleRentalStationRef?
    let rentalVehicle: GraphQLRentalVehicleRef?
    /// Epoch milliseconds, queried on intermediate places only. OTP's schema deprecates
    /// them for `arrival` and `departure`, but every 2.x release has them, so the query
    /// works on any 2.x server.
    let arrivalTime: Date?
    let departureTime: Date?
}

struct GraphQLStop: Decodable {
    let gtfsId: String?
    let code: String?
    let wheelchairBoarding: WheelchairAccess?
    let geometries: GraphQLStopGeometries?
}

/// A stop's shape. OTP sends a `Point` for a stop, and an area's polygon or a group's
/// collection of shapes for a flex location; only the GeoJSON `type` is read.
struct GraphQLStopGeometries: Decodable {
    let geoJson: GeoJSON?

    struct GeoJSON: Decodable {
        let type: String
    }
}

struct GraphQLVehicleRentalStationRef: Decodable {
    let stationId: String?
}

struct GraphQLRentalVehicleRef: Decodable {
    let vehicleId: String?
}

struct GraphQLLegGeometry: Decodable {
    let points: String?
    let length: Int?
}

struct GraphQLStep: Decodable {
    let distance: Double
    let streetName: String?
    let relativeDirection: String?
    let lon: Double
    let lat: Double
}

// MARK: - Mapping to public models

extension GraphQLPlan {
    func toPlan() -> Plan {
        Plan(
            date: date,
            from: from.toPlace(),
            to: to.toPlace(),
            itineraries: itineraries.map { $0.toItinerary() }
        )
    }

    /// Maps the first actionable routing error to the REST-style `ErrorResponse`, or nil
    /// when itineraries were found. `WALKING_BETTER_THAN_TRANSIT` is advisory, not a failure.
    func toErrorResponse() -> ErrorResponse? {
        guard
            itineraries.isEmpty,
            let routingError = routingErrors.first(where: { $0.code != "WALKING_BETTER_THAN_TRANSIT" })
        else {
            return nil
        }

        return routingError.toErrorResponse()
    }
}

extension GraphQLRoutingError {
    func toErrorResponse() -> ErrorResponse {
        let messageCode: ErrorResponseCode

        switch code {
        case "OUTSIDE_BOUNDS":
            messageCode = .outsideBounds
        case "NO_TRANSIT_CONNECTION", "NO_DIRECT_MODE_CONNECTION":
            messageCode = .pathNotFound
        case "NO_TRANSIT_CONNECTION_IN_SEARCH_WINDOW", "OUTSIDE_SERVICE_PERIOD":
            messageCode = .noTransitTimes
        case "LOCATION_NOT_FOUND", "NO_STOPS_IN_RANGE":
            messageCode = .locationNotAccessible
        default:
            Logger.main.warning("Unrecognized OTP routing error code: \(code)")
            messageCode = .unknown
        }

        // `id` is an OTP 1.x REST wire field with no GraphQL equivalent; consumers key off messageCode.
        return ErrorResponse(id: nil, message: description, messageCode: messageCode)
    }
}

extension GraphQLItinerary {
    func toItinerary() -> Itinerary {
        let mappedLegs = legs.map { $0.toLeg() }
        // Sum transit leg durations directly so non-transit rides (bicycle, rental, car)
        // are not counted as transit time.
        let transitTime = mappedLegs
            .filter(\.isTransitRide)
            .reduce(0) { $0 + max(0, $1.duration) }
        return Itinerary(
            duration: duration,
            startTime: startTime,
            endTime: endTime,
            walkTime: walkTime,
            transitTime: transitTime,
            waitingTime: waitingTime,
            walkDistance: walkDistance ?? 0,
            walkLimitExceeded: false,
            elevationLost: elevationLost ?? 0,
            elevationGained: elevationGained ?? 0,
            transfers: numberOfTransfers,
            legs: mappedLegs
        )
    }
}

extension GraphQLLeg {
    func toLeg() -> Leg {
        Leg(
            startTime: startTime,
            endTime: endTime,
            mode: mode,
            routeType: route?.type.flatMap { RouteType(rawValue: $0) },
            routeColor: route?.color,
            routeTextColor: route?.textColor,
            route: route?.shortName,
            agencyName: route?.agency?.name,
            from: from.toPlace(),
            to: to.toPlace(),
            legGeometry: LegGeometry(points: legGeometry?.points ?? "", length: legGeometry?.length ?? 0),
            distance: distance,
            transitLeg: transitLeg,
            duration: Int(duration.rounded()),
            realTime: realTime,
            streetNames: nil,
            pathway: nil,
            steps: steps?.map { $0.toStep() },
            headsign: headsign,
            intermediateStops: intermediatePlaces?.map { $0.toPlace() },
            tripWheelchairAccessible: trip?.wheelchairAccessible,
            departureDelay: departureDelay,
            arrivalDelay: arrivalDelay,
            rentedBike: rentedBike,
            interlineWithPreviousLeg: interlineWithPreviousLeg,
            routeLongName: route?.longName,
            alerts: ServiceAlert.cleaned((alerts?.elements ?? []).map { $0.toServiceAlert() }),
            id: id
        )
    }
}

extension GraphQLAlert {
    func toServiceAlert() -> ServiceAlert {
        ServiceAlert(
            wireID: id,
            headerText: alertHeaderText,
            descriptionText: alertDescriptionText,
            urlString: alertUrl,
            severityLevel: alertSeverityLevel
        )
    }
}

extension GraphQLPlace {
    func toPlace() -> Place {
        Place(
            name: name ?? "",
            lon: lon,
            lat: lat,
            vertexType: vertexType ?? "NORMAL",
            stopId: stop?.gtfsId,
            stopCode: stop?.code,
            bikeShareId: vehicleRentalStation?.stationId ?? rentalVehicle?.vehicleId,
            wheelchairBoarding: stop?.wheelchairBoarding,
            isFlexArea: stop?.geometries?.geoJson.map { $0.type != "Point" },
            arrival: arrivalTime,
            departure: departureTime
        )
    }
}

extension GraphQLStep {
    func toStep() -> Step {
        Step(
            distance: distance,
            streetName: streetName ?? "",
            relativeDirection: relativeDirection,
            elevationChange: nil,
            lon: lon,
            lat: lat
        )
    }
}
