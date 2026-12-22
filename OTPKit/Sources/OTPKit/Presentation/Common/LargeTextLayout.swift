//
//  LargeTextLayout.swift
//  OTPKit
//
//  Copyright © Open Transit Software Foundation
//  This source code is licensed under the Apache 2.0 license found in the
//  LICENSE file in the root directory of this source tree.
//

import SwiftUI

/// Layout choices that depend on the rider's text size.
enum LargeTextLayout {
    /// Whether things normally laid out side by side stack instead, one per line.
    ///
    /// Only at the accessibility sizes: there two buttons or a title and its Cancel
    /// can no longer share a line without breaking words apart. Through xxxLarge they
    /// stay side by side, exactly as they were.
    static func stacksControls(at size: DynamicTypeSize) -> Bool {
        size.isAccessibilitySize
    }
}

/// A row that becomes a leading-aligned column at the accessibility sizes, following
/// `LargeTextLayout.stacksControls(at:)`.
struct LargeTextStack<Content: View>: View {
    var rowSpacing: CGFloat?
    var columnSpacing: CGFloat = 4
    @ViewBuilder let content: () -> Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if LargeTextLayout.stacksControls(at: dynamicTypeSize) {
            VStack(alignment: .leading, spacing: columnSpacing, content: content)
        } else {
            HStack(spacing: rowSpacing, content: content)
        }
    }
}

extension View {
    /// Puts a row's leading icon in a column 24 points wide, so the texts beside it line
    /// up. At the accessibility sizes the icon outgrows the column and ran over the
    /// text, so there it takes its own width.
    func iconColumn() -> some View {
        modifier(IconColumn())
    }
}

private struct IconColumn: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.frame(width: LargeTextLayout.stacksControls(at: dynamicTypeSize) ? nil : 24)
    }
}
