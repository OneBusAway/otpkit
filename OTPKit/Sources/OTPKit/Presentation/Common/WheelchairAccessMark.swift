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

/// How the trip screens show whether a rider in a wheelchair can use a vehicle or a
/// stop, with the rules of OneBusAway's stop page.
///
/// An accessible one gets the wheelchair symbol: in a region that reports it almost
/// everything is, so words would repeat on every leg. One that isn't gets the symbol
/// and words, since that is what a rider has to plan around. One the agency doesn't
/// report gets nothing, because unknown is not the same as not accessible, except
/// while the rider has wheelchair routing on: then it gets words too, so the results
/// row's "Wheelchair access unknown" can be traced to its part.
enum WheelchairAccessMark: Equatable {
    /// The symbol alone. The string is its spoken label.
    case symbol(String)
    /// The symbol and these words, on a line of their own.
    case line(String)

    enum Part {
        case vehicle
        case stop
    }

    static let symbolName = "figure.roll"

    init?(_ access: WheelchairAccess?, of part: Part, wheelchairRouting: Bool) {
        switch (access, part) {
        case (.accessible, .vehicle):
            self = .symbol(OTPLoc("wheelchair.vehicle.accessible", comment: "Spoken label of the wheelchair symbol next to a vehicle a rider in a wheelchair can board"))
        case (.accessible, .stop):
            self = .symbol(OTPLoc("wheelchair.stop.accessible", comment: "Spoken label of the wheelchair symbol next to a stop where a rider in a wheelchair can board"))
        case (.notAccessible, .vehicle):
            self = .line(OTPLoc("wheelchair.vehicle.not_accessible", comment: "Shown under a ride whose vehicle a rider in a wheelchair cannot board"))
        case (.notAccessible, .stop):
            self = .line(OTPLoc("wheelchair.stop.not_accessible", comment: "Shown under a stop where a rider in a wheelchair cannot board or get off"))
        case (.unknown, .vehicle) where wheelchairRouting:
            self = .line(OTPLoc("wheelchair.vehicle.unknown", comment: "Shown under a ride whose agency doesn't say if a wheelchair can board, while wheelchair routing is on"))
        case (.unknown, .stop) where wheelchairRouting:
            self = .line(OTPLoc("wheelchair.stop.unknown", comment: "Shown under a stop whose agency doesn't say if it is wheelchair accessible, while wheelchair routing is on"))
        case (.unknown, _), (nil, _):
            return nil
        }
    }

    /// The results row's line for a whole trip: only while the rider has wheelchair
    /// routing on, and only for a trip they can't make or can't be sure of. Nil when it
    /// is accessible or nothing was reported, and always nil with routing off, so the
    /// row stays as it was.
    static func tripLine(for access: WheelchairAccess?, wheelchairRouting: Bool) -> String? {
        guard wheelchairRouting else { return nil }
        switch access {
        case .notAccessible:
            return OTPLoc("wheelchair.trip.not_accessible", comment: "Results row line: part of this trip cannot be used in a wheelchair")
        case .unknown:
            return OTPLoc("wheelchair.trip.unknown", comment: "Results row line: the agency doesn't say if part of this trip can be used in a wheelchair")
        case .accessible, nil:
            return nil
        }
    }

    /// The marks for a ride's vehicle and the stops where the rider gets on and off.
    struct Ride: Equatable {
        let vehicle: WheelchairAccessMark?
        let boardingStop: WheelchairAccessMark?
        let alightingStop: WheelchairAccessMark?

        /// A part the server left out reads as unknown when it reported the ride's other
        /// parts, as in `Leg.wheelchairAccess`, and every part reads as nothing when it
        /// reported none. An end that isn't a stop gets no stop mark.
        init(_ leg: Leg, wheelchairRouting: Bool) {
            let reported = leg.wheelchairAccess != nil
            func mark(_ access: WheelchairAccess?, of part: Part) -> WheelchairAccessMark? {
                reported ? WheelchairAccessMark(access ?? .unknown, of: part, wheelchairRouting: wheelchairRouting) : nil
            }
            vehicle = mark(leg.tripWheelchairAccessible, of: .vehicle)
            boardingStop = leg.from.isStop ? mark(leg.from.wheelchairBoarding, of: .stop) : nil
            alightingStop = leg.to.isStop ? mark(leg.to.wheelchairBoarding, of: .stop) : nil
        }
    }
}

/// The wheelchair symbol, spoken as `label`.
struct WheelchairAccessSymbol: View {
    let label: String

    var body: some View {
        Image(systemName: WheelchairAccessMark.symbolName)
            .accessibilityLabel(Text(label))
    }
}

/// The wheelchair symbol and `text`, wrapping as one line of text so the words are
/// never cut off at large text sizes. VoiceOver reads only the words.
struct WheelchairAccessLine: View {
    let text: String

    var body: some View {
        Text("\(Image(systemName: WheelchairAccessMark.symbolName)) \(text)")
            .accessibilityLabel(Text(text))
    }
}

private struct WheelchairRoutingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while the rider has asked for wheelchair accessible trips. Set by the
    /// results and details screens from the trip options.
    var wheelchairRouting: Bool {
        get { self[WheelchairRoutingKey.self] }
        set { self[WheelchairRoutingKey.self] = newValue }
    }
}
