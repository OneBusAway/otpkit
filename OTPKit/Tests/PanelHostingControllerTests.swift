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

import SwiftUI
import Testing
import UIKit
@testable import OTPKit

@Suite("PanelHostingController Tests")
@MainActor
struct PanelHostingControllerTests {
    @Test("sets popover sourceRect to sourceView.bounds rather than sourceView.frame")
    func popoverSourceRectUsesSourceViewBounds() throws {
        let sourceView = UIView(frame: CGRect(x: 120, y: 200, width: 44, height: 44))
        let controller = PanelHostingController(rootView: EmptyView(), sourceView: sourceView)

        let popover = try #require(controller.popoverPresentationController)
        #expect(popover.sourceView === sourceView)
        #expect(popover.sourceRect == sourceView.bounds)
        #expect(popover.sourceRect == CGRect(x: 0, y: 0, width: 44, height: 44))
    }
}
