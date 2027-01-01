/*
 * Copyright (C) Open Transit Software Foundation
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import Testing
import SwiftUI
import UIKit
import ViewInspector
@testable import OTPKit

@Suite("Large text layout")
@MainActor
struct LargeTextLayoutTests {
    static let standardSizes: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
    static let accessibilitySizes: [DynamicTypeSize] = [
        .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5
    ]

    @Test("Controls stay side by side through xxxLarge", arguments: standardSizes)
    func controlsStayInRows(size: DynamicTypeSize) {
        #expect(!LargeTextLayout.stacksControls(at: size))
    }

    @Test("Controls stack at every accessibility size", arguments: accessibilitySizes)
    func controlsStack(size: DynamicTypeSize) {
        #expect(LargeTextLayout.stacksControls(at: size))
    }

    /// Also keeps the stack open to ViewInspector, which other suites use to read the text inside it.
    @Test("A large text stack is a row at the default size")
    func stackIsARowAtDefaultSize() throws {
        let stack = LargeTextStack {
            Text("Depart")
            Text("Arrive")
        }
        let row = try stack.inspect().find(ViewType.HStack.self)
        let texts = row.findAll(ViewType.Text.self).compactMap { try? $0.string() }

        #expect(texts == ["Depart", "Arrive"])
    }

    @Test("The collapsed bar's instruction is one row at the default size")
    func instructionIsARowAtDefaultSize() throws {
        let instruction = TipInstructionRow {
            Text("Icon")
            Text("Title")
            Text("2m")
        }
        let row = try instruction.inspect().find(ViewType.HStack.self)
        let texts = row.findAll(ViewType.Text.self).compactMap { try? $0.string() }

        #expect(texts == ["Icon", "Title", "2m"])
    }

    @Test("Rail time column stays 64 points through xLarge", arguments: [
        DynamicTypeSize.xSmall, .small, .medium, .large, .xLarge
    ])
    func gutterUnchanged(size: DynamicTypeSize) {
        #expect(gutterWidth(size) == 64)
    }

    @Test("Rail time column grows at xxLarge and xxxLarge")
    func gutterGrows() {
        #expect(gutterWidth(.xxLarge) > 64)
        #expect(gutterWidth(.xxxLarge) > gutterWidth(.xxLarge))
    }

    /// The time may shrink to 80% (`minimumScaleFactor(0.8)`) before it is cut off.
    @Test("Rail time column holds the widest time at every standard size", arguments: standardSizes)
    func gutterHoldsTime(size: DynamicTypeSize) {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let pointSize = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits).pointSize
        let font = UIFont.systemFont(ofSize: pointSize, weight: .semibold)
        let timeWidth = ("10:29\u{202F}PM" as NSString).size(withAttributes: [.font: font]).width

        #expect(timeWidth * 0.8 <= gutterWidth(size))
    }

    @Test("FavoriteLocationCircle widens labels for larger text, caps at 160pt, and includes subtitle for VoiceOver")
    func favoriteCircleWidthAndVoiceOver() throws {
        #expect(FavoriteLocationCircle.labelWidth(for: .large) == 70)
        #expect(FavoriteLocationCircle.labelWidth(for: .accessibility3) > FavoriteLocationCircle.labelWidth(for: .large))
        #expect(FavoriteLocationCircle.labelWidth(for: .accessibility5) == 160)

        let withSubtitle = Location(title: "Downtown Station", subTitle: "North Platform", latitude: 0, longitude: 0)
        let withoutSubtitle = Location(title: "Home", subTitle: "", latitude: 0, longitude: 0)
        #expect(FavoriteLocationCircle.accessibilityLabel(for: withSubtitle) == "Downtown Station, North Platform")
        #expect(FavoriteLocationCircle.accessibilityLabel(for: withoutSubtitle) == "Home")

        let circle = FavoriteLocationCircle(location: withSubtitle) {}
        let label = try circle.inspect().find(ViewType.Text.self)
        #expect(try label.attributes().font() == .caption)
        #expect(try label.attributes().fontWeight() == .medium)
    }

    @Test("Recents row height grows with Dynamic Type and enables scrolling at accessibility sizes")
    func recentsRowHeightAndScrolling() {
        let large = RecentsSectionView.rowHeight(for: .large)
        let xxxLarge = RecentsSectionView.rowHeight(for: .xxxLarge)
        let accessibility2 = RecentsSectionView.rowHeight(for: .accessibility2)

        #expect(large == 60)
        #expect(xxxLarge > large)
        #expect(accessibility2 > xxxLarge)
        #expect(RecentsSectionView.disablesScrolling(at: .large))
        #expect(RecentsSectionView.disablesScrolling(at: .xxxLarge))
        #expect(!RecentsSectionView.disablesScrolling(at: .accessibility1))
        #expect(!RecentsSectionView.disablesScrolling(at: .accessibility5))
    }

    private func gutterWidth(_ size: DynamicTypeSize) -> CGFloat {
        RailRowView<EmptyView>.gutterWidth(for: size)
    }
}
