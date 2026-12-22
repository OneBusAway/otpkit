//
//  ErrorCardView.swift
//  OTPKit
//
//  Created by Manu on 2025-07-06.
//

import SwiftUI

struct ErrorCardView: View {
    let message: String
    let onDismiss: () -> Void

    @Environment(\.otpTheme) private var theme

    /// The card's title and message as one VoiceOver stop: "Error, <message>".
    static func spokenText(message: String) -> String {
        OTPLoc("common.error", comment: "Title of the error card") + ", " + message
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.red)
                    .font(.title2)
                    .accessibilityHidden(true)

                // Reads the message too, so the card is one stop before its Close button.
                Text(OTPLoc("common.error", comment: "Title of the error card"))
                    .font(.headline)
                    .foregroundColor(.primary)
                    .accessibilityLabel(Self.spokenText(message: message))

                Spacer()

                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.gray)
                        .font(.title3)
                }
            }

            Text(message)
                .font(.subheadline)
                .foregroundColor(theme.secondaryColor)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.background)
                .shadow(color: Color.black.opacity(0.1), radius: 10, x: 0, y: -5)
        )
        .padding(.horizontal)
    }
}

#Preview {
    ErrorCardView(message: "Something went wrong while planning your trip", onDismiss: {
        print("Oh i got dimissed")
    })
        .preferredColorScheme(.dark)
}
