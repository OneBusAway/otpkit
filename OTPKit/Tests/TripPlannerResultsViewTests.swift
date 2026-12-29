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
import Testing
@testable import OTPKit

@Suite("TripPlannerResultsView row identity")
struct TripPlannerResultsViewTests {
    @Test("Identical initial itineraries receive distinct stable per-occurrence IDs")
    func duplicateItinerariesGetUniqueStableIDs() {
        let repeated = TestHelpers.itinerary(duration: 900)
        let earlier = TestHelpers.itinerary(duration: 600)

        let initial = TripPlannerResultsView.rowItems(for: [repeated, repeated])
        #expect(initial.count == 2)
        #expect(Set(initial.map(\.id)).count == 2)

        let withEarlier = TripPlannerResultsView.rowItems(for: [earlier, repeated, repeated])
        #expect(withEarlier.count == 3)
        #expect(Set(withEarlier.map(\.id)).count == 3)
        #expect(withEarlier[1].id == initial[0].id)
        #expect(withEarlier[2].id == initial[1].id)
    }
}
