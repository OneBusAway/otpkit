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
import MapKit
import OSLog

/// Represents a travel itinerary with detailed segments and timings.
public struct Itinerary: Codable, Hashable {
    /// Total duration of the itinerary in seconds.
    public let duration: Int

    /// Start time of the itinerary.
    public let startTime: Date

    /// End time of the itinerary.
    public let endTime: Date

    /// Total walking time in seconds within the itinerary.
    public let walkTime: Int

    /// Total transit time in seconds within the itinerary.
    public let transitTime: Int

    /// Total waiting time in seconds within the itinerary.
    public let waitingTime: Int

    /// Total walking distance in meters within the itinerary.
    public let walkDistance: Double

    /// Indicates whether the walking distance limit was exceeded.
    public let walkLimitExceeded: Bool

    /// Total elevation lost in meters within the itinerary.
    public let elevationLost: Double

    /// Total elevation gained in meters within the itinerary.
    public let elevationGained: Double

    /// Number of transfers within the itinerary.
    public let transfers: Int

    /// Array of `Leg` objects representing individual segments of the itinerary.
    public let legs: [Leg]

    /// Array of `Leg` objects with walk less than 1 minute in duration removed
    /// and consecutive legs with the same route merged.
    public var relevantLegs: [Leg] {
        // First, filter out short walks
        let filteredLegs = legs.filter { leg in
            if leg.walkMode {
                return leg.duration > 60
            } else {
                return true
            }
        }

        // Then, merge consecutive legs with the same route
        var mergedLegs: [Leg] = []
        var currentLeg: Leg?

        for leg in filteredLegs {
            guard let current = currentLeg else {
                currentLeg = leg
                continue
            }

            if Leg.shouldMergeLegs(leg1: current, leg2: leg) {
                // Merge by creating a new leg with combined properties
                currentLeg = Leg.mergeLegs(leg1: current, leg2: leg)
            } else {
                // Add the current leg to results and start a new one
                mergedLegs.append(current)
                currentLeg = leg
            }
        }

        // Don't forget to add the last leg
        if let last = currentLeg {
            mergedLegs.append(last)
        }

        return mergedLegs
    }

    /// Every service alert on this itinerary's transit legs, each once, in the order
    /// the legs run. See `Leg.serviceAlerts` for why other legs' alerts are left out.
    public var serviceAlerts: [ServiceAlert] {
        ServiceAlert.deduplicated(legs.flatMap(\.serviceAlerts))
    }

    public var summary: String {
        let time = Formatters.formatDateToTime(startTime)
        let formattedDuration = Formatters.formatTimeDuration(duration)
        return OTPLoc("itinerary.summary",
                      comment: "Summary of an itinerary: departure time, then duration",
                      time, formattedDuration)
    }

    /// Calculates a bounding box for the coordinates represented by this Itinerary's `Leg`s.
    public var boundingBox: MKMapRect? {
        let coordinates = legs.flatMap { leg in
            leg.decodePolyline() ?? []
        }

        guard let firstCoordinate = coordinates.first else {
            Logger.main.warning("boundingBox: No coordinates found, returning nil")
            return nil
        }

        // Initialize with first coordinate to avoid infinity issues
        var minPoint = MKMapPoint(firstCoordinate)
        var maxPoint = minPoint

        // Find the bounding box by comparing all map points
        for coordinate in coordinates.dropFirst() {
            let point = MKMapPoint(coordinate)
            minPoint.x = min(minPoint.x, point.x)
            minPoint.y = min(minPoint.y, point.y)
            maxPoint.x = max(maxPoint.x, point.x)
            maxPoint.y = max(maxPoint.y, point.y)
        }

        return MKMapRect(
            origin: minPoint,
            size: MKMapSize(width: maxPoint.x - minPoint.x, height: maxPoint.y - minPoint.y)
        )
    }
}
