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

import SwiftUI

/// A ride's later departures at the foot of its card: the next vehicles from the same
/// stop to the same stop, for a rider who missed it or is about to. Fetches them while
/// it shows, and draws nothing where the server can't find them (see `LaterDepartures`).
struct LaterDeparturesSection: View {
    let leg: Leg
    let reason: LaterDeparturesReason
    let now: Date

    @Environment(\.laterDepartures) private var laterDepartures

    var body: some View {
        if let laterDepartures, let legID = leg.id {
            LaterDeparturesList(
                leg: leg,
                reason: reason,
                departures: laterDepartures.departures(after: legID, now: now) ?? []
            )
            .task(id: legID) {
                await laterDepartures.keepFresh(after: legID)
            }
        }
    }
}

/// The warning and the departures. Text only, so VoiceOver reads it as part of the
/// row. Empty until the server answers, unless the rider will miss the ride.
struct LaterDeparturesList: View {
    let leg: Leg
    let reason: LaterDeparturesReason
    let departures: [Leg]

    var body: some View {
        let showsWarning = reason == .missedConnection

        VStack(alignment: .leading, spacing: 6) {
            if showsWarning {
                Label {
                    Text(OTPLoc("rail.missed_connection_fmt",
                                comment: "Warning that the rider will reach this route's stop after it leaves",
                                RailText.routeName(leg)))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .font(.subheadline.weight(.semibold))
            }

            if !departures.isEmpty {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                ForEach(Array(departures.enumerated()), id: \.offset) { _, departure in
                    LaterDepartureRow(departure: departure)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, showsWarning || !departures.isEmpty ? 5 : 0)
    }

    private var title: String {
        switch reason {
        case .departed:
            return OTPLoc("rail.missed_it_later_departures",
                          comment: "Heading over the next departures, for a rider whose vehicle left without them")
        case .waiting, .missedConnection:
            return OTPLoc("rail.later_departures",
                          comment: "Heading over the next departures from the same stop to the same stop")
        }
    }
}

/// One later departure: route, time, and how its real-time prediction stands.
struct LaterDepartureRow: View {
    let departure: Leg

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                RouteBadge(leg: departure)
                timeText
                statusText
            }
        } else {
            HStack(spacing: 8) {
                RouteBadge(leg: departure)
                timeText
                statusText
            }
        }
    }

    private var timeText: some View {
        Text(Formatters.formatDateToTime(departure.startTime))
            .font(.subheadline.weight(.semibold))
    }

    private var statusText: some View {
        let status = departure.departureStatus
        return Text(status.localizedDescription)
            .font(.subheadline)
            .foregroundStyle(status.color)
    }
}
