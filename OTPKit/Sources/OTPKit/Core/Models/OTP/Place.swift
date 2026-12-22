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

    /// True when this place is a flex area, where a flex ride picks a rider up or drops them off
    /// anywhere inside, and not a single stop. OTP 2 sends that end of a flex ride as a
    /// `TRANSIT` place whose stop is the area, and only the stop's geometry tells them apart.
    /// Nil when the server doesn't say; OTP's REST API never does.
    let isFlexArea: Bool?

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
                  bikeShareId: bikeShareId, wheelchairBoarding: wheelchairBoarding, isFlexArea: nil)
    }

    init(name: String,
         lon: Double,
         lat: Double,
         vertexType: String,
         stopId: String? = nil,
         stopCode: String? = nil,
         bikeShareId: String? = nil,
         wheelchairBoarding: WheelchairAccess? = nil,
         isFlexArea: Bool?) {
        self.name = name
        self.lon = lon
        self.lat = lat
        self.vertexType = vertexType
        self.stopId = stopId
        self.stopCode = stopCode
        self.bikeShareId = bikeShareId
        self.wheelchairBoarding = wheelchairBoarding
        self.isFlexArea = isFlexArea
    }
}

extension Place {
    /// True when this place is a single transit stop, the only kind of place with a
    /// `wheelchairBoarding` to report. A flex ride can pick a rider up or drop them off
    /// anywhere in an area, and that end isn't a stop even though OTP sends it with one.
    var isStop: Bool {
        isFlexArea != true && (stopId != nil || vertexType == "TRANSIT")
    }
}
