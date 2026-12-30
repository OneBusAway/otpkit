//
//  TripPlannerResultsView.swift
//  OTPKit
//
//  Created by Manu on 2025-07-06.
//

import SwiftUI

public struct TripPlannerResultsView: View {
    @Environment(\.otpTheme) private var theme
    @EnvironmentObject private var tripPlannerVM: TripPlannerViewModel

    let availableItineraries: [Itinerary]
    let onItinerarySelected: (Itinerary) -> Void
    let onItineraryPreview: (Itinerary) -> Void

    enum LegViewType {
        case vehicle
        case walk
        case unknown
    }

    struct RowID: Hashable {
        let itinerary: Itinerary
        let occurrence: Int
    }

    struct ItineraryRowItem: Identifiable, Equatable {
        let id: RowID
        let itinerary: Itinerary
    }

    /// Assigns each occurrence of an equal itinerary a distinct ID that remains stable
    /// when earlier trips are prepended by paging.
    static func rowItems(for itineraries: [Itinerary]) -> [ItineraryRowItem] {
        var counts: [Itinerary: Int] = [:]
        return itineraries.map { itinerary in
            let occurrence = counts[itinerary, default: 0]
            counts[itinerary] = occurrence + 1
            return ItineraryRowItem(
                id: RowID(itinerary: itinerary, occurrence: occurrence),
                itinerary: itinerary
            )
        }
    }

    // MARK: - Initialization
    public init(
        availableItineraries: [Itinerary],
        onItinerarySelected: @escaping (Itinerary) -> Void = { _ in },
        onItineraryPreview: @escaping (Itinerary) -> Void = { _ in }
    ) {
        self.availableItineraries = availableItineraries
        self.onItinerarySelected = onItinerarySelected
        self.onItineraryPreview = onItineraryPreview
    }

    // MARK: - Body
    public var body: some View {
        VStack(spacing: 0) {
            if hasItineraries {
                itinerariesScrollView()
            } else {
                Text(OTPLoc("trip_results.no_trips_found", comment: "Shown when no itineraries were returned"))
                    .foregroundStyle(theme.secondaryColor)
                    .padding()
            }
        }
    }

    // MARK: - View Components
    private func itinerariesScrollView() -> some View {
        LazyVStack(spacing: 8) {
            ForEach(Self.rowItems(for: availableItineraries)) { item in
                let itinerary = item.itinerary
                Button(action: {
                    onItineraryPreview(itinerary)
                }, label: {
                    ItineraryPreviewView(itinerary: itinerary, onItinerarySelected: onItinerarySelected)
                })
                // One label for the row; the Go button inside stays a named action.
                .accessibilityLabel(PlannerSpeech.itineraryRow(itinerary, wheelchairRouting: tripPlannerVM.isWheelchairAccessible))
                .foregroundStyle(.foreground)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(.regularMaterial)
                        .shadow(radius: 2) // ok now i made it ugly :(
                )
            }
        }
        .padding(.horizontal, 16)
        .environment(\.wheelchairRouting, tripPlannerVM.isWheelchairAccessible)
    }

    // MARK: - Helper Methods
    private var hasItineraries: Bool {
        !availableItineraries.isEmpty
    }

    private func getLegViewType(for leg: Leg) -> LegViewType {
        switch leg.mode.lowercased() {
        case "walk":
            return .walk
        case "bus", "train", "tram", "subway", "ferry":
            return .vehicle
        default:
            return .unknown
        }
    }
}

#Preview {
    let itineraries = [
        PreviewHelpers.buildItin(legsCount: 3),
        PreviewHelpers.buildItin(legsCount: 4)
    ]
    TripPlannerResultsView(availableItineraries: itineraries) { _ in
        //
    } onItineraryPreview: { _ in
        //
    }
}

#Preview {
    TripPlannerResultsView(availableItineraries: []) { _ in
        //
    } onItineraryPreview: { _ in
        //
    }
}
