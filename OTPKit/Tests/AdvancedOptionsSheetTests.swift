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

import Testing
import Foundation
import SwiftUI
import ViewInspector
@testable import OTPKit

@Suite("AdvancedOptionsSheet Tests", .serialized)
@MainActor
struct AdvancedOptionsSheetTests {

    private static let referenceDate = Date(timeIntervalSince1970: 1_700_000_000)

    private func createViewModel() -> TripPlannerViewModel {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "OTPKit.TripOptions.wheelchairAccessible")
        defaults.removeObject(forKey: "OTPKit.TripOptions.maxWalkingDistance")
        defaults.removeObject(forKey: "OTPKit.TripOptions.routePreference")

        let config = TestFixtures.makeOTPConfiguration()
        let mapCoordinator = MapCoordinator(mapProvider: MockMapProvider())
        let viewModel = TripPlannerViewModel(
            config: config,
            apiService: TestFixtures.MockAPIService(),
            mapCoordinator: mapCoordinator,
            notificationCenter: NotificationCenter()
        )
        // Pin known defaults in case a background UserDefaults save from another
        // parallel suite completed between clearing UserDefaults and init.
        viewModel.isWheelchairAccessible = false
        viewModel.routePreference = .fastestTrip
        viewModel.maxWalkingDistance = .oneMile
        return viewModel
    }

    // MARK: - Draft State Tests

    @Test("Draft snapshots existing options from TripPlannerViewModel")
    func draftSnapshotsViewModelState() {
        let viewModel = createViewModel()
        let savedDate = Self.referenceDate.addingTimeInterval(3600)
        let savedTime = Self.referenceDate.addingTimeInterval(7200)
        viewModel.timePreference = .arriveBy
        viewModel.departureDate = savedDate
        viewModel.departureTime = savedTime
        viewModel.isWheelchairAccessible = true
        viewModel.routePreference = .fewestTransfers
        viewModel.maxWalkingDistance = .halfMile

        let draft = AdvancedOptionsSheet.Draft(from: viewModel, now: Self.referenceDate)

        #expect(draft.timePreference == .arriveBy)
        #expect(draft.departureDate == savedDate)
        #expect(draft.departureTime == savedTime)
        #expect(draft.isWheelchairAccessible == true)
        #expect(draft.routePreference == .fewestTransfers)
        #expect(draft.maxWalkingDistance == .halfMile)
    }

    @Test("Draft defaults departureDate and departureTime to now when unset")
    func draftDefaultsNilDateAndTimeToNow() {
        let viewModel = createViewModel()

        let draft = AdvancedOptionsSheet.Draft(from: viewModel, now: Self.referenceDate)

        #expect(draft.timePreference == .leaveNow)
        #expect(draft.departureDate == Self.referenceDate)
        #expect(draft.departureTime == Self.referenceDate)
    }

    @Test("Discarding draft edits leaves TripPlannerViewModel untouched")
    func discardingDraftLeavesViewModelUntouched() {
        let viewModel = createViewModel()
        var draft = AdvancedOptionsSheet.Draft(from: viewModel, now: Self.referenceDate)

        draft.timePreference = .departAt
        draft.departureDate = Self.referenceDate.addingTimeInterval(1800)
        draft.departureTime = Self.referenceDate.addingTimeInterval(1800)
        draft.isWheelchairAccessible = true
        draft.routePreference = .fewestTransfers
        draft.maxWalkingDistance = .twoMiles

        // Cancel / swipe-to-dismiss never calls `apply(to:)`.
        #expect(viewModel.timePreference == .leaveNow)
        #expect(viewModel.departureDate == nil)
        #expect(viewModel.departureTime == nil)
        #expect(viewModel.isWheelchairAccessible == false)
        #expect(viewModel.routePreference == .fastestTrip)
        #expect(viewModel.maxWalkingDistance == .oneMile)
    }

    @Test("Applying draft commits all options for scheduled time preferences", arguments: [
        TimePreference.departAt,
        TimePreference.arriveBy
    ])
    func applyCommitsScheduledTimeOptions(preference: TimePreference) {
        let viewModel = createViewModel()
        let targetDate = Self.referenceDate.addingTimeInterval(86_400)
        let targetTime = Self.referenceDate.addingTimeInterval(3600)

        var draft = AdvancedOptionsSheet.Draft(from: viewModel, now: Self.referenceDate)
        draft.timePreference = preference
        draft.departureDate = targetDate
        draft.departureTime = targetTime
        draft.isWheelchairAccessible = true
        draft.routePreference = .fewestTransfers
        draft.maxWalkingDistance = .quarterMile

        draft.apply(to: viewModel)

        #expect(viewModel.timePreference == preference)
        #expect(viewModel.departureDate == targetDate)
        #expect(viewModel.departureTime == targetTime)
        #expect(viewModel.isWheelchairAccessible == true)
        #expect(viewModel.routePreference == .fewestTransfers)
        #expect(viewModel.maxWalkingDistance == .quarterMile)
    }

    @Test("Applying leaveNow clears departureDate and departureTime so later drafts use fresh time")
    func applyLeaveNowClearsStoredDates() {
        let viewModel = createViewModel()
        viewModel.timePreference = .departAt
        viewModel.departureDate = Self.referenceDate
        viewModel.departureTime = Self.referenceDate

        var draft = AdvancedOptionsSheet.Draft(from: viewModel, now: Self.referenceDate)
        draft.timePreference = .leaveNow
        draft.isWheelchairAccessible = true
        draft.apply(to: viewModel)

        #expect(viewModel.timePreference == .leaveNow)
        #expect(viewModel.departureDate == nil)
        #expect(viewModel.departureTime == nil)
        #expect(viewModel.isWheelchairAccessible == true)

        let later = Self.referenceDate.addingTimeInterval(7200)
        let reopenedDraft = AdvancedOptionsSheet.Draft(from: viewModel, now: later)
        #expect(reopenedDraft.departureDate == later)
        #expect(reopenedDraft.departureTime == later)
    }

    @Test("Applying modified draft clears stale tripPlanResponse while unchanged draft preserves it")
    func applyInvalidatesTripPlanOnlyWhenOptionsChange() {
        let viewModel = createViewModel()
        viewModel.tripPlanResponse = TestHelpers.response(with: [TestHelpers.itinerary()])

        // Applying an unchanged draft keeps existing itineraries
        let unchangedDraft = AdvancedOptionsSheet.Draft(from: viewModel, now: Self.referenceDate)
        unchangedDraft.apply(to: viewModel)
        #expect(viewModel.tripPlanResponse != nil)

        // Applying a modified draft clears stale itineraries
        var modifiedDraft = AdvancedOptionsSheet.Draft(from: viewModel, now: Self.referenceDate)
        modifiedDraft.isWheelchairAccessible = true
        modifiedDraft.apply(to: viewModel)
        #expect(viewModel.tripPlanResponse == nil)
    }

    // MARK: - View Interaction Tests

    @Test("Editing controls in AdvancedOptionsSheet updates sheet state without mutating ViewModel before Done")
    func editingControlsDoesNotMutateViewModelBeforeDone() throws {
        let viewModel = createViewModel()
        var didRun = false
        var inspectionError: Error?

        var sut = AdvancedOptionsSheet()
        sut.didAppear = { view in
            didRun = true
            do {
                let initial = try view.inspect()

                // Tap "Depart At" option row
                let departAtRow = try initial.find(OptionRowView.self) { row in
                    try row.actualView().title == TimePreference.departAt.title
                }
                try departAtRow.actualView().action()

                // Tap "Fewest Transfers" option row
                let fewestTransfersRow = try initial.find(OptionRowView.self) { row in
                    try row.actualView().title == RoutePreference.fewestTransfers.title
                }
                try fewestTransfersRow.actualView().action()

                // Toggle wheelchair accessibility
                try initial.find(ViewType.Toggle.self).tap()

                // Re-inspect the live hosted sheet to confirm all three controls updated draft state
                let updated = try view.inspect()
                let updatedDepartAt = try updated.find(OptionRowView.self) { row in
                    try row.actualView().title == TimePreference.departAt.title
                }
                let updatedFewestTransfers = try updated.find(OptionRowView.self) { row in
                    try row.actualView().title == RoutePreference.fewestTransfers.title
                }
                let departAtSelected = try updatedDepartAt.actualView().isSelected
                let fewestTransfersSelected = try updatedFewestTransfers.actualView().isSelected
                let wheelchairOn = try updated.find(ViewType.Toggle.self).isOn()

                #expect(departAtSelected == true)
                #expect(fewestTransfersSelected == true)
                #expect(wheelchairOn == true)
                #expect(throws: Never.self) { try updated.find(TimeSelectionView.self) }
            } catch {
                inspectionError = error
            }
        }

        ViewHosting.host(view: sut.environmentObject(viewModel))
        defer { ViewHosting.expel() }

        if let inspectionError {
            throw inspectionError
        }
        #expect(didRun == true)

        // ViewModel must still hold original defaults until Done is tapped
        #expect(viewModel.timePreference == .leaveNow)
        #expect(viewModel.departureDate == nil)
        #expect(viewModel.departureTime == nil)
        #expect(viewModel.routePreference == .fastestTrip)
        #expect(viewModel.isWheelchairAccessible == false)
    }
}
