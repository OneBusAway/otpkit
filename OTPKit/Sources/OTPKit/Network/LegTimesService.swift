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
import OSLog

/// A server that can fetch a planned trip's transit legs again, so a trip the rider
/// has started keeps up with delays. Only OTP 2.x's GraphQL API can; a REST plan keeps
/// its planned times.
protocol LegTimesService {
    /// The current times of the legs with these ids, keyed by id. A leg the server can
    /// no longer find (its trip was removed, or its service day is over) is left out.
    func fetchLegTimes(ids: [String]) async throws -> [String: LegTimes]
}

extension GraphQLAPIService: LegTimesService {
    /// Fetches every leg in one request, each under its own alias. An answer with data
    /// and errors keeps the legs it has: one leg the server can't answer costs only
    /// that leg. One with errors and no legs at all fails.
    func fetchLegTimes(ids: [String]) async throws -> [String: LegTimes] {
        guard !ids.isEmpty else { return [:] }

        var variables: [String: Any] = [:]
        for (index, id) in ids.enumerated() {
            variables[Self.legAlias(index)] = id
        }
        let urlRequest = try makeGraphQLRequest(query: Self.legTimesQuery(legCount: ids.count), variables: variables)

        Logger.main.info("Fetching the times of \(ids.count) legs via GraphQL: \(self.endpointURL.absoluteString)")

        let data = try await dataLoader.validatedData(for: urlRequest)
        let envelope = try JSONDecoder.otpDecoder().decode(GraphQLEnvelope<[String: GraphQLLegTimes?]>.self, from: data)

        guard let legs = envelope.data else {
            if let firstError = envelope.errors?.first {
                throw OTPKitError.apiError(firstError.message)
            }
            throw OTPKitError.invalidResponse()
        }
        for error in envelope.errors ?? [] {
            Logger.main.warning("Keeping a leg's last times, the server could not answer it: \(error.message)")
        }

        var times: [String: LegTimes] = [:]
        for (index, id) in ids.enumerated() {
            // `legs` values are `GraphQLLegTimes?` (JSON `null` for unanswered legs),
            // so `?? nil` flattens `GraphQLLegTimes??` to skip missing or null entries.
            if let leg = legs[Self.legAlias(index)] ?? nil {
                times[id] = leg.toLegTimes()
            }
        }
        // Not one leg answered, and errors say why: the request failed, so the caller
        // backs off. With no errors, the server has none of these legs any more.
        if times.isEmpty, let firstError = envelope.errors?.first {
            throw OTPKitError.apiError(firstError.message)
        }
        return times
    }

    /// The alias, and the variable, of the leg at `index` in a leg times request.
    static func legAlias(_ index: Int) -> String {
        "leg\(index)"
    }

    /// Fetches `legCount` legs by id, asking for each leg's times and its stops' times,
    /// the same stop fields as the plan query. `leg(id:)` arrived in OTP 2.7, with the
    /// `Leg.id` it takes, so any server that gave a plan its leg ids has it.
    ///
    /// Each leg also brings the vehicles on its trip's pattern, with the pattern's stops,
    /// the trip's schedule, and the stops the rider boards and gets off at, to place the
    /// rider's vehicle (`GraphQLLegTimes.vehicle`).
    /// `Pattern.vehiclePositions` has been in the schema since OTP 2.2; a server
    /// without a vehicle positions feed answers with an empty list.
    static func legTimesQuery(legCount: Int) -> String {
        let declarations = (0..<legCount).map { "$\(legAlias($0)): String!" }.joined(separator: ", ")
        let legs = (0..<legCount).map { "\n  \(legAlias($0)): leg(id: $\(legAlias($0))) { ...LiveLegTimes }" }.joined()
        return """
    query LegTimes(\(declarations)) {\(legs)
    }

    fragment LiveLegTimes on Leg {
      startTime
      endTime
      realTime
      departureDelay
      arrivalDelay
      intermediatePlaces { name lon lat vertexType arrivalTime departureTime stop { gtfsId code } }
      from { stop { gtfsId } }
      to { stop { gtfsId } }
      trip {
        gtfsId
        stoptimes { scheduledDeparture }
        pattern {
          stops { gtfsId }
          vehiclePositions { vehicleId label lat lon lastUpdated stopRelationship { status stop { gtfsId } } trip { gtfsId } }
        }
      }
    }
    """
    }
}

/// One leg in a leg times answer.
struct GraphQLLegTimes: Decodable {
    let startTime: Date
    let endTime: Date
    let realTime: Bool?
    let departureDelay: Int?
    let arrivalDelay: Int?
    let intermediatePlaces: [GraphQLPlace]?
    let from: GraphQLLegPlace?
    let to: GraphQLLegPlace?
    let trip: GraphQLLegTrip?

    func toLegTimes() -> LegTimes {
        LegTimes(
            startTime: startTime,
            endTime: endTime,
            realTime: realTime,
            departureDelay: departureDelay,
            arrivalDelay: arrivalDelay,
            intermediateStops: intermediatePlaces?.map { $0.toPlace() },
            vehicle: vehicle
        )
    }

    /// The vehicle running this leg's trip: of the vehicles on the trip's pattern with a
    /// position, the one on this trip, and the latest report if the feed has two. Nil
    /// when none is: a vehicle still on its trip before this one is somewhere else.
    var vehicle: LegVehicle? {
        guard let trip, let tripID = trip.gtfsId else { return nil }
        let candidates = (trip.pattern?.vehiclePositions ?? []).filter { $0.trip?.gtfsId == tripID }
        guard let position = candidates.filter({ $0.lat != nil && $0.lon != nil })
                .max(by: { ($0.lastUpdated ?? 0) < ($1.lastUpdated ?? 0) }),
              let latitude = position.lat, let longitude = position.lon else {
            return nil
        }

        let stopIDs = (trip.pattern?.stops ?? []).compactMap(\.gtfsId)
        let lastUpdated = position.lastUpdated.map { Date(timeIntervalSince1970: $0) }
        var stopsAway: Int?
        if let vehicleStopID = position.stopRelationship?.stop?.gtfsId,
           let boardingStopID = from?.stop?.gtfsId {
            let nextStopIDs = (intermediatePlaces ?? []).map { $0.stop?.gtfsId } + [to?.stop?.gtfsId]
            stopsAway = LegVehicle.stopsAway(
                from: vehicleStopID,
                to: boardingStopID,
                then: nextStopIDs.compactMap { $0 },
                along: stopIDs,
                timetable: lastUpdated.map {
                    LegVehicle.Timetable(
                        departures: (trip.stoptimes ?? []).compactMap(\.scheduledDeparture),
                        untilBoarding: startTime.timeIntervalSince($0)
                    )
                }
            )
        }

        return LegVehicle(
            vehicleID: position.vehicleId,
            label: position.label,
            latitude: latitude,
            longitude: longitude,
            lastUpdated: lastUpdated,
            stopsAway: stopsAway,
            isStopped: position.stopRelationship?.status == "STOPPED_AT"
        )
    }
}

/// A place in a leg times answer, read only for its stop's id.
struct GraphQLLegPlace: Decodable {
    let stop: GraphQLEntityID?
}

/// A stop or trip in a leg times answer, read only for its GTFS id.
struct GraphQLEntityID: Decodable {
    let gtfsId: String?
}

/// A leg's trip in a leg times answer: its id, its schedule, its pattern's stops, and
/// the vehicles on that pattern.
struct GraphQLLegTrip: Decodable {
    let gtfsId: String?
    let stoptimes: [Stoptime]?
    let pattern: Pattern?

    /// One of the trip's stops, in the pattern's order.
    struct Stoptime: Decodable {
        /// Seconds since midnight of the trip's service day.
        let scheduledDeparture: Int?
    }

    struct Pattern: Decodable {
        let stops: [GraphQLEntityID]?
        let vehiclePositions: [VehiclePosition]?
    }

    struct VehiclePosition: Decodable {
        let vehicleId: String?
        let label: String?
        let lat: Double?
        let lon: Double?
        /// Seconds since 1970: OTP's `Long`, not the milliseconds of its leg times.
        let lastUpdated: Double?
        let stopRelationship: StopRelationship?
        let trip: GraphQLEntityID?
    }

    /// `status` is INCOMING_AT, IN_TRANSIT_TO or STOPPED_AT, from GTFS-RT.
    struct StopRelationship: Decodable {
        let status: String?
        let stop: GraphQLEntityID?
    }
}
