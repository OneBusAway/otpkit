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
import Observation
import OSLog
import SwiftUI

/// Why the rail shows a ride's later departures.
enum LaterDeparturesReason: Equatable {
    /// The rider is at the stop, waiting for it.
    case waiting
    /// By the latest times, the leg before it ends after it leaves.
    case missedConnection
    /// It has left, and the rider may not be on it: it hasn't reached its next stop
    /// yet, or by the latest times the rider reached its stop after it left.
    case departed
}

extension TripProgress {
    /// How late, by the latest times, the rider can reach a ride's stop before the rail
    /// says they may miss it. Plans leave no slack: the walk to a ride ends as it leaves.
    /// Predictions move by seconds between fetches, and a vehicle waits at the stop, so
    /// a few seconds late is no warning.
    static let missedConnectionMargin: TimeInterval = 60

    /// How long after a ride with no stops on the way leaves the rider may still have
    /// missed it. It has no next stop to reach that would say they are aboard.
    static let nonstopRideDepartedWindow: TimeInterval = 120

    /// True when, by the latest times, the leg before the ride at `index` ends more than
    /// `missedConnectionMargin` after the ride leaves: the rider reaches its stop too
    /// late. A plan's own times never overlap, so only live times can make this true.
    func missesConnection(boardingLegAt index: Int) -> Bool {
        guard index > 0, index < legs.count, legs[index].transitLeg == true else { return false }
        return legs[index - 1].endTime.timeIntervalSince(legs[index].startTime) > Self.missedConnectionMargin
    }

    /// Why the rail shows the later departures of the ride at `index`, or nil when it
    /// doesn't. Only the ride the rider is heading for or has just reached qualifies:
    ///
    /// - before it leaves, when the rider is waiting at its stop, or will reach the stop
    ///   after it leaves;
    /// - after it leaves, until it reaches its next stop, for a rider who missed it, or
    ///   for as long as it runs when the rider reached its stop after it left. A ride
    ///   with no stops on the way counts as just left for `nonstopRideDepartedWindow`.
    ///
    /// A ride needs a leg id to be looked up, so REST plans, servers before OTP 2.7 and
    /// joined rides never qualify.
    func laterDeparturesReason(forLegAt index: Int) -> LaterDeparturesReason? {
        guard index >= 0, index < legs.count, legs[index].transitLeg == true, legs[index].id != nil else {
            return nil
        }

        switch phase {
        case .riding(let ridingIndex) where ridingIndex == index:
            return hasJustDeparted(legAt: index) || missesConnection(boardingLegAt: index) ? .departed : nil
        case .waiting(let boardingIndex) where boardingIndex == index:
            // At the stop with the ride still to come, the leg before has ended: no
            // connection is missed here.
            return .waiting
        default:
            guard nextBoardingIndex == index, missesConnection(boardingLegAt: index) else { return nil }
            return .missedConnection
        }
    }

    /// True while the ride at `index`, which the clock says the rider is on, is on its way
    /// to its first stop.
    private func hasJustDeparted(legAt index: Int) -> Bool {
        guard legs[index].intermediateStops?.isEmpty == false else {
            return now < legs[index].startTime.addingTimeInterval(Self.nonstopRideDepartedWindow)
        }
        return stopsRemaining(onLegAt: index) == totalStops(onLegAt: index)
    }
}

/// The departures after a started trip's rides, for a rider who missed one or is about
/// to. Fetches a ride's only while the rail shows them: `keepFresh(after:)` runs in the
/// showing view's task, so it stops when the view goes away.
@MainActor
@Observable
final class LaterDepartures {
    /// How many departures after a ride are asked for.
    static let count = 3

    private var departuresByLegID: [String: [Leg]] = [:]

    @ObservationIgnored private let service: any LaterDeparturesService
    @ObservationIgnored private let environment: LiveTripTimesEnvironment

    init(service: any LaterDeparturesService, environment: LiveTripTimesEnvironment) {
        self.service = service
        self.environment = environment
    }

    /// The departures after the ride with id `legID` that haven't left by `now`, soonest
    /// first, or nil before the first answer.
    func departures(after legID: String, now: Date) -> [Leg]? {
        departuresByLegID[legID]?.filter { $0.startTime > now }
    }

    /// Forgets every ride's departures, for when the trip they belong to is over.
    func clear() {
        departuresByLegID = [:]
    }

    /// Fetches the departures after the ride with id `legID`, then again every 30
    /// seconds, as live trip times do, until the task is cancelled. A failed fetch keeps
    /// the last answer and waits longer before the next.
    func keepFresh(after legID: String) async {
        var failures = 0
        while !Task.isCancelled {
            do {
                let departures = try await service.fetchLaterDepartures(after: legID, count: Self.count)
                guard !Task.isCancelled else { return }
                departuresByLegID[legID] = departures
                failures = 0
            } catch {
                guard !Task.isCancelled else { return }
                failures += 1
                Logger.main.warning("Keeping a ride's last later departures, fetching them failed: \(error.localizedDescription)")
            }

            do {
                try await environment.sleep(LiveTripTimes.delay(afterFailures: failures))
            } catch {
                return
            }
        }
    }
}

private struct LaterDeparturesKey: EnvironmentKey {
    static var defaultValue: LaterDepartures? { nil }
}

extension EnvironmentValues {
    /// Where the rail reads a ride's later departures. Nil when the server can't find
    /// them, and the rail shows none.
    var laterDepartures: LaterDepartures? {
        get { self[LaterDeparturesKey.self] }
        set { self[LaterDeparturesKey.self] = newValue }
    }
}
