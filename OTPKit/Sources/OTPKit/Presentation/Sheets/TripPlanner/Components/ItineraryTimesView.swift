//
//  ItineraryTimesView.swift
//  OTPKit
//
//  Copyright © Open Transit Software Foundation
//  This source code is licensed under the Apache 2.0 license found in the
//  LICENSE file in the root directory of this source tree.
//

import SwiftUI

/// The "Depart: 9:16 AM • Arrive: 9:37 AM" line of a results row.
///
/// One line wherever it fits. Where it doesn't, from about xxxLarge text up, five
/// texts squeezed into a row split the times themselves ("9:16 A M"), so it becomes
/// two lines, each one text that wraps between words.
struct ItineraryTimesView: View {
    let itinerary: Itinerary

    var body: some View {
        ViewThatFits(in: .horizontal) {
            oneLine
            twoLines
        }
        .font(.subheadline)
    }

    private var oneLine: some View {
        HStack(spacing: 4) {
            Text(departLabel)
                .foregroundStyle(.secondary)
            Text(departTime)
                .fontWeight(.medium)
            Text("•")
                .foregroundStyle(.secondary)
            Text(arriveLabel)
                .foregroundStyle(.secondary)
            Text(arriveTime)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
        }
    }

    private var twoLines: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(Text(departLabel).foregroundStyle(.secondary)) \(Text(departTime).fontWeight(.medium))")
            Text("\(Text(arriveLabel)) \(Text(arriveTime).fontWeight(.medium))")
                .foregroundStyle(.secondary)
        }
        // The row is a button's label, where wrapped text is centred by default.
        .multilineTextAlignment(.leading)
    }

    private var departLabel: String { OTPLoc("trip_preview.depart_label") }
    private var arriveLabel: String { OTPLoc("trip_preview.arrive_label") }
    private var departTime: String { Formatters.formatDateToTime(itinerary.startTime) }
    private var arriveTime: String { Formatters.formatDateToTime(itinerary.endTime) }
}
