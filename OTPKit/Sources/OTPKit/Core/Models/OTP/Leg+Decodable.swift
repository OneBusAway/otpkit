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

extension Leg: Decodable {
    private enum DecodingKeys: String, CodingKey {
        case id
        case startTime
        case endTime
        case mode
        case routeType
        case routeColor
        case routeTextColor
        case route
        case routeLongName
        case agencyName
        case from
        case to
        case legGeometry
        case distance
        case transitLeg
        case tripWheelchairAccessible
        case rentedBike
        case interlineWithPreviousLeg
        case duration
        case realTime
        case departureDelay
        case arrivalDelay
        case streetNames
        case pathway
        case steps
        case headsign
        case intermediateStops
        case alerts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DecodingKeys.self)
        // OTP's REST API sends no leg id; the key is the one `Leg` encodes, so an
        // encoded leg reads back the same. One that isn't a string is dropped: it
        // only turns off live times, and must never cost the plan.
        id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? nil
        startTime = try container.decode(Date.self, forKey: .startTime)
        endTime = try container.decode(Date.self, forKey: .endTime)
        mode = try container.decode(String.self, forKey: .mode)
        // Extended GTFS route types (e.g., 12 for Monorail, 700 for bus) have no
        // RouteType case; degrade unknown integers to nil to match GraphQL decoding.
        routeType = try container.decodeIfPresent(Int.self, forKey: .routeType)
            .flatMap(RouteType.init(rawValue:))
        routeColor = try container.decodeIfPresent(String.self, forKey: .routeColor)
        routeTextColor = try container.decodeIfPresent(String.self, forKey: .routeTextColor)
        route = try container.decodeIfPresent(String.self, forKey: .route)
        routeLongName = try container.decodeIfPresent(String.self, forKey: .routeLongName)
        agencyName = try container.decodeIfPresent(String.self, forKey: .agencyName)
        from = try container.decode(Place.self, forKey: .from)
        to = try container.decode(Place.self, forKey: .to)
        legGeometry = try container.decode(LegGeometry.self, forKey: .legGeometry)
        distance = try container.decode(Double.self, forKey: .distance)
        transitLeg = try container.decodeIfPresent(Bool.self, forKey: .transitLeg)
        // OTP's REST API never sends this; the key is the one `Leg` encodes, so an
        // encoded leg reads back the same.
        tripWheelchairAccessible = try container.decodeIfPresent(WheelchairAccess.self, forKey: .tripWheelchairAccessible)
        rentedBike = try container.decodeIfPresent(Bool.self, forKey: .rentedBike)
        interlineWithPreviousLeg = try container.decodeIfPresent(Bool.self, forKey: .interlineWithPreviousLeg)
        duration = try container.decode(Int.self, forKey: .duration)
        realTime = try container.decodeIfPresent(Bool.self, forKey: .realTime)
        departureDelay = try container.decodeIfPresent(Int.self, forKey: .departureDelay)
        arrivalDelay = try container.decodeIfPresent(Int.self, forKey: .arrivalDelay)
        streetNames = try container.decodeIfPresent([String].self, forKey: .streetNames)
        pathway = try container.decodeIfPresent(Bool.self, forKey: .pathway)
        steps = try container.decodeIfPresent([Step].self, forKey: .steps)
        headsign = try container.decodeIfPresent(String.self, forKey: .headsign)
        intermediateStops = try container.decodeIfPresent([Place].self, forKey: .intermediateStops)

        // An alert the decoder can't read costs only that alert, never the leg's
        // other alerts or the trip plan.
        alerts = ServiceAlert.cleaned(try container.decodeIfPresent(LossyList<ServiceAlert>.self, forKey: .alerts)?.elements ?? [])
    }
}
