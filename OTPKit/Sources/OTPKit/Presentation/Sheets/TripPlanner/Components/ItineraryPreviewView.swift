//
//  ItineraryPreviewView.swift
//
//
//  Created by Aaron Brethorst on 10/21/25.
//

import SwiftUI
import Flow

/// Renders an entire Itinerary preview for a trip.
struct ItineraryPreviewView: View {
    @Environment(\.otpTheme) private var theme
    @Environment(\.wheelchairRouting) private var wheelchairRouting

    let itinerary: Itinerary
    let onItinerarySelected: (Itinerary) -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(Formatters.formatTimeDuration(itinerary.duration))
                    .font(.title)
                    .fontWeight(.semibold)
                HStack(spacing: 4) {
                    Text(OTPLoc("trip_preview.depart_label"))
                        .foregroundStyle(.secondary)
                    Text(Formatters.formatDateToTime(itinerary.startTime))
                        .fontWeight(.medium)
                    Text("•")
                        .foregroundStyle(.secondary)
                    Text(OTPLoc("trip_preview.arrive_label"))
                        .foregroundStyle(.secondary)
                    Text(Formatters.formatDateToTime(itinerary.endTime))
                        .fontWeight(.medium)
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)

                legsFlow(itinerary: itinerary)
                    .frame(
                        maxWidth: .infinity,
                        alignment: .leading
                    )

                if let alertStyle = ServiceAlertStyle.style(for: itinerary.serviceAlerts) {
                    ServiceAlertBadge(style: alertStyle)
                        .padding(.top, 4)
                }

                if let text = WheelchairAccessMark.tripLine(for: itinerary.wheelchairAccess, wheelchairRouting: wheelchairRouting) {
                    WheelchairAccessLine(text: text)
                        .font(.subheadline)
                        .padding(.top, 4)
                }
            }

            goButton(itinerary: itinerary)
        }
        .padding(8)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func goButton(itinerary: Itinerary) -> some View {
        Button(action: {
            onItinerarySelected(itinerary)
        }, label: {
            VStack(spacing: 2) {
                Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                    .font(.system(size: 16, weight: .semibold))
                Text(OTPLoc("trip_planner.go", comment: "Starts the selected itinerary"))
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(.white)
            .frame(width: 50, height: 50)
            .background(theme.primaryColor)
            .clipShape(RoundedRectangle(cornerRadius: 12))
        })
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func legView(for leg: Leg) -> some View {
        if leg.walkMode {
            ItineraryLegWalkView(leg: leg)
        } else if leg.isRentalRide || LegMode(otpMode: leg.mode) == .bicycle {
            ItineraryLegBikeView(leg: leg)
        } else if let routeType = leg.routeType, routeType != .nonTransit {
            ItineraryLegVehicleView(leg: leg)
        } else {
            ItineraryLegUnknownView(leg: leg)
        }
    }

    @ViewBuilder
    private func legsFlow(itinerary: Itinerary) -> some View {
        HFlow(alignment: .center, spacing: 4) {
            ForEach(Array(zip(itinerary.relevantLegs.indices, itinerary.relevantLegs)), id: \.1) { index, leg in
                legView(for: leg)
                if index < itinerary.relevantLegs.count - 1 {
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: 8))
                }
            }
        }
    }
}

#Preview {
    ItineraryPreviewView(itinerary: PreviewHelpers.buildItin(legsCount: 3)) { _ in }
}
