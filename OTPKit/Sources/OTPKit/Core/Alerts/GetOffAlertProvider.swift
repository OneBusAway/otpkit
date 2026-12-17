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

import Observation
import SwiftUI

/// What the alert for one leg's get-off stop is doing right now.
public enum GetOffAlertState: Equatable, Sendable {
    /// No button: the host can't offer an alert here, or it would be too late.
    case unavailable
    case off
    /// The host is looking something up or waiting on the rider. Button disabled.
    case working
    case on
}

/// Lets the host app offer an alert as the rider nears the stop where a leg ends.
/// OTPKit draws the button; the host owns location, permissions and delivery.
/// `Observable`, so the rail redraws when the host's answer changes.
@MainActor
public protocol GetOffAlertProvider: AnyObject, Observable {
    /// The state of the alert at `leg.to`, the stop where the rider gets off.
    /// Read while drawing and on every rail refresh, so answer from memory, quickly,
    /// with no side effects.
    func getOffAlertState(for leg: Leg) -> GetOffAlertState

    /// The rider tapped the button: set the alert at `leg.to` if it is off, cancel it
    /// if it is on. Report progress through `getOffAlertState(for:)`.
    func toggleGetOffAlert(for leg: Leg)
}

private struct GetOffAlertProviderKey: EnvironmentKey {
    static var defaultValue: (any GetOffAlertProvider)? { nil }
}

extension EnvironmentValues {
    /// The host's get-off alert provider, set by `TripPlanner`. Nil means the rail
    /// shows no alert button.
    var getOffAlertProvider: (any GetOffAlertProvider)? {
        get { self[GetOffAlertProviderKey.self] }
        set { self[GetOffAlertProviderKey.self] = newValue }
    }
}
