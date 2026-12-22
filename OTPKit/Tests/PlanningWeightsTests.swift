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
import Testing
@testable import OTPKit

@Suite("Route preference and walking distance reach the server")
struct PlanningWeightsTests {

    private let when = Date(timeIntervalSince1970: 1_797_930_000)

    private func request(
        walk: WalkingDistance = .oneMile,
        preference: RoutePreference = .fastestTrip
    ) -> TripPlanRequest {
        TripPlanRequest(
            origin: CLLocationCoordinate2D(latitude: 47.6114, longitude: -122.3370),
            destination: CLLocationCoordinate2D(latitude: 47.6560, longitude: -122.3095),
            date: when,
            time: when,
            maxWalkDistance: walk.meters,
            routePreference: preference
        )
    }

    // MARK: - The mapping

    @Test("Each walking choice maps to a reluctance; only the two shorter ones send one", arguments: [
        (WalkingDistance.quarterMile, 4.0 as Double?),
        (.halfMile, 3.0),
        (.oneMile, nil),
        (.twoMiles, nil)
    ])
    func walkingChoices(distance: WalkingDistance, reluctance: Double?) {
        #expect(PlanningWeights.weights(routePreference: .fastestTrip, maxWalkDistance: distance.meters)
            == PlanningWeights(walkReluctance: reluctance, transferPenalty: nil))
    }

    @Test("Fewest transfers adds a 1800 second transfer penalty, fastest trip adds none, and both combine with walking")
    func routePreferences() {
        #expect(PlanningWeights.weights(routePreference: .fewestTransfers, maxWalkDistance: 1609)
            == PlanningWeights(walkReluctance: nil, transferPenalty: 1800))
        #expect(PlanningWeights.weights(routePreference: .fastestTrip, maxWalkDistance: 1609) == PlanningWeights())
        #expect(PlanningWeights.weights(routePreference: .fewestTransfers, maxWalkDistance: 402)
            == PlanningWeights(walkReluctance: 4, transferPenalty: 1800))
    }

    @Test("A walking distance that is not one of the planner's choices sends nothing")
    func otherDistances() {
        #expect(PlanningWeights.weights(routePreference: .fastestTrip, maxWalkDistance: 1000) == PlanningWeights())
        #expect(PlanningWeights.weights(routePreference: .fastestTrip, maxWalkDistance: 403) == PlanningWeights())
    }

    @Test("Requests that differ only in route preference are different requests")
    func requestEquality() {
        #expect(request(preference: .fewestTransfers) != request(preference: .fastestTrip))
        #expect(request(preference: .fewestTransfers) == request(preference: .fewestTransfers))
        #expect(request().routePreference == .fastestTrip)
    }

    // MARK: - GraphQL (OTP 2)

    private func graphQLBody(for request: TripPlanRequest) async throws -> (query: String, variables: [String: Any]) {
        let loader = MockDataLoader()
        loader.mockResponse(data: Fixtures.loadData(file: "graphql_plan_success.json"))
        let service = GraphQLAPIService(baseURL: URL(string: "https://otp.example.com/otp/")!, dataLoader: loader)
        _ = try await service.fetchPlan(request)

        let body = try #require(loader.lastRequest?.httpBody)
        let payload = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return (try #require(payload["query"] as? String), try #require(payload["variables"] as? [String: Any]))
    }

    @Test("With the default choices, GraphQL is sent the same document and variables as before")
    func graphQLDefaults() async throws {
        let (query, variables) = try await graphQLBody(for: request())

        #expect(!query.contains("walkReluctance"))
        #expect(!query.contains("transferPenalty"))
        #expect(Set(variables.keys) == ["from", "to", "date", "time", "transportModes", "arriveBy", "wheelchair", "maxWalkDistance"])
    }

    @Test("A quarter mile and fewest transfers reach GraphQL as walkReluctance and transferPenalty")
    func graphQLWeights() async throws {
        let (query, variables) = try await graphQLBody(for: request(walk: .quarterMile, preference: .fewestTransfers))

        #expect(query.contains("$walkReluctance: Float"))
        #expect(query.contains("walkReluctance: $walkReluctance"))
        #expect(query.contains("$transferPenalty: Int"))
        #expect(query.contains("transferPenalty: $transferPenalty"))
        #expect(variables["walkReluctance"] as? Double == 4)
        #expect(variables["transferPenalty"] as? Int == 1800)
        // Still sent, as before, though OTP 2 ignores it.
        #expect(variables["maxWalkDistance"] as? Double == 402)
    }

    // MARK: - REST (OTP 1, and OTP 2 behind the REST shape)

    private func restQuery(for request: TripPlanRequest) async throws -> [URLQueryItem] {
        let loader = MockDataLoader()
        loader.mockResponse(data: Fixtures.loadData(file: "otp_response_success.json"))
        let service = RestAPIService(baseURL: URL(string: "https://otp.example.com/otp/routers/default/")!, dataLoader: loader)
        _ = try await service.fetchPlan(request)

        let url = try #require(loader.lastRequest?.url)
        return try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    }

    @Test("With the default choices, REST is sent the same parameters as before")
    func restDefaults() async throws {
        let items = try await restQuery(for: request())

        #expect(items.map(\.name) == [
            "fromPlace", "toPlace", "time", "date", "mode", "arriveBy", "maxWalkDistance", "wheelchair", "showIntermediateStops"
        ])
    }

    @Test("REST keeps maxWalkDistance for OTP 1 and adds walkReluctance and transferPenalty when set")
    func restWeights() async throws {
        let items = try await restQuery(for: request(walk: .quarterMile, preference: .fewestTransfers))
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        #expect(value("maxWalkDistance") == "402")
        #expect(value("walkReluctance") == "4.0")
        #expect(value("transferPenalty") == "1800")
    }
}
