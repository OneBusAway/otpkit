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

/// How OTP is asked to weigh walking and transfers for the rider's Advanced Options.
/// Nil means "send nothing", which leaves the server's own default in place.
struct PlanningWeights: Equatable, Sendable {
    /// How much worse a minute of walking is than a minute aboard. OTP's default is 2.0.
    var walkReluctance: Double?

    /// Seconds added for each transfer. OTP's default is 0.
    var transferPenalty: Int?

    /// The weights for a route preference and a maximum walking distance in meters.
    ///
    /// Fewest transfers adds a 1800 second penalty per transfer. That is the number OTP 1
    /// itself used for its own "transfers" option (`optimize=TRANSFERS` adds 1800 to
    /// `transferPenalty` in OTP 1.5's `RoutingResource`).
    ///
    /// The walking choice becomes a `walkReluctance`, because OTP 2 ignores
    /// `maxWalkDistance` (its schema: "Does nothing. Use walkReluctance instead").
    /// OTP's schema says values from 2 to 4 suit not wanting to walk too much without
    /// absurd trips, and warns that high values slow the server down, so a quarter mile
    /// asks for 4 and half a mile for 3. One mile, the planner's default, sends nothing,
    /// so riders who never changed it get the same trips as before. Two miles sends
    /// nothing too: on live servers every value under the default only added long
    /// walking trips (an 81 minute trip with 3.5 km of walking at 1.75), never a better
    /// one. A distance that is not one of the planner's choices sends nothing.
    static func weights(routePreference: RoutePreference, maxWalkDistance: Int) -> PlanningWeights {
        let walkReluctance: Double? = switch WalkingDistance(rawValue: maxWalkDistance) {
        case .quarterMile: 4
        case .halfMile: 3
        case .oneMile, .twoMiles, nil: nil
        }
        let transferPenalty: Int? = switch routePreference {
        case .fewestTransfers: 1800
        case .fastestTrip: nil
        }
        return PlanningWeights(walkReluctance: walkReluctance, transferPenalty: transferPenalty)
    }
}
