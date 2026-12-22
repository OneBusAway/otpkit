//
//  DirectionLegVehicleView.swift
//  OTPKit
//
//  Created by Hilmy Veradin on 08/08/24.
//

import SwiftUI

struct DirectionLegVehicleView: View {
    let leg: Leg

    @Environment(\.wheelchairRouting) private var wheelchairRouting
    @State private var showsStops = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                // Boarding section
                DirectionLegContainerView {
                    routeBadge
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(backgroundColor)
                        .foregroundStyle(.white)
                        .font(.caption)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        // A route number repeats `boardingText`; a mode symbol adds the mode.
                        .accessibilityHidden(leg.routeShortName != nil)
                } rightContent: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(boardingText)
                            .font(.headline)

                        HStack(alignment: .firstTextBaseline) {
                            Text(leg.headsign ?? "")
                            wheelchairSymbol(for: wheelchairMarks.vehicle)
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                        HStack {
                            // The boarding stop, not `leg.to` — that is where the rider gets off,
                            // and it is shown in the alighting section below.
                            if let stopCode = leg.from.stopCode {
                                Text(OTPLoc("leg.stop_id", comment: "Transit stop identifier", stopCode))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }

                            Text(OTPLoc("leg.scheduled_at", comment: "Scheduled departure time for a transit leg",
                                        Formatters.formatDateToTime(leg.startTime)))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            wheelchairSymbol(for: wheelchairMarks.boardingStop)
                        }

                        wheelchairLine(for: wheelchairMarks.vehicle)
                        wheelchairLine(for: wheelchairMarks.boardingStop)
                    }
                }
                .accessibilityElement(children: .combine)
                .padding(.bottom, 4)

                rideStops

                // Alighting section
                DirectionLegContainerView {
                    // Empty space to align with the route badge
                    Color.clear
                } rightContent: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(OTPLoc("leg.deboard_at", comment: "Label for where the rider exits the vehicle"))
                            .font(.headline)

                        Text(leg.to.name)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        HStack {
                            if let stopCode = leg.to.stopCode {
                                Text(OTPLoc("leg.stop_id", comment: "Transit stop identifier", stopCode))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }

                            Text(OTPLoc("leg.arrives_at", comment: "Arrival time for a transit leg",
                                        Formatters.formatDateToTime(leg.endTime)))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)

                            wheelchairSymbol(for: wheelchairMarks.alightingStop)
                        }

                        wheelchairLine(for: wheelchairMarks.alightingStop)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Spacer()
        }
    }

    // MARK: - Stops along the ride

    /// "Ride 5 stops", which expands to the stops passed on the way, each with
    /// its time when the server sent one. The stop where the rider gets off
    /// follows in the alighting section, so it isn't repeated here.
    @ViewBuilder
    private var rideStops: some View {
        if let stops = leg.intermediateStops, !stops.isEmpty {
            DirectionLegContainerView {
                Color.clear
            } rightContent: {
                DisclosureGroup(isExpanded: $showsStops) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(stops.enumerated()), id: \.offset) { _, stop in
                            RideStopRow(name: stop.name, time: stop.arrival ?? stop.departure)
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text(OTPLoc("leg.ride_stops_fmt",
                                comment: "Expandable list of the stops on a transit ride; the argument is a stop count such as 5 stops",
                                RailText.stops(stops.count + 1)))
                        .font(.subheadline)
                        // A plain color: `.secondary` would shade the label's tint and read pale.
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(.bottom, 4)
        }
    }

    // MARK: - Wheelchair access

    private var wheelchairMarks: WheelchairAccessMark.Ride {
        WheelchairAccessMark.Ride(leg, wheelchairRouting: wheelchairRouting)
    }

    @ViewBuilder
    private func wheelchairSymbol(for mark: WheelchairAccessMark?) -> some View {
        if case .symbol(let label) = mark {
            WheelchairAccessSymbol(label: label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func wheelchairLine(for mark: WheelchairAccessMark?) -> some View {
        if case .line(let text) = mark {
            WheelchairAccessLine(text: text)
                .font(.subheadline)
        }
    }

    /// The badge column is 40 points wide: room for a route number, not for a line name.
    /// A route with only a long name ("Red Line") shows its mode's symbol here instead,
    /// and is named in full by `boardingText`.
    @ViewBuilder
    private var routeBadge: some View {
        if let shortName = leg.routeShortName {
            Text(shortName)
        } else {
            Image(systemName: modeSymbolName)
                .accessibilityLabel(leg.modeDisplayName)
        }
    }

    private var modeSymbolName: String {
        switch LegMode(otpMode: leg.mode) {
        case .subway:
            "lightrail.fill"
        case .tram, .rail, .monorail:
            "tram.fill"
        case .ferry:
            "ferry.fill"
        case .cableCar, .gondola, .funicular:
            "cablecar.fill"
        case .airplane:
            "airplane"
        default:
            "bus.fill"
        }
    }

    private var backgroundColor: Color {
        if leg.mode == "TRAM" {
            Color.blue
        } else if leg.mode == "BUS" {
            Color.green
        } else {
            Color.pink
        }
    }

    private var boardingText: String {
        let agency = leg.agencyName ?? ""
        guard let route = leg.routeName else {
            return OTPLoc("leg.board_agency_only", comment: "Board a vehicle when no route is known: agency", agency)
        }
        return OTPLoc("leg.board_with_route",
                      comment: "Board a vehicle: agency name, then route identifier",
                      agency, route)
    }
}

#Preview {
    DirectionLegVehicleView(leg: PreviewHelpers.buildLeg())
}
