//
//  FavoriteLocationCircle.swift
//  OTPKit
//
//  Created by Manu on 2025-08-28.
//

import SwiftUI
import UIKit

struct FavoriteLocationCircle: View {
    let location: Location
    let action: () -> Void

    @Environment(\.otpTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Scales the label width with Dynamic Type while keeping horizontal scrolling compact.
    static func labelWidth(for size: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let scaled = UIFontMetrics(forTextStyle: .caption1).scaledValue(for: 70, compatibleWith: traits)
        return min(max(70, scaled), 160)
    }

    /// Reads both title and subtitle when present so similarly named favorites remain distinguishable.
    static func accessibilityLabel(for location: Location) -> String {
        location.subTitle.isEmpty ? location.title : "\(location.title), \(location.subTitle)"
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                // Circular avatar
                ZStack {
                    Circle()
                        .fill(theme.primaryColor.opacity(0.1))
                        .frame(width: 60, height: 60)

                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 24))
                        .foregroundColor(theme.primaryColor)
                }

                // Location title
                Text(location.title)
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundColor(.primary)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .frame(width: Self.labelWidth(for: dynamicTypeSize))
            }
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Self.accessibilityLabel(for: location))
    }
}

#Preview {
    HStack(spacing: 16) {
        FavoriteLocationCircle(
            location: Location(
                title: "Home",
                subTitle: "123 Main Street",
                latitude: 0.0,
                longitude: 0.0
            )
        ) {
            // Preview action
        }

        FavoriteLocationCircle(
            location: Location(
                title: "Work Office",
                subTitle: "456 Business Ave",
                latitude: 0.0,
                longitude: 0.0
            )
        ) {
            // Preview action
        }
    }
    .padding()
}
