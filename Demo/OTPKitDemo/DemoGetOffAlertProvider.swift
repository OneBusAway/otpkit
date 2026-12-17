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
import OTPKit

/// Remembers which get-off stops the rider asked about, and nothing more. A real
/// host would arm a location alert in `toggleGetOffAlert(for:)`; the demo only
/// shows the button and its states.
@Observable
@MainActor
final class DemoGetOffAlertProvider: GetOffAlertProvider {
    private var stopIDs: Set<String> = []

    func getOffAlertState(for leg: Leg) -> GetOffAlertState {
        guard let stopID = leg.to.stopId else { return .unavailable }
        return stopIDs.contains(stopID) ? .on : .off
    }

    func toggleGetOffAlert(for leg: Leg) {
        guard let stopID = leg.to.stopId else { return }
        if stopIDs.remove(stopID) == nil {
            stopIDs.insert(stopID)
        }
    }

    /// Called when the trip ends, so the next trip starts with every bell off.
    func removeAll() {
        stopIDs.removeAll()
    }
}
