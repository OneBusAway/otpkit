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

/// The bell on a transit leg's get off row: asks the host to alert the rider as
/// they near `leg.to`. Not on the ride card, which sits right above that row while
/// the rider is aboard; two bells for one stop would read as two alerts.
struct GetOffAlertButton: View {
    let leg: Leg

    @Environment(\.getOffAlertProvider) private var provider

    var body: some View {
        if let control = Self.control(for: leg, provider: provider) {
            control
        }
    }

    /// The button to draw for `leg`, or nil for none: no provider, a leg that isn't
    /// transit or has no stop to get off at, or a provider answering `.unavailable`.
    /// Static so the rule and the leg a tap hands over are testable without the
    /// environment.
    static func control(for leg: Leg, provider: (any GetOffAlertProvider)?) -> GetOffAlertControl? {
        guard let provider, leg.transitLeg == true, leg.to.stopId != nil else { return nil }
        let state = provider.getOffAlertState(for: leg)
        guard state != .unavailable else { return nil }
        return GetOffAlertControl(state: state) {
            provider.toggleGetOffAlert(for: leg)
        }
    }
}

/// The drawn bell button for one get-off stop. VoiceOver reads its rail row as one
/// element that already names the stop, and a double tap on that element toggles
/// the alert, so the button adds no accessibility value of its own.
struct GetOffAlertControl: View {
    let state: GetOffAlertState
    let toggle: () -> Void

    @Environment(\.otpTheme) private var theme

    /// Apple's minimum tap target.
    private static let minimumHeight: CGFloat = 44

    var body: some View {
        Button(action: toggle) {
            Label {
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                if state == .working {
                    ProgressView()
                } else {
                    Image(systemName: state == .on ? "bell.fill" : "bell")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.primaryColor)
            .frame(minHeight: Self.minimumHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(state == .working)
    }

    private var title: String {
        state == .on
            ? OTPLoc("rail.get_off_alert_cancel", comment: "Button that cancels the alert near the rider's stop")
            : OTPLoc("rail.get_off_alert_set", comment: "Button that alerts the rider as they near the stop where they get off")
    }
}
