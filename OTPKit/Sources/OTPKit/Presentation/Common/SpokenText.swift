//
//  SpokenText.swift
//  OTPKit
//
//  Copyright © Open Transit Software Foundation
//  This source code is licensed under the Apache 2.0 license found in the
//  LICENSE file in the root directory of this source tree.
//

import SwiftUI

/// A line in two forms: as shown, with abbreviated durations ("About 4m"), and
/// as VoiceOver's label, with the units written out ("About 4 minutes").
struct SpokenText: Equatable {
    let shown: String
    let spoken: String

    /// A line with no duration in it, which reads as shown.
    init(_ text: String) {
        self.init(shown: text, spoken: text)
    }

    init(shown: String, spoken: String) {
        self.shown = shown
        self.spoken = spoken
    }

    /// `format` places the duration in its sentence. It runs once per form, so
    /// both forms share one localized string.
    static func duration(_ seconds: Int, _ format: (String) -> String = { $0 }) -> SpokenText {
        SpokenText(shown: format(Formatters.formatTimeDuration(seconds)),
                   spoken: format(Formatters.spokenDuration(seconds)))
    }

    /// A countdown, never under one minute, as `Formatters.formatCountdown` shows it.
    static func countdown(_ seconds: TimeInterval, _ format: (String) -> String = { $0 }) -> SpokenText {
        duration(max(60, Int(seconds)), format)
    }

    /// Places both forms in a larger sentence.
    func map(_ transform: (String) -> String) -> SpokenText {
        SpokenText(shown: transform(shown), spoken: transform(spoken))
    }
}

extension Text {
    /// Shows `text.shown`, and gives VoiceOver `text.spoken`.
    init(_ text: SpokenText) {
        self = Text(text.shown).accessibilityLabel(text.spoken)
    }
}
