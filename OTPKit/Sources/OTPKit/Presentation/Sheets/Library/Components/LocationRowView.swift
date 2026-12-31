//
//  LocationRowView.swift
//  OTPKit
//
//  Created by Manu on 2025-07-08.
//

import SwiftUI

struct LocationRowView: View {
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
                    .font(.title3)
                    .foregroundColor(.red)
                    .frame(width: iconWidth)
            } else if showClock {
                Image(systemName: "clock.fill")
                    .font(.title3)
                    .foregroundColor(theme.primaryColor)
                    .frame(width: iconWidth)
            } else {
                Image(systemName: "mappin.circle.fill")
                    .font(.title3)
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
                .font(.subheadline.weight(.medium))
                .foregroundColor(theme.secondaryColor)
        }
        .padding(.vertical, 8)
    }
}
