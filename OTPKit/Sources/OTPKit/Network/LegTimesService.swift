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

    func toLegTimes() -> LegTimes {
        LegTimes(
            startTime: startTime,
            endTime: endTime,
            realTime: realTime,
            departureDelay: departureDelay,
            arrivalDelay: arrivalDelay,
            intermediateStops: intermediatePlaces?.map { $0.toPlace() }
        )
    }
}
