//
//  Untitled.swift
//  OTPKit
//
//  Created by Aaron Brethorst on 10/29/25.
//

import SwiftUI

/// A wrapper for the various `DirectionLeg{Type}View`s, with the leg's service
/// alerts under it.
struct DirectionLegView: View {
    let leg: Leg

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            legView

            if !leg.serviceAlerts.isEmpty {
                ServiceAlertsRow(alerts: leg.serviceAlerts)
            }
        }
    }

    @ViewBuilder
    private var legView: some View {
        switch LegMode(otpMode: leg.mode) {
        case .walk:
            DirectionLegWalkView(leg: leg)
        // OTP 2.x spells bicycle legs "BICYCLE" (rental rides included);
        // `LegMode` also accepts "BIKE", the OTP 1.x REST spelling.
        case .bicycle:
            DirectionLegBikeView(leg: leg)
        default:
            // Bus, tram, subway, rail, ferry and the rest are all boarded and left
            // the same way, so every transit leg shares the vehicle view.
            if leg.isTransitRide {
                DirectionLegVehicleView(leg: leg)
            } else {
                DirectionLegUnknownView(leg: leg)
            }
        }
    }
}
