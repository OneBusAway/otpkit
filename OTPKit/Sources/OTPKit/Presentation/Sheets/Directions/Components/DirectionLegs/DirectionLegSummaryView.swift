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

/// Shared instruction and distance/duration summary used by walk and bike direction rows.
struct DirectionLegSummaryView: View {
    let instruction: String
    let leg: Leg

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(instruction)
                .font(.title3)
                .fontWeight(.bold)
                .fixedSize(horizontal: false, vertical: true)

            Text(SpokenText.duration(leg.duration) {
                OTPLoc("leg.walk_distance_duration",
                       comment: "Walking distance followed by approximate duration",
                       Formatters.formatDistance(Int(leg.distance)), $0)
            })
            .foregroundStyle(.gray)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
