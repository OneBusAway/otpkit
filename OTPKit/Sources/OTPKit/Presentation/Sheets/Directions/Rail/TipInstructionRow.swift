//
//  TipInstructionRow.swift
//  OTPKit
//
//  Copyright © Open Transit Software Foundation
//  This source code is licensed under the Apache 2.0 license found in the
//  LICENSE file in the root directory of this source tree.
//

import SwiftUI

/// The collapsed bar's instruction: icon, title and, when there is one, a time, given
/// as three views in that order.
///
/// One row up to xxxLarge. At the accessibility sizes the title would be left a few
/// letters wide between the other two, so it moves under them. The time stays on the
/// first line, where the bar's height can't push it out of view.
struct TipInstructionRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if LargeTextLayout.stacksControls(at: dynamicTypeSize) {
            Group(subviews: content()) { parts in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        parts.first
                        Spacer()
                        ForEach(parts.dropFirst(2)) { $0 }
                    }
                    ForEach(parts.dropFirst().prefix(1)) { $0 }
                }
            }
        } else {
            HStack(alignment: .top, spacing: 12, content: content)
        }
    }
}
