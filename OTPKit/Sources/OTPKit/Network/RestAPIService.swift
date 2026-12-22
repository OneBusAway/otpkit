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

// swiftlint:disable function_parameter_count

/// Actor-based REST API client for OTP trip planning
public actor RestAPIService: APIService {
    public nonisolated let baseURL: URL
    public nonisolated let dataLoader: URLDataLoader

    /// Creates a REST API client
    /// - Parameters:
    ///   - baseURL: Base URL of the API
    ///   - dataLoader: Network loader (defaults to `URLSession.shared`)
    public init(
        baseURL: URL,
        dataLoader: URLDataLoader = URLSession.shared
    ) {
        self.baseURL = Self.normalizeBaseURL(baseURL)
        self.dataLoader = dataLoader
    }

    /// Fetches a trip plan using a `TripPlanRequest`
    public func fetchPlan(_ request: TripPlanRequest) async throws -> OTPResponse {
        try await fetchPlan(
            fromPlace: request.origin.formattedForAPI,
            toPlace: request.destination.formattedForAPI,
            time: request.time.formattedTripTime,
            date: request.date.formattedTripDate,
            mode: request.transportModesString,
            arriveBy: request.arriveBy,
            maxWalkDistance: request.maxWalkDistance,
            wheelchair: request.wheelchairAccessible,
            intermediatePlaces: request.viaPoint.map { [$0.formattedForAPI] } ?? [],
            walkReluctance: request.planningWeights.walkReluctance,
            transferPenalty: request.planningWeights.transferPenalty,
            pageCursor: request.pageCursor
        )
    }

    /// Fetches a trip plan from the API.
    ///
    /// `maxWalkDistance` is always sent: OTP 1 still limits walking with it. OTP 2 ignores
    /// it, so `walkReluctance` carries the walking choice there; it and `transferPenalty`
    /// are sent only when set, leaving the server's defaults otherwise.
    ///
    /// `pageCursor` asks an OTP 2 server for the page an earlier response's cursor points
    /// to; OTP 1 servers have no paging.
    public func fetchPlan(
        fromPlace: String,
        toPlace: String,
        time: String,
        date: String,
        mode: String,
        arriveBy: Bool,
        maxWalkDistance: Int,
        wheelchair: Bool,
        intermediatePlaces: [String] = [],
        walkReluctance: Double? = nil,
        transferPenalty: Int? = nil,
        pageCursor: String? = nil
    ) async throws -> OTPResponse {
        var components = URLComponents(
            url: buildURL(endpoint: "plan"),
            resolvingAgainstBaseURL: false
        )!

        components.queryItems = [
            .init(name: "fromPlace", value: fromPlace),
            .init(name: "toPlace", value: toPlace),
            .init(name: "time", value: time),
            .init(name: "date", value: date),
            .init(name: "mode", value: mode),
            .init(name: "arriveBy", value: arriveBy ? "true" : "false"),
            .init(name: "maxWalkDistance", value: String(maxWalkDistance)),
            .init(name: "wheelchair", value: wheelchair ? "true" : "false"),
            .init(name: "showIntermediateStops", value: "true")
        ]

        // OTP 1.x routes through each intermediatePlaces value ("lat,lon") in order.
        components.queryItems?.append(contentsOf: intermediatePlaces.map {
            .init(name: "intermediatePlaces", value: $0)
        })
        if let walkReluctance {
            components.queryItems?.append(.init(name: "walkReluctance", value: String(walkReluctance)))
        }
        if let transferPenalty {
            components.queryItems?.append(.init(name: "transferPenalty", value: String(transferPenalty)))
        }
        if let pageCursor {
            components.queryItems?.append(.init(name: "pageCursor", value: pageCursor))
        }

        let request = URLRequest(url: components.url!)

        Logger.main.info("Fetching trip plan: \(request.url!.absoluteString)")

        let data = try await dataLoader.validatedData(for: request)
        return try JSONDecoder.otpDecoder().decode(OTPResponse.self, from: data)
    }

    /// Builds a URL for the given endpoint
    nonisolated func buildURL(endpoint: String) -> URL {
        baseURL.appending(path: endpoint)
    }

    /// Normalizes the base URL by appending `/routers/default` if it doesn't already end with `/routers/<something>`
    /// - Parameter url: The base URL to normalize
    /// - Returns: Normalized URL with router path included
    private static func normalizeBaseURL(_ url: URL) -> URL {
        if url.hasOTPRouterPath {
            return url
        } else {
            return url.appending(path: "routers/default")
        }
    }
}

// swiftlint:enable function_parameter_count
