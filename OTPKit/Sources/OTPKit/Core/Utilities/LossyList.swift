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

import Foundation
import OSLog

/// A list read one element at a time, for data that must never cost the document
/// around it, such as a leg's service alerts. An element that can't be read is
/// skipped and logged, and the rest are kept. Nulls are skipped. A value that is
/// not a list reads as an empty list.
struct LossyList<Element: Decodable>: Decodable {
    let elements: [Element]

    init(from decoder: Decoder) {
        var container: UnkeyedDecodingContainer
        do {
            container = try decoder.unkeyedContainer()
        } catch {
            Logger.main.warning("Reading a value that is not a list as an empty list: \(error.localizedDescription)")
            elements = []
            return
        }

        var elements: [Element] = []
        while !container.isAtEnd {
            let index = container.currentIndex
            do {
                if try container.decodeNil() { continue }
                elements.append(try container.decode(Element.self))
            } catch {
                Logger.main.warning("Skipping an unreadable list element: \(error.localizedDescription)")
                // A failed decode leaves the element in place; step over it.
                guard container.currentIndex == index else { continue }
                do {
                    _ = try container.decode(SkippedElement.self)
                } catch {
                    Logger.main.warning("Stopping at a list element that can't be skipped: \(error.localizedDescription)")
                    break
                }
            }
        }
        self.elements = elements
    }

    /// Reads any value and keeps nothing.
    private struct SkippedElement: Decodable {
        init(from decoder: Decoder) {}
    }
}
