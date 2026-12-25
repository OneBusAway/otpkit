//
//  LocationsLoadErrorView.swift
//  OTPKit
//
//  Created by Open Transit Software Foundation on 2026-12-25.
//

import SwiftUI

/// Displays a centered error state when stored locations cannot be read.
struct LocationsLoadErrorView: View {
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 50))
                .foregroundColor(.gray)

            Text(message)
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
