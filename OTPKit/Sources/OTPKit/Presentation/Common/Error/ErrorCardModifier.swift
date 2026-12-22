//
//  ErrorCardModifier.swift
//  OTPKit
//
//  Created by Manu on 2025-07-06.
//

import SwiftUI

struct ErrorCardModifier: ViewModifier {
    let isPresented: Bool
    let message: String
    let onDismiss: () -> Void
    @State private var offset: CGFloat = 1000

    func body(content: Content) -> some View {
        ZStack {
            content

            if isPresented {
                VStack {
                    // At the largest text sizes a short sheet can't hold the whole
                    // message, and it was cut off; it scrolls instead.
                    ViewThatFits(in: .vertical) {
                        ErrorCardView(message: message, onDismiss: onDismiss)
                        ScrollView {
                            ErrorCardView(message: message, onDismiss: onDismiss)
                        }
                    }
                    .layoutPriority(1)
                    .offset(y: offset)

                    Spacer()
                }
                .transition(.opacity)
                .onAppear {
                    withAnimation(.spring()) {
                        offset = 0
                    }
                    // The card appears away from VoiceOver's focus; say what it says.
                    AccessibilityNotification.Announcement(message).post()
                }
                .onChange(of: message) { _, newMessage in
                    AccessibilityNotification.Announcement(newMessage).post()
                }
                .onDisappear {
                    offset = 1000
                }
            }
        }
    }
}

extension View {
    func errorCard(
        isPresented: Bool,
        message: String,
        onDismiss: @escaping () -> Void
    ) -> some View {
        modifier(ErrorCardModifier(
            isPresented: isPresented,
            message: message,
            onDismiss: onDismiss
        ))
    }
}
