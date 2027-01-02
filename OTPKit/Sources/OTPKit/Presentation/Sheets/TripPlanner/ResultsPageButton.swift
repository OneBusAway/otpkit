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

/// The trip results with "Earlier trips" and "Later trips" at either end, each where its
/// trips will appear: earlier above for a depart-at plan, later above for arrive-by.
struct PagedTripResults: View {
    @ObservedObject var viewModel: TripPlannerViewModel

    var body: some View {
        let top = ItineraryPaging.topDirection(arriveBy: viewModel.paging?.request.arriveBy ?? false)
        let bottom: ResultsPageDirection = top == .earlier ? .later : .earlier

        VStack(spacing: 8) {
            pageButton(top)
            TripPlannerResultsView(
                availableItineraries: viewModel.itineraries,
                onItinerarySelected: viewModel.handleTripStarted,
                onItineraryPreview: viewModel.handleItineraryPreview
            )
            .environment(\.wheelchairRouting, viewModel.isWheelchairAccessible)
            pageButton(bottom)
        }
    }

    /// The earlier or later trips button, with its note, when either is on offer.
    @ViewBuilder
    private func pageButton(_ direction: ResultsPageDirection) -> some View {
        let showsButton = viewModel.offersPage(direction)
        let note = viewModel.pageNote(direction)
        if showsButton || note != nil {
            ResultsPageButton(
                direction: direction,
                showsButton: showsButton,
                isLoading: viewModel.paging?.loading == direction,
                isEnabled: viewModel.paging?.loading == nil,
                note: note
            ) {
                viewModel.loadPage(direction)
            }
            .padding(.horizontal, 16)
        }
    }
}

/// "Earlier trips" or "Later trips" at one end of the results, with a note under it
/// about its last load. Either part can be absent: the note stays after a load that
/// ended paging that way.
struct ResultsPageButton: View {
    let direction: ResultsPageDirection
    let showsButton: Bool
    /// This button's page is loading.
    let isLoading: Bool
    /// False while any page loads: one at a time.
    let isEnabled: Bool
    let note: ItineraryPaging.Note?
    let action: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            if showsButton {
                Button(action: action) {
                    HStack(spacing: 8) {
                        if isLoading {
                            ProgressView()
                                .accessibilityHidden(true)
                        }
                        Text(isLoading ? ResultsPageText.loading(direction) : ResultsPageText.title(direction))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!isEnabled)
                .accessibilityHint(ResultsPageText.hint(direction))
            }

            if let note {
                Text(ResultsPageText.note(note, direction: direction))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

/// The words for earlier and later trips, in one place so tests can read them.
enum ResultsPageText {
    static func title(_ direction: ResultsPageDirection) -> String {
        switch direction {
        case .earlier: OTPLoc("trip_results.earlier", comment: "Button that loads trips leaving before the ones shown")
        case .later: OTPLoc("trip_results.later", comment: "Button that loads trips leaving after the ones shown")
        }
    }

    static func hint(_ direction: ResultsPageDirection) -> String {
        switch direction {
        case .earlier: OTPLoc("trip_results.earlier_hint", comment: "VoiceOver hint for the button that loads earlier trips")
        case .later: OTPLoc("trip_results.later_hint", comment: "VoiceOver hint for the button that loads later trips")
        }
    }

    static func loading(_ direction: ResultsPageDirection) -> String {
        switch direction {
        case .earlier: OTPLoc("trip_results.loading_earlier", comment: "Shown on the earlier trips button while they load")
        case .later: OTPLoc("trip_results.loading_later", comment: "Shown on the later trips button while they load")
        }
    }

    static func note(_ note: ItineraryPaging.Note, direction: ResultsPageDirection) -> String {
        switch (note, direction) {
        case (.noneFound, .earlier):
            OTPLoc("trip_results.none_earlier", comment: "Loading earlier trips found none that were not already shown")
        case (.noneFound, .later):
            OTPLoc("trip_results.none_later", comment: "Loading later trips found none that were not already shown")
        case (.failed, .earlier):
            OTPLoc("trip_results.failed_earlier", comment: "Earlier trips could not be loaded; the trips shown stay")
        case (.failed, .later):
            OTPLoc("trip_results.failed_later", comment: "Later trips could not be loaded; the trips shown stay")
        }
    }

    /// What VoiceOver says after a page loads: how many trips it added, or that it found none.
    static func announcement(added: Int, direction: ResultsPageDirection) -> String {
        switch (added, direction) {
        case (...0, _):
            note(.noneFound, direction: direction)
        case (1, .earlier):
            OTPLoc("trip_results.added_earlier_one", comment: "VoiceOver: one earlier trip was added to the results")
        case (1, .later):
            OTPLoc("trip_results.added_later_one", comment: "VoiceOver: one later trip was added to the results")
        case (_, .earlier):
            OTPLoc("trip_results.added_earlier_fmt", comment: "VoiceOver: how many earlier trips were added to the results", added)
        case (_, .later):
            OTPLoc("trip_results.added_later_fmt", comment: "VoiceOver: how many later trips were added to the results", added)
        }
    }
}
