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

/// Represents a geographical location used in travel itineraries.
public struct Place: Codable, Hashable {
    /// Name or description of the place.
    public let name: String

    /// Longitude of the place.
    public let lon: Double

    /// Latitude of the place.
    public let lat: Double

    /// Type of vertex representing the place, such as 'NORMAL', 'STOP', or 'STATION'.
    public let vertexType: String

    /// StopId of the stop
    public let stopId: String?

    // StopCode of the stop
    public let stopCode: String?

    /// Identifier of the vehicle rental entity at this place — a station's `stationId` or a
    /// free-floating vehicle's `vehicleId`, whichever the leg references. Nil for non-rental places.
    public let bikeShareId: String?

    /// Whether a rider in a wheelchair can board at this stop (GTFS `wheelchair_boarding`).
    /// Nil when the place isn't a stop or the server doesn't say; OTP's REST API never does.
    public let wheelchairBoarding: WheelchairAccess?

    /// When the vehicle reaches this stop. Set on a transit leg's intermediate stops,
    /// and on REST endpoints too; nil when the server doesn't send it.
    let arrival: Date?

    /// When the vehicle leaves this stop. Same sources as `arrival`.
    let departure: Date?

    /// Custom initializer for creating Place instances
    public init(name: String,
                lon: Double,
                lat: Double,
                vertexType: String,
                stopId: String? = nil,
                stopCode: String? = nil,
                bikeShareId: String? = nil,
                wheelchairBoarding: WheelchairAccess? = nil) {
        self.init(name: name, lon: lon, lat: lat, vertexType: vertexType, stopId: stopId, stopCode: stopCode,
                  bikeShareId: bikeShareId, wheelchairBoarding: wheelchairBoarding, arrival: nil, departure: nil)
    }

    init(name: String,
         lon: Double,
         lat: Double,
         vertexType: String,
         stopId: String?,
         stopCode: String?,
         bikeShareId: String?,
         wheelchairBoarding: WheelchairAccess?,
         arrival: Date?,
         departure: Date?) {
        self.name = name
        self.lon = lon
        self.lat = lat
        self.vertexType = vertexType
        self.stopId = stopId
        self.stopCode = stopCode
        self.bikeShareId = bikeShareId
        self.wheelchairBoarding = wheelchairBoarding
        self.arrival = arrival
        self.departure = departure
    }

    /// This place with its arrival and departure times replaced.
    func withTimes(arrival: Date?, departure: Date?) -> Place {
        Place(name: name, lon: lon, lat: lat, vertexType: vertexType, stopId: stopId, stopCode: stopCode,
              bikeShareId: bikeShareId, wheelchairBoarding: wheelchairBoarding, arrival: arrival, departure: departure)
    }
}
