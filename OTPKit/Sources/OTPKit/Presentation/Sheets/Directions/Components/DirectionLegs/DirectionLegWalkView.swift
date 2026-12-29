//
//  DirectionLegWalkView.swift
//  OTPKit
//
//  Created by Hilmy Veradin on 08/08/24.
//

import SwiftUI

struct DirectionLegWalkView: View {
    let leg: Leg
    var didAppear: ((Self) -> Void)?
    @State private var showSteps = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DirectionLegContainerView {
                Image(systemName: "figure.walk")
                    .font(.system(size: 24))
                    .accessibilityHidden(true)
            } rightContent: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(OTPLoc("leg.walk_to", comment: "Instruction to walk to a place", leg.riderFacingToName))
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

                    Spacer()

                    // Toggle Button
                    if let steps = leg.steps, !steps.isEmpty {
                        Button(action: { showSteps.toggle() }, label: {
                            Image(systemName: showSteps ? "chevron.down.circle.fill" : "chevron.right.circle.fill")
                                .font(.system(size: 20))
                                .foregroundColor(.blue)
                        })
                        .buttonStyle(PlainButtonStyle())
                        .accessibilityLabel(showSteps
                            ? OTPLoc("leg.hide_steps", comment: "Hides a walking leg's turn-by-turn directions")
                            : OTPLoc("leg.show_steps", comment: "Shows a walking leg's turn-by-turn directions"))
                    }
                }
            }

            // MARK: Expandable Steps List View
            if showSteps, let steps = leg.steps {
                HStack(alignment: .top, spacing: 12) {
                    // Step descriptions
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                            Text(step.localizedInstruction)
                                .font(.subheadline)
                                .foregroundColor(.gray)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.leading, 20)
            }
        }
        .onAppear {
            didAppear?(self)
        }
    }

}

#Preview {
    DirectionLegWalkView(leg: PreviewHelpers.buildLeg())
}
