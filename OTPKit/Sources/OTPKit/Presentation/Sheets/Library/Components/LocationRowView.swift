//
//  LocationRowView.swift
//  OTPKit
//
//  Created by Manu on 2025-07-08.
//

import SwiftUI

struct LocationRowView: View {
    static let leadingIconFont: Font = .title3
    static let chevronFont: Font = .subheadline.weight(.medium)

    let location: Location
    var showHeart: Bool = false
    var showClock: Bool = false

    @Environment(\.otpTheme) private var theme
    @ScaledMetric(relativeTo: .headline) private var iconWidth: CGFloat = 30

    var body: some View {
        HStack(spacing: 16) {
            // Icon
            if showHeart {
                Image(systemName: "heart.fill")
                    .font(Self.leadingIconFont)
                    .foregroundColor(.red)
                    .frame(width: iconWidth)
            } else if showClock {
                Image(systemName: "clock.fill")
                    .font(Self.leadingIconFont)
                    .foregroundColor(theme.primaryColor)
                    .frame(width: iconWidth)
            } else {
                Image(systemName: "mappin.circle.fill")
                    .font(Self.leadingIconFont)
                    .foregroundColor(theme.primaryColor)
                    .frame(width: iconWidth)
            }

            // Location info
            VStack(alignment: .leading, spacing: 4) {
                Text(location.title)
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundColor(.primary)

                if !location.subTitle.isEmpty {
                    Text(location.subTitle)
                        .font(.subheadline)
                        .foregroundColor(theme.secondaryColor)
                        .lineLimit(2)
                }
            }

            Spacer()

            // Arrow
            Image(systemName: "chevron.right")
                .font(Self.chevronFont)
                .foregroundColor(theme.secondaryColor)
        }
        .padding(.vertical, 8)
    }
}
