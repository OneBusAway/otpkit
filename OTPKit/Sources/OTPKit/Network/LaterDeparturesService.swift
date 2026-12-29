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

/// A server that can find the departures after a planned ride: the next vehicles from
/// the same stop to the same stop, whatever their route. Only OTP 2.x's GraphQL API
/// can, and only for a ride with a leg id.
protocol LaterDeparturesService {
    /// Up to `count` rides after the one with id `legID`, soonest first. Empty when the
    /// server can no longer find that ride (its trip was removed, or its service day is
    /// over) or nothing leaves after it.
    func fetchLaterDepartures(after legID: String, count: Int) async throws -> [Leg]
}

extension GraphQLAPIService: LaterDeparturesService {
    func fetchLaterDepartures(after legID: String, count: Int) async throws -> [Leg] {
        let urlRequest = try makeGraphQLRequest(
            query: Self.laterDeparturesQuery,
            variables: ["id": legID, "count": count]
        )

        Logger.main.info("Fetching the departures after a ride via GraphQL: \(self.endpointURL.absoluteString)")

        let data = try await dataLoader.validatedData(for: urlRequest)
        let envelope = try JSONDecoder.otpDecoder().decode(GraphQLEnvelope<GraphQLLaterDeparturesData>.self, from: data)

        guard let answer = envelope.data else {
            if let firstError = envelope.errors?.first {
                throw OTPKitError.apiError(firstError.message)
            }
            throw OTPKitError.invalidResponse()
        }
        let legs = answer.leg?.nextLegs ?? []
        if legs.isEmpty, let firstError = envelope.errors?.first {
            throw OTPKitError.apiError(firstError.message)
        }
        return legs.map { $0.toLeg() }.sorted { $0.startTime < $1.startTime }
    }

    /// The rides after one ride, from its boarding stop to its alighting stop. `nextLegs`
    /// is in every OTP 2.x schema from 2.2, and `leg(id:)` arrived in 2.7 with the
    /// `Leg.id` it takes, so any server that gave a plan its leg ids has both. Only the
    /// exact stops count: a ride from another platform of the same station would send
    /// the rider somewhere else to wait.
    static let laterDeparturesQuery = """
    query LaterDepartures($id: String!, $count: Int!) {
      leg(id: $id) {
        nextLegs(numberOfLegs: $count) {
          id
          startTime
          endTime
          mode
          transitLeg
          distance
          duration
          realTime
          departureDelay
          arrivalDelay
          headsign
          route { shortName longName type color textColor agency { name } }
          from { name lon lat vertexType stop { gtfsId code } }
          to { name lon lat vertexType stop { gtfsId code } }
        }
      }
    }
    """
}

/// A later departures answer: the ride asked about, or null when the server can no
/// longer find it.
struct GraphQLLaterDeparturesData: Decodable {
    let leg: GraphQLRideAfter?
}

struct GraphQLRideAfter: Decodable {
    let nextLegs: [GraphQLLeg]?
}
