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

/// Reduces the HTML some agencies put in alert text to plain text.
///
/// A fixed set of text rules, not `NSAttributedString`'s HTML importer: that runs
/// WebKit, must run on the main thread, and can load the remote resources a page
/// names. Plain text passes through with its line breaks kept. Comments are removed
/// either way, so a note an agency left in otherwise plain text never shows.
enum PlainText {
    static func from(html: String) -> String {
        var text = html
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacing(#/(?s)<!--.*?-->/#, with: "")

        if containsKnownHTMLTag(text) {
            text = textFromMarkup(text)
        }

        return tidied(decodingEntities(in: text))
    }

    private static let knownHTMLTags: Set<String> = [
        "a", "abbr", "address", "area", "article", "aside", "audio",
        "b", "base", "bdi", "bdo", "blockquote", "body", "br", "button",
        "canvas", "caption", "center", "cite", "code", "col", "colgroup",
        "data", "datalist", "dd", "del", "details", "dfn", "dialog", "div", "dl", "dt",
        "em", "embed",
        "fieldset", "figcaption", "figure", "font", "footer", "form",
        "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hgroup", "hr", "html",
        "i", "iframe", "img", "input", "ins",
        "kbd",
        "label", "legend", "li", "link",
        "main", "map", "mark", "menu", "meta", "meter",
        "nav", "noscript",
        "object", "ol", "optgroup", "option", "output",
        "p", "param", "picture", "pre", "progress",
        "q",
        "rp", "rt", "ruby",
        "s", "samp", "script", "search", "section", "select", "slot", "small", "source",
        "span", "strong", "style", "sub", "summary", "sup", "svg",
        "table", "tbody", "td", "template", "textarea", "tfoot", "th", "thead", "time", "title", "tr", "track",
        "u", "ul",
        "var", "video",
        "wbr"
    ]

    private struct ParsedTag {
        let name: String
        let isClosing: Bool
        let isDeclaration: Bool
        let endIndex: String.Index
    }

    private static let blockTags: Set<String> = [
        "p", "div", "ul", "ol", "li",
        "h1", "h2", "h3", "h4", "h5", "h6",
        "table", "tr", "blockquote",
        "section", "article", "address"
    ]

    private static let cellTags: Set<String> = ["td", "th"]
    private static let rawTextTags: Set<String> = ["script", "style"]

    /// Returns true only when `text` contains a recognized HTML element so plain-text
    /// labels such as `<Express>` pass through untouched.
    private static func containsKnownHTMLTag(_ text: String) -> Bool {
        text.matches(of: #/<\/?([a-zA-Z][a-zA-Z0-9]*)(?=[\s\/>])[^>]*>/#).contains { match in
            knownHTMLTags.contains(match.output.1.lowercased())
        }
    }

    /// Walks markup with a quote-aware tag reader so `>` inside attributes never ends a tag.
    /// Line breaks in markup come from its tags, except inside `<pre>` blocks.
    private static func textFromMarkup(_ html: String) -> String {
        let collapsed = collapseMarkupNewlines(in: html)
        var output = ""
        var index = collapsed.startIndex

        while index < collapsed.endIndex {
            let char = collapsed[index]
            if char == "<", let tag = scanTag(in: collapsed, from: index) {
                index = advance(past: tag, in: collapsed, output: &output)
            } else {
                output.append(char)
                index = collapsed.index(after: index)
            }
        }
        return output
    }

    private static func advance(
        past tag: ParsedTag,
        in html: String,
        output: inout String
    ) -> String.Index {
        if tag.isDeclaration {
            return tag.endIndex
        }
        if !tag.isClosing, rawTextTags.contains(tag.name),
           let closeEnd = findClosingTagEnd(named: tag.name, in: html, from: tag.endIndex) {
            return closeEnd
        }
        appendReplacement(for: tag, to: &output)
        return tag.endIndex
    }

    private static func appendReplacement(for tag: ParsedTag, to output: inout String) {
        switch tag.name {
        case "br":
            if !tag.isClosing { output.append("\n") }
        case "li":
            output.append(tag.isClosing ? "\n" : "\n• ")
        case _ where cellTags.contains(tag.name):
            output.append(" ")
        case _ where blockTags.contains(tag.name):
            output.append("\n")
        default:
            break
        }
    }

    private static func scanTag(in text: String, from start: String.Index) -> ParsedTag? {
        let afterOpen = text.index(after: start)
        guard afterOpen < text.endIndex else { return nil }

        if text[afterOpen] == "!" {
            guard let end = findTagEnd(in: text, from: text.index(after: afterOpen)) else { return nil }
            return ParsedTag(name: "", isClosing: false, isDeclaration: true, endIndex: end)
        }

        let isClosing = text[afterOpen] == "/"
        let nameStart = isClosing ? text.index(after: afterOpen) : afterOpen
        guard let nameEnd = scanTagNameEnd(in: text, from: nameStart),
              let end = findTagEnd(in: text, from: nameEnd) else {
            return nil
        }

        return ParsedTag(
            name: text[nameStart..<nameEnd].lowercased(),
            isClosing: isClosing,
            isDeclaration: false,
            endIndex: end
        )
    }

    private static func scanTagNameEnd(in text: String, from start: String.Index) -> String.Index? {
        guard start < text.endIndex, isASCIIAlpha(text[start]) else { return nil }
        var end = text.index(after: start)
        while end < text.endIndex, isTagNameChar(text[end]) {
            end = text.index(after: end)
        }
        guard end < text.endIndex, isTagBoundary(text[end]) else { return nil }
        return end
    }

    private static func findTagEnd(in text: String, from start: String.Index) -> String.Index? {
        var index = start
        var quote: Character?
        var fallbackEnd: String.Index?

        while index < text.endIndex {
            let char = text[index]
            if let activeQuote = quote {
                if char == activeQuote {
                    quote = nil
                    fallbackEnd = nil
                } else if fallbackEnd == nil, char == ">" {
                    fallbackEnd = text.index(after: index)
                }
            } else if (char == "\"" || char == "'") && isQuoteStart(in: text, before: index) {
                quote = char
            } else if char == ">" {
                return text.index(after: index)
            }
            index = text.index(after: index)
        }
        return quote != nil ? fallbackEnd : nil
    }

    private static func findClosingTagEnd(
        named name: String,
        in text: String,
        from start: String.Index
    ) -> String.Index? {
        var index = start
        while index < text.endIndex {
            if text[index] == "<",
               let tag = scanTag(in: text, from: index),
               tag.isClosing,
               tag.name == name {
                return tag.endIndex
            }
            index = text.index(after: index)
        }
        return nil
    }

    private static func isQuoteStart(in text: String, before index: String.Index) -> Bool {
        var cursor = index
        while cursor > text.startIndex {
            cursor = text.index(before: cursor)
            let char = text[cursor]
            if char == " " || char == "\t" || char == "\n" || char == "\r" || char == "\u{000C}" {
                continue
            }
            return char == "="
        }
        return false
    }

    private static func isASCIIAlpha(_ char: Character) -> Bool {
        char.isASCII && char.isLetter
    }

    private static func isTagNameChar(_ char: Character) -> Bool {
        guard char.isASCII else { return false }
        return char.isLetter || char.isNumber || char == "-" || char == ":" || char == "_" || char == "."
    }

    private static func isTagBoundary(_ char: Character) -> Bool {
        char == ">" || char == "/" || char == " " || char == "\t" || char == "\n" || char == "\u{000C}"
    }

    /// Replaces source newlines with spaces outside `<pre>` while keeping row boundaries inside it.
    private static func collapseMarkupNewlines(in html: String) -> String {
        let prePattern = #/(?is)(<pre\b[^>]*>)(.*?)(<\/pre\s*>)/#
        var result = ""
        var cursor = html.startIndex

        for match in html.matches(of: prePattern) {
            result.append(html[cursor..<match.range.lowerBound].replacingOccurrences(of: "\n", with: " "))
            result.append("\n")
            result.append(contentsOf: match.output.2)
            result.append("\n")
            cursor = match.range.upperBound
        }

        result.append(html[cursor...].replacingOccurrences(of: "\n", with: " "))
        return result
    }

    /// Decodes character references in one pass, so "&amp;lt;" stays "&lt;".
    /// A name it does not know is left as written.
    private static func decodingEntities(in text: String) -> String {
        text.replacing(#/&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[a-zA-Z]{2,8});/#) { match in
            character(for: String(match.1)) ?? String(match.0)
        }
    }

    private static func character(for reference: String) -> String? {
        if reference.hasPrefix("#x") || reference.hasPrefix("#X") {
            return printable(UInt32(reference.dropFirst(2), radix: 16))
        }
        if reference.hasPrefix("#") {
            return printable(UInt32(reference.dropFirst()))
        }
        return namedEntities[reference]
    }

    /// The character for a numeric reference, or nil for an invalid code point or a
    /// control character, which is then left as written.
    private static func printable(_ value: UInt32?) -> String? {
        guard
            let scalar = value.flatMap(Unicode.Scalar.init),
            scalar.properties.generalCategory != .control
        else {
            return nil
        }
        return String(scalar)
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ndash": "\u{2013}", "mdash": "\u{2014}", "hellip": "\u{2026}", "bull": "\u{2022}",
        "lsquo": "\u{2018}", "rsquo": "\u{2019}", "ldquo": "\u{201C}", "rdquo": "\u{201D}"
    ]

    /// Collapses runs of spaces, trims each line, and keeps at most one blank line in a row.
    private static func tidied(_ text: String) -> String {
        text
            .replacing(#/[ \t\u{00A0}]+/#, with: " ")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacing(#/\n{3,}/#, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
