//
//  TripShareLink.swift
//  OTPKit
//
//  Copyright © Open Transit Software Foundation
//  This source code is licensed under the Apache 2.0 license found in the
//  LICENSE file in the root directory of this source tree.
//

import SwiftUI

/// Sends the trip as the plain text of `TripShareText`, with its title as an email's subject.
struct TripShareLink: View {
    let share: TripShareText
    private let iconOnly: Bool

    init(origin: Location?, destination: Location?, itinerary: Itinerary, iconOnly: Bool = false) {
        share = TripShareText(origin: origin, destination: destination, itinerary: itinerary)
        self.iconOnly = iconOnly
    }

    var body: some View {
        ShareLink(item: share.text, subject: Text(share.title)) {
            if iconOnly {
                Self.icon
            } else {
                Self.label
            }
        }
    }

    private static var label: some View {
        Label(OTPLoc("share.trip", comment: "Button that sends a planned trip to someone as text"),
              systemImage: "square.and.arrow.up")
    }

    /// The icon alone, in a 44 point target of its own, for a header with no toolbar to
    /// size it. The frame is on the label, inside the button, so all of it takes the tap.
    /// A layout can hold a hidden copy to keep the button's width free.
    static var icon: some View {
        label
            .labelStyle(.iconOnly)
            .font(.title3)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}
