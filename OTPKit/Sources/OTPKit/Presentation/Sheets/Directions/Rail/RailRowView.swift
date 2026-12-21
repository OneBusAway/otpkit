//
//  RailRowView.swift
//  OTPKit
//
//  Created by Claude on 7/28/26.
//

import SwiftUI
import UIKit

/// What renders beneath the gutter time: nothing, the "now" marker, or a
/// real-time status line.
enum RailGutterDetail: Equatable {
    case none
    case now
    case status(RealTimeStatus)
}

/// The layout system of the in-trip panel: a three-column row of
/// time gutter · rail · content at 64 / 26 / flexible, the gutter growing at the
/// largest standard text sizes (`gutterWidth(for:)`). Nothing else in the rail is positioned, which
/// is why long strings and XXL text never break it.
///
/// Past accessibility text sizes the 64pt gutter can't hold a time without
/// wrapping, so it moves inline above the content and the row drops to two
/// columns. The rail marks are untouched at every size.
struct RailRowView<Content: View>: View {
    let time: Date?
    let timeProminent: Bool
    /// Real-time status line under the gutter time, or the "now" marker.
    let gutterDetail: RailGutterDetail
    let mark: RailMark
    let segment: RailSegment
    let dimmed: Bool
    @ViewBuilder let content: () -> Content

    @Environment(\.otpTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Wide enough for "10:29 PM" at subheadline without wrapping; localized
    /// times that still exceed it scale down rather than break across lines.
    ///
    /// 64 points through xLarge. From xxLarge the time no longer fit even scaled
    /// down ("9:20..."), so there the column grows with the subheadline font. Past
    /// xxxLarge the time moves inline and the gutter is gone.
    static func gutterWidth(for size: DynamicTypeSize) -> CGFloat {
        guard size >= .xxLarge else { return 64 }
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        return UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 64, compatibleWith: traits)
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                accessibilityLayout
            } else {
                standardLayout
            }
        }
        .opacity(dimmed ? 0.5 : 1)
        .accessibilityElement(children: .combine)
    }

    private var standardLayout: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                if let time {
                    Text(Formatters.formatDateToTime(time))
                        .font(.subheadline.weight(timeProminent ? .semibold : .regular))
                        .foregroundStyle(timeProminent ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                gutterDetailView
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: Self.gutterWidth(for: dynamicTypeSize), alignment: .trailing)

            RailMarkColumn(mark: mark, segment: segment, theme: theme)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 16)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var accessibilityLayout: some View {
        HStack(alignment: .top, spacing: 12) {
            RailMarkColumn(mark: mark, segment: segment, theme: theme)

            VStack(alignment: .leading, spacing: 3) {
                // Side by side when both fit, so a time never breaks before its "PM".
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { inlineTime }
                    VStack(alignment: .leading, spacing: 0) { inlineTime }
                }
                content()
            }
            // Keeps every text at its full height; without it AX5 cut a stop name
            // short ("Get off at Elliott Ave W...").
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 18)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The time and the line under it in the gutter, for the layout without a gutter.
    @ViewBuilder
    private var inlineTime: some View {
        if let time {
            Text(Formatters.formatDateToTime(time))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        gutterDetailView
    }

    @ViewBuilder
    private var gutterDetailView: some View {
        switch gutterDetail {
        case .none:
            EmptyView()
        case .now:
            Text(OTPLoc("rail.now", comment: "Gutter marker for the rider's current position"))
                .font(.caption)
                .foregroundStyle(theme.primaryColor)
        case .status(let status):
            Text(status.localizedDescription)
                .font(.caption)
                .foregroundStyle(status.color)
        }
    }
}

/// The tinted card that wraps the current step's content — the only *tinted*
/// card in the rail, so "where am I" is answerable at a glance.
struct NowCard<Content: View>: View {
    @Environment(\.otpTheme) private var theme
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(theme.primaryColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(theme.primaryColor.opacity(0.35), lineWidth: 1.5)
        )
    }
}

/// The neutral dark outline for a row the rider tapped to inspect. Deliberately
/// not the theme color: "what I'm reading" never impersonates "where I am."
struct FocusedCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(.label), lineWidth: 1.5)
        )
    }
}
